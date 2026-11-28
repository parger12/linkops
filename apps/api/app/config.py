import os
from dataclasses import dataclass


@dataclass(frozen=True)
class Settings:
    database_url: str = os.getenv("DATABASE_URL", "postgresql://linkops:linkops@localhost:5432/linkops")
    redis_url: str = os.getenv("REDIS_URL", "redis://localhost:6379/0")
    base_url: str = os.getenv("BASE_URL", "http://localhost:8000")
    clicks_stream: str = os.getenv("CLICKS_STREAM", "clicks")
    code_length: int = int(os.getenv("CODE_LENGTH", "7"))


settings = Settings()
