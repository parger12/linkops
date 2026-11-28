"""linkops worker: consumes click events from a Redis stream and aggregates them in Postgres."""

from __future__ import annotations

import logging
import os
import signal
import socket
from collections import Counter as Tally

import psycopg
import redis
from prometheus_client import Counter, Gauge, start_http_server

logging.basicConfig(level=logging.INFO, format='{"level":"%(levelname)s","msg":"%(message)s"}')
log = logging.getLogger("worker")

DATABASE_URL = os.getenv("DATABASE_URL", "postgresql://linkops:linkops@localhost:5432/linkops")
REDIS_URL = os.getenv("REDIS_URL", "redis://localhost:6379/0")
STREAM = os.getenv("CLICKS_STREAM", "clicks")
GROUP = os.getenv("CONSUMER_GROUP", "click-aggregators")
CONSUMER = os.getenv("CONSUMER_NAME", socket.gethostname())
BATCH_SIZE = int(os.getenv("BATCH_SIZE", "100"))
METRICS_PORT = int(os.getenv("METRICS_PORT", "9100"))

EVENTS = Counter("worker_events_processed_total", "Click events processed")
BATCHES = Counter("worker_batches_total", "Batches flushed to Postgres", ["result"])
LAG = Gauge("worker_stream_pending", "Messages pending in the consumer group")

running = True


def aggregate(messages: list[tuple[bytes, dict]]) -> Tally:
    """Collapse raw stream entries into {code: clicks}."""
    tally: Tally = Tally()
    for _msg_id, fields in messages:
        code = fields.get(b"code")
        if code:
            tally[code.decode()] += 1
    return tally


def flush(conn: psycopg.Connection, tally: Tally) -> None:
    with conn.transaction():
        conn.cursor().executemany(
            "UPDATE links SET clicks = clicks + %s WHERE code = %s",
            [(n, code) for code, n in tally.items()],
        )


def ensure_group(r: redis.Redis) -> None:
    try:
        r.xgroup_create(STREAM, GROUP, id="0", mkstream=True)
        log.info("created consumer group %s", GROUP)
    except redis.ResponseError as e:
        if "BUSYGROUP" not in str(e):
            raise


def stop(*_):
    global running
    running = False
    log.info("shutdown requested")


def main() -> None:
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    start_http_server(METRICS_PORT)

    r = redis.Redis.from_url(REDIS_URL)
    ensure_group(r)
    conn = psycopg.connect(DATABASE_URL, autocommit=True)
    log.info("worker %s consuming %s", CONSUMER, STREAM)

    # ">" = new messages; start with "0" once to re-process anything left un-acked by a crash
    cursor = "0"
    while running:
        resp = r.xreadgroup(GROUP, CONSUMER, {STREAM: cursor}, count=BATCH_SIZE, block=2000)
        messages = resp[0][1] if resp else []
        if cursor == "0" and not messages:
            cursor = ">"
            continue
        if not messages:
            LAG.set(r.xpending(STREAM, GROUP)["pending"])
            continue
        try:
            flush(conn, aggregate(messages))
            r.xack(STREAM, GROUP, *[m[0] for m in messages])
            EVENTS.inc(len(messages))
            BATCHES.labels("ok").inc()
        except psycopg.Error:
            BATCHES.labels("error").inc()
            log.exception("failed to flush batch, will retry")
            conn = psycopg.connect(DATABASE_URL, autocommit=True)
    conn.close()
    log.info("worker stopped")


if __name__ == "__main__":
    main()
