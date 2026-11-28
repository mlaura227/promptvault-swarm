"""Local-only preview: serve the frontend and API on the same origin."""

from pathlib import Path

from fastapi.staticfiles import StaticFiles

from backend.main import app

app.mount("/", StaticFiles(directory=Path(__file__).parent / "static", html=True), name="frontend")
