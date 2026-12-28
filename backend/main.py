
import os
from datetime import datetime, timezone
from typing import Optional
from uuid import uuid4
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

import httpx
from croniter import croniter
from fastapi import FastAPI, Header, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, Field, HttpUrl
from pymongo import MongoClient, DESCENDING

MONGO_URL = os.getenv("MONGO_URL", "mongodb://localhost:27017")
DB_NAME = os.getenv("DB_NAME", "url_cron_manager")
WORKER_SECRET = os.getenv("WORKER_SECRET", "change-this-secret")

client = MongoClient(MONGO_URL, serverSelectionTimeoutMS=5000)
db = client[DB_NAME]
jobs = db.jobs
runs = db.runs

app = FastAPI(title="URL Cron Manager", version="2.0.0")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=False,
    allow_methods=["*"],
    allow_headers=["*"],
)


class JobIn(BaseModel):
    name: str = Field(default="Scheduled URL", max_length=100)
    url: HttpUrl
    method: str = "GET"
    cron: str = "*/15 * * * *"
    enabled: bool = True

    # Optional authentication
    bearer_token: Optional[str] = None
    clear_bearer_token: bool = False

    # Scheduling timezone
    timezone: str = "Asia/Kolkata"

    def validate_values(self):
        if self.method.upper() not in {
            "GET", "POST", "PUT", "PATCH", "DELETE", "HEAD"
        }:
            raise ValueError("Unsupported HTTP method")

        if not croniter.is_valid(self.cron):
            raise ValueError("Invalid cron expression")

        try:
            ZoneInfo(self.timezone)
        except (ZoneInfoNotFoundError, ValueError):
            raise ValueError("Invalid timezone")

        if self.bearer_token and len(self.bearer_token) > 4096:
            raise ValueError("Bearer token is too long")


def now_utc():
    return datetime.now(timezone.utc)


def get_next_run(cron, base, tz):
    zone = ZoneInfo(tz)

    if base.tzinfo is None:
        base = base.replace(tzinfo=zone)
    else:
        base = base.astimezone(zone)

    return croniter(cron, base).get_next(datetime)


def clean(doc):
    if not doc:
        return None

    doc["_id"] = str(doc["_id"])

    # Never expose the actual secret through the API.
    doc["has_bearer_token"] = bool(doc.get("bearer_token"))
    doc.pop("bearer_token", None)
    doc.pop("clear_bearer_token", None)

    return doc


def job_view(doc):
    item = clean(doc)

    if item.get("enabled"):
        item["next_run"] = item.get("next_run_at")
    else:
        item["next_run"] = None

    return item


def job_data(data):
    return data.model_dump(
        mode="json",
        exclude={"clear_bearer_token"}
    )


@app.get("/health")
def health():
    return {"status": "ok"}


@app.get("/jobs")
def list_jobs():
    return [
        job_view(x)
        for x in jobs.find().sort("created_at", DESCENDING)
    ]


@app.post("/jobs")
def create_job(data: JobIn):
    try:
        data.validate_values()
    except ValueError as e:
        raise HTTPException(400, str(e))

    now = now_utc()
    doc = job_data(data)

    doc["method"] = doc["method"].upper()
    doc["url"] = str(doc["url"])

    if not doc.get("bearer_token"):
        doc.pop("bearer_token", None)

    doc.update({
        "id": str(uuid4()),
        "created_at": now.isoformat(),
        "last_run": None,
        "last_status": None,
        "next_run_at": (
            get_next_run(doc["cron"], now, doc["timezone"]).isoformat()
            if doc["enabled"] else None
        ),
    })

    jobs.insert_one(doc)

    return job_view(jobs.find_one({"id": doc["id"]}))


@app.put("/jobs/{job_id}")
def update_job(job_id: str, data: JobIn):
    try:
        data.validate_values()
    except ValueError as e:
        raise HTTPException(400, str(e))

    existing = jobs.find_one({"id": job_id})

    if not existing:
        raise HTTPException(404, "Job not found")

    doc = job_data(data)
    doc["method"] = doc["method"].upper()
    doc["url"] = str(doc["url"])

    update = {"$set": doc}
    unset = {}

    if data.clear_bearer_token:
        unset["bearer_token"] = ""
    elif not data.bearer_token:
        # Keep the existing token if the user leaves it blank.
        doc.pop("bearer_token", None)

    now = now_utc()

    if data.enabled:
        doc["next_run_at"] = get_next_run(
            data.cron, now, data.timezone
        ).isoformat()
    else:
        doc["next_run_at"] = None

    update["$set"] = doc

    if unset:
        update["$unset"] = unset

    jobs.update_one({"id": job_id}, update)

    return job_view(jobs.find_one({"id": job_id}))


