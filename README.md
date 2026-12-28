# URL Cron Manager

Flutter Web + Android client, FastAPI backend, MongoDB storage, and GitHub Actions polling every five minutes. No user authentication.

## Important scheduling behaviour
GitHub Actions scheduled workflows are not exact-time schedulers. This setup checks for due jobs every 5 minutes. A job configured for every 15 minutes will run on the first GitHub Actions check after it becomes due, so execution can be delayed. Do not configure schedules faster than the runner polling interval.

## 1. Start the backend locally
```bash
cd backend
python -m venv .venv
# Windows: .venv\Scripts\activate
# macOS/Linux: source .venv/bin/activate
pip install -r requirements.txt
# Set MONGO_URL and WORKER_SECRET environment variables
uvicorn main:app --reload
```
Open http://localhost:8000/docs to test the API.

## 2. Deploy backend
Deploy `backend/` as a Python web service on Render (or another host). Set:
- `MONGO_URL`: MongoDB Atlas connection string
- `DB_NAME`: `url_cron_manager`
- `WORKER_SECRET`: a long random secret

Use the deployed backend URL as `API_URL`.

## 3. Configure GitHub Actions
Push this project to GitHub. In repository Settings → Secrets and variables → Actions, add:
- `API_URL` = `https://YOUR-BACKEND.onrender.com`
- `WORKER_SECRET` = same value as backend `WORKER_SECRET`

Enable Actions. The workflow `.github/workflows/run-due-jobs.yml` checks every five minutes. You can also run it manually from Actions → Run workflow.

## 4. Run Flutter
```bash
cd flutter_app
flutter pub get
flutter run --dart-define=API_URL=http://10.0.2.2:8000
```
For Flutter Web locally, use `--dart-define=API_URL=http://localhost:8000`.
For deployed web and Android builds, pass your deployed HTTPS backend URL:
```bash
flutter build web --dart-define=API_URL=https://YOUR-BACKEND.onrender.com
flutter build apk --release --dart-define=API_URL=https://YOUR-BACKEND.onrender.com
```

## Security / operational notes
- The dashboard/API has no login by design. Anyone who can reach the backend can view, create, edit, pause, or delete jobs. Keep the backend URL private or put an access layer in front of it if that becomes a concern.
- The internal scheduler endpoint is protected by `WORKER_SECRET`; never put this secret in Flutter or the browser.
- This starter currently sends requests without custom headers or request bodies. Add those fields to the job model and UI if required.
- Add rate limits, URL allowlisting/SSRF protection, and job quotas before exposing this publicly. Unrestricted user-submitted URLs can be abused to make the server call internal/private network services.
- Render free services may sleep when idle; GitHub Actions still triggers the backend, but cold starts can delay a run.
