import socket
from datetime import datetime
from typing import Literal

from fastapi import Depends, FastAPI, HTTPException, Response
from pydantic import BaseModel, ConfigDict, Field

from backend.database import PromptRepository

app = FastAPI(title="PromptVault", version="0.1.0")


class PromptCreate(BaseModel):
    model_config = ConfigDict(str_strip_whitespace=True, extra="forbid")

    name: str = Field(min_length=1, max_length=100)
    category: Literal["Coding", "Data Science", "NLP", "Agents", "Other"]
    version: str = Field(min_length=1, max_length=20)
    content: str = Field(min_length=1, max_length=5000)


class PromptRead(PromptCreate):
    id: int
    created_at: datetime


def get_repository():
    return PromptRepository()


@app.get("/api/prompts", response_model=list[PromptRead])
def list_prompts(repo: PromptRepository = Depends(get_repository)):
    return repo.list()


@app.post("/api/prompts", response_model=PromptRead, status_code=201)
def create_prompt(prompt: PromptCreate, repo: PromptRepository = Depends(get_repository)):
    return repo.create(prompt)


@app.delete("/api/prompts/{prompt_id}", status_code=204)
def delete_prompt(prompt_id: int, repo: PromptRepository = Depends(get_repository)):
    if not repo.delete(prompt_id):
        raise HTTPException(status_code=404, detail="Prompt not found")
    return Response(status_code=204)


@app.get("/api/health")
def health():
    return {"status": "ok"}


@app.get("/api/ready")
def readiness(repo: PromptRepository = Depends(get_repository)):
    try:
        repo.ping()
    except Exception:
        raise HTTPException(status_code=503, detail="Database unavailable") from None
    return {"status": "ready"}


@app.get("/api/instance")
def instance():
    return {"instance": socket.gethostname()}