@app.patch("/jobs/{job_id}/toggle")
def toggle_job(job_id: str):
    doc = jobs.find_one({"id": job_id})

    if not doc:
        raise HTTPException(404, "Job not found")

    enabled = not doc.get("enabled", True)
    update = {"enabled": enabled}

    if enabled:
        update["next_run_at"] = get_next_run(
            doc["cron"],
            now_utc(),
            doc.get("timezone", "Asia/Kolkata")
        ).isoformat()
    else:
        update["next_run_at"] = None

    jobs.update_one({"id": job_id}, {"$set": update})

    return job_view(jobs.find_one({"id": job_id}))


@app.delete("/jobs/{job_id}")
def delete_job(job_id: str):
    result = jobs.delete_one({"id": job_id})

    if not result.deleted_count:
        raise HTTPException(404, "Job not found")

    return {"deleted": True}


@app.get("/runs")
def list_runs(limit: int = 100):
    limit = max(1, min(limit, 500))

    return [
        clean(x)
        for x in runs.find().sort("started_at", DESCENDING).limit(limit)
    ]


@app.post("/internal/run-due")
async def run_due(
    x_worker_secret: Optional[str] = Header(default=None)
):
    if not x_worker_secret or x_worker_secret != WORKER_SECRET:
        raise HTTPException(401, "Invalid worker secret")

    now = now_utc()
    due = []

    for job in jobs.find({"enabled": True}):
        try:
            tz = job.get("timezone", "Asia/Kolkata")
            zone = ZoneInfo(tz)

            scheduled_at = job.get("next_run_at")

            # Backward compatibility for jobs created before this update.
            if scheduled_at:
                scheduled = datetime.fromisoformat(scheduled_at)
            else:
                base_value = job.get("last_run") or job.get("created_at")

                if base_value:
                    base = datetime.fromisoformat(base_value)
                else:
                    base = now.astimezone(zone)

                scheduled = get_next_run(job["cron"], base, tz)

                jobs.update_one(
                    {"id": job["id"]},
                    {"$set": {"next_run_at": scheduled.isoformat()}}
                )

            if scheduled.tzinfo is None:
                scheduled = scheduled.replace(tzinfo=zone)

            if scheduled.astimezone(timezone.utc) <= now:
                due.append((job, scheduled))

        except Exception as exc:
            print(f"Could not schedule job {job.get('id')}: {exc}")

    results = []

    async with httpx.AsyncClient(
        timeout=25,
        follow_redirects=True
    ) as session:

        for job, scheduled in due:
            started = now_utc()
            status = None
            error = None
            body = ""

            try:
                headers = {}

                token = job.get("bearer_token")

                if token:
                    headers["Authorization"] = f"Bearer {token}"

                response = await session.request(
                    job["method"],
                    job["url"],
                    headers=headers
                )

                status = response.status_code
                body = response.text[:1000]

            except Exception as exc:
                error = str(exc)[:1000]

            finished = now_utc()

            success = (
                status is not None
                and 200 <= status < 400
            )

            run = {
                "id": str(uuid4()),
                "job_id": job["id"],
                "job_name": job.get("name"),
                "url": job["url"],
                "method": job["method"],
                "status_code": status,
                "error": error,
                "response_excerpt": body,
                "started_at": started.isoformat(),
                "finished_at": finished.isoformat(),
                "success": success,
            }

            runs.insert_one(run)

            # Advance from the scheduled time, not the actual
            # execution time. This prevents schedule drift.
            try:
                tz = job.get("timezone", "Asia/Kolkata")
                next_scheduled = get_next_run(
                    job["cron"], scheduled, tz
                )

                while next_scheduled.astimezone(timezone.utc) <= now_utc():
                    next_scheduled = get_next_run(
                        job["cron"], next_scheduled, tz
                    )

                next_value = next_scheduled.isoformat()

            except Exception:
                next_value = None

            jobs.update_one(
                {"id": job["id"]},
                {
                    "$set": {
                        "last_run": started.isoformat(),
                        "last_status": status if status is not None else "ERROR",
                        "next_run_at": next_value,
                    }
                }
            )

            results.append({
                "job_id": job["id"],
                "status_code": status,
                "error": error,
                "success": success,
            })

    return {
        "checked_at": now.isoformat(),
        "executed": len(results),
        "results": results,
    }
