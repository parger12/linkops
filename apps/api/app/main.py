"""linkops API: create short links and redirect to the original URL."""

from __future__ import annotations

import logging
import secrets
import string
import time
from contextlib import asynccontextmanager
from typing import Annotated

from fastapi import Depends, FastAPI, HTTPException, Request
from fastapi.responses import RedirectResponse, Response
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Histogram, generate_latest
from pydantic import BaseModel, HttpUrl

from .config import settings
from .storage import PostgresRedisStorage, Storage

logging.basicConfig(level=logging.INFO, format='{"level":"%(levelname)s","msg":"%(message)s"}')
log = logging.getLogger("api")

ALPHABET = string.ascii_letters + string.digits

REQUESTS = Counter("http_requests_total", "HTTP requests", ["method", "path", "status"])
LATENCY = Histogram("http_request_duration_seconds", "Request latency", ["method", "path"])
LINKS_CREATED = Counter("links_created_total", "Short links created")
REDIRECTS = Counter("redirects_total", "Redirects served", ["result"])

_storage: Storage | None = None


def get_storage() -> Storage:
    assert _storage is not None, "storage not initialised"
    return _storage


@asynccontextmanager
async def lifespan(app: FastAPI):
    global _storage
    if _storage is None:
        _storage = PostgresRedisStorage(settings.database_url, settings.redis_url, settings.clicks_stream)
    log.info("api started")
    yield


StorageDep = Annotated[Storage, Depends(get_storage)]

app = FastAPI(title="linkops", version="0.1.0", lifespan=lifespan)


@app.middleware("http")
async def metrics_middleware(request: Request, call_next):
    start = time.perf_counter()
    response = await call_next(request)
    # route is resolved during call_next; use the template ("/{code}") to keep label cardinality low
    route = request.scope.get("route")
    path = route.path if route else "unmatched"
    LATENCY.labels(request.method, path).observe(time.perf_counter() - start)
    REQUESTS.labels(request.method, path, response.status_code).inc()
    return response


class LinkIn(BaseModel):
    url: HttpUrl


class LinkOut(BaseModel):
    code: str
    short_url: str
    url: str


def generate_code(length: int = settings.code_length) -> str:
    return "".join(secrets.choice(ALPHABET) for _ in range(length))


@app.get("/healthz", include_in_schema=False)
def healthz():
    return {"status": "ok"}


@app.get("/readyz", include_in_schema=False)
def readyz(storage: StorageDep):
    if not storage.ping():
        raise HTTPException(503, "dependencies unavailable")
    return {"status": "ready"}


@app.get("/metrics", include_in_schema=False)
def metrics():
    return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)


@app.post("/api/links", response_model=LinkOut, status_code=201)
def create_link(body: LinkIn, storage: StorageDep):
    for _ in range(5):
        code = generate_code()
        if storage.create_link(code, str(body.url)):
            LINKS_CREATED.inc()
            return LinkOut(code=code, short_url=f"{settings.base_url}/{code}", url=str(body.url))
    raise HTTPException(500, "could not allocate a unique code")


@app.get("/api/links/{code}")
def link_stats(code: str, storage: StorageDep):
    stats = storage.get_stats(code)
    if stats is None:
        raise HTTPException(404, "link not found")
    return stats


@app.get("/{code}")
def redirect(code: str, storage: StorageDep):
    url = storage.get_url(code)
    if url is None:
        REDIRECTS.labels("not_found").inc()
        raise HTTPException(404, "link not found")
    try:
        storage.publish_click(code)
    except Exception:  # analytics must never break redirects
        log.exception("failed to publish click")
    REDIRECTS.labels("ok").inc()
    return RedirectResponse(url, status_code=307)
