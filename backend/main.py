import os
from datetime import datetime, timezone
from typing import Optional
from uuid import uuid4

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

app = FastAPI(title="URL Cron Manager", version="1.0.0")
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"], allow_credentials=False,
    allow_methods=["*"], allow_headers=["*"],
)

class JobIn(BaseModel):
    name: str = Field(default="Scheduled URL", max_length=100)
    url: HttpUrl
    method: str = "GET"
    cron: str = "*/15 * * * *"
    enabled: bool = True

    def validate_values(self):
        if self.method.upper() not in {"GET", "POST", "PUT", "PATCH", "DELETE", "HEAD"}:
            raise ValueError("Unsupported HTTP method")
        if not croniter.is_valid(self.cron):
            raise ValueError("Invalid cron expression")

def clean(doc):
    if not doc:
        return None
    doc["_id"] = str(doc["_id"])
    doc.pop("_mongo_id", None)
    return doc

def next_run(cron, after=None):
    after = after or datetime.now(timezone.utc)
    return croniter(cron, after).get_next(datetime).astimezone(timezone.utc).isoformat()

def job_view(doc):
    item = clean(doc)
    item["next_run"] = next_run(item["cron"]) if item.get("enabled") else None
    return item

@app.get("/health")
def health():
    return {"status": "ok"}

@app.get("/jobs")
def list_jobs():
    return [job_view(x) for x in jobs.find().sort("created_at", DESCENDING)]

@app.post("/jobs")
def create_job(data: JobIn):
    try:
        data.validate_values()
    except ValueError as e:
        raise HTTPException(400, str(e))
    now = datetime.now(timezone.utc)
    doc = data.model_dump(mode="json")
    doc["method"] = doc["method"].upper()
    doc.update(id=str(uuid4()), created_at=now.isoformat(), last_run=None, last_status=None)
    jobs.insert_one(doc)
    return job_view(doc)

@app.put("/jobs/{job_id}")
def update_job(job_id: str, data: JobIn):
    try:
        data.validate_values()
    except ValueError as e:
        raise HTTPException(400, str(e))
    doc = data.model_dump(mode="json")
    doc["method"] = doc["method"].upper()
    result = jobs.update_one({"id": job_id}, {"$set": doc})
    if not result.matched_count:
        raise HTTPException(404, "Job not found")
    return job_view(jobs.find_one({"id": job_id}))

@app.patch("/jobs/{job_id}/toggle")
def toggle_job(job_id: str):
    doc = jobs.find_one({"id": job_id})
    if not doc:
        raise HTTPException(404, "Job not found")
    jobs.update_one({"id": job_id}, {"$set": {"enabled": not doc.get("enabled", True)}})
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
    return [clean(x) for x in runs.find().sort("started_at", DESCENDING).limit(limit)]

@app.post("/internal/run-due")
async def run_due(x_worker_secret: Optional[str] = Header(default=None)):
    if not x_worker_secret or x_worker_secret != WORKER_SECRET:
        raise HTTPException(401, "Invalid worker secret")

    now = datetime.now(timezone.utc)
    due = []
    for job in jobs.find({"enabled": True}):
        try:
            cron = job["cron"]
            last = job.get("last_run")
            base = datetime.fromisoformat(last) if last else now
            scheduled = croniter(cron, base).get_next(datetime)
            if scheduled <= now:
                due.append(job)
        except Exception:
            continue

    results = []
    async with httpx.AsyncClient(timeout=25, follow_redirects=True) as session:
        for job in due:
            started = datetime.now(timezone.utc)
            status, error, body = None, None, ""
            try:
                response = await session.request(job["method"], job["url"])
                status = response.status_code
                body = response.text[:1000]
            except Exception as exc:
                error = str(exc)[:1000]
            finished = datetime.now(timezone.utc)
            run = {
                "id": str(uuid4()), "job_id": job["id"], "job_name": job.get("name"),
                "url": job["url"], "method": job["method"], "status_code": status,
                "error": error, "response_excerpt": body,
                "started_at": started.isoformat(), "finished_at": finished.isoformat(),
                "success": status is not None and 200 <= status < 400,
            }
            runs.insert_one(run)
            jobs.update_one({"id": job["id"]}, {"$set": {
                "last_run": started.isoformat(),
                "last_status": status if status is not None else "ERROR"
            }})
            results.append({k: run[k] for k in ("job_id", "status_code", "error", "success")})
    return {"checked_at": now.isoformat(), "executed": len(results), "results": results}
