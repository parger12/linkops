"""Storage layer: Postgres for links, Redis stream for click events."""

from __future__ import annotations

from typing import Protocol

import redis
from psycopg_pool import ConnectionPool

SCHEMA = """
CREATE TABLE IF NOT EXISTS links (
    code        TEXT PRIMARY KEY,
    url         TEXT NOT NULL,
    clicks      BIGINT NOT NULL DEFAULT 0,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
"""


class Storage(Protocol):
    def create_link(self, code: str, url: str) -> bool: ...
    def get_url(self, code: str) -> str | None: ...
    def get_stats(self, code: str) -> dict | None: ...
    def publish_click(self, code: str) -> None: ...
    def ping(self) -> bool: ...


class PostgresRedisStorage:
    def __init__(self, database_url: str, redis_url: str, stream: str) -> None:
        self.pool = ConnectionPool(database_url, min_size=1, max_size=10, open=True)
        self.redis = redis.Redis.from_url(redis_url)
        self.stream = stream
        with self.pool.connection() as conn:
            conn.execute(SCHEMA)

    def create_link(self, code: str, url: str) -> bool:
        with self.pool.connection() as conn:
            cur = conn.execute(
                "INSERT INTO links (code, url) VALUES (%s, %s) ON CONFLICT DO NOTHING",
                (code, url),
            )
            return cur.rowcount == 1

    def get_url(self, code: str) -> str | None:
        cached = self.redis.get(f"link:{code}")
        if cached:
            return cached.decode()
        with self.pool.connection() as conn:
            row = conn.execute("SELECT url FROM links WHERE code = %s", (code,)).fetchone()
        if row:
            self.redis.set(f"link:{code}", row[0], ex=3600)
            return row[0]
        return None

    def get_stats(self, code: str) -> dict | None:
        with self.pool.connection() as conn:
            row = conn.execute(
                "SELECT code, url, clicks, created_at FROM links WHERE code = %s", (code,)
            ).fetchone()
        if not row:
            return None
        return {"code": row[0], "url": row[1], "clicks": row[2], "created_at": row[3].isoformat()}

    def publish_click(self, code: str) -> None:
        self.redis.xadd(self.stream, {"code": code}, maxlen=100_000, approximate=True)

    def ping(self) -> bool:
        try:
            with self.pool.connection() as conn:
                conn.execute("SELECT 1")
            return bool(self.redis.ping())
        except Exception:
            return False
