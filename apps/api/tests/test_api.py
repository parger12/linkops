from datetime import UTC, datetime

import pytest
from fastapi.testclient import TestClient

from app import main


class FakeStorage:
    def __init__(self):
        self.links: dict[str, dict] = {}
        self.clicks: list[str] = []
        self.healthy = True

    def create_link(self, code, url):
        if code in self.links:
            return False
        self.links[code] = {"url": url, "clicks": 0, "created_at": datetime.now(UTC)}
        return True

    def get_url(self, code):
        link = self.links.get(code)
        return link["url"] if link else None

    def get_stats(self, code):
        link = self.links.get(code)
        if not link:
            return None
        return {"code": code, "url": link["url"], "clicks": link["clicks"],
                "created_at": link["created_at"].isoformat()}

    def publish_click(self, code):
        self.clicks.append(code)

    def ping(self):
        return self.healthy


@pytest.fixture
def storage():
    return FakeStorage()


@pytest.fixture
def client(storage, monkeypatch):
    monkeypatch.setattr(main, "_storage", storage)
    with TestClient(main.app) as c:
        yield c


def test_healthz(client):
    assert client.get("/healthz").json() == {"status": "ok"}


def test_readyz_reports_unhealthy_dependencies(client, storage):
    assert client.get("/readyz").status_code == 200
    storage.healthy = False
    assert client.get("/readyz").status_code == 503


def test_create_and_redirect(client, storage):
    resp = client.post("/api/links", json={"url": "https://example.com/page"})
    assert resp.status_code == 201
    code = resp.json()["code"]
    assert len(code) == 7

    redirect = client.get(f"/{code}", follow_redirects=False)
    assert redirect.status_code == 307
    assert redirect.headers["location"] == "https://example.com/page"
    assert storage.clicks == [code]


def test_rejects_invalid_url(client):
    assert client.post("/api/links", json={"url": "not-a-url"}).status_code == 422


def test_unknown_code_returns_404(client, storage):
    assert client.get("/nope", follow_redirects=False).status_code == 404
    assert storage.clicks == []


def test_stats(client):
    code = client.post("/api/links", json={"url": "https://example.com"}).json()["code"]
    stats = client.get(f"/api/links/{code}").json()
    assert stats["code"] == code and stats["clicks"] == 0


def test_metrics_exposed(client):
    client.get("/healthz")
    body = client.get("/metrics").text
    assert "http_requests_total" in body
    assert 'path="/healthz"' in body


def test_generate_code_alphabet():
    code = main.generate_code(32)
    assert len(code) == 32 and code.isalnum()
