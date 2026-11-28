from datetime import UTC, datetime

import pytest
from fastapi.testclient import TestClient

from backend.main import app, get_repository

PAYLOAD = {
    "name": "Code Reviewer",
    "category": "Coding",
    "version": "1.0",
    "content": "Review the supplied Python code.",
}


class FakeRepository:
    def __init__(self):
        self.rows = []
        self.next_id = 1

    def list(self):
        return self.rows[::-1]

    def create(self, prompt):
        row = dict(prompt.model_dump(), id=self.next_id, created_at=datetime.now(UTC))
        self.next_id += 1
        self.rows.append(row)
        return row

    def delete(self, prompt_id):
        for row in self.rows:
            if row["id"] == prompt_id:
                self.rows.remove(row)
                return True
        return False

    def ping(self):
        pass


@pytest.fixture
def client():
    repo = FakeRepository()
    app.dependency_overrides[get_repository] = lambda: repo
    try:
        with TestClient(app) as test_client:
            yield test_client
    finally:
        app.dependency_overrides.clear()


def test_health(client):
    assert client.get("/api/health").json() == {"status": "ok"}


def test_readiness(client):
    assert client.get("/api/ready").json() == {"status": "ready"}


def test_database_unavailable(client):
    class UnavailableRepository:
        def ping(self):
            raise RuntimeError("offline")

    app.dependency_overrides[get_repository] = UnavailableRepository
    assert client.get("/api/ready").status_code == 503


def test_create_and_list(client):
    assert client.get("/api/prompts").json() == []
    response = client.post("/api/prompts", json=PAYLOAD)
    assert response.status_code == 201
    assert response.json()["id"] == 1
    assert client.get("/api/prompts").json() == [response.json()]


@pytest.mark.parametrize(
    "field,value",
    [
        ("name", " "),
        ("content", ""),
        ("category", "Unknown"),
        ("version", "x" * 21),
        ("content", "x" * 5001),
    ],
)
def test_invalid_prompt(client, field, value):
    assert client.post("/api/prompts", json={**PAYLOAD, field: value}).status_code == 422


def test_instance(client):
    assert client.get("/api/instance").json()["instance"]


def test_delete_prompt(client):
    first = client.post("/api/prompts", json=PAYLOAD).json()
    second = client.post("/api/prompts", json=PAYLOAD).json()
    response = client.delete(f"/api/prompts/{first['id']}")
    assert response.status_code == 204
    assert response.content == b""
    assert client.get("/api/prompts").json() == [second]
    assert client.delete(f"/api/prompts/{first['id']}").status_code == 404


def test_delete_missing(client):
    assert client.delete("/api/prompts/99999").status_code == 404


def test_delete_invalid_id(client):
    assert client.delete("/api/prompts/not-an-id").status_code == 422
