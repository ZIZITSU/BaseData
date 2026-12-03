"""Application settings, read from environment variables (see .env.example)."""

from functools import lru_cache

from pydantic_settings import BaseSettings


class Settings(BaseSettings):
    database_url: str = "postgresql://clearissue:clearissue@localhost:5433/clearissue"
    app_env: str = "development"


@lru_cache
def get_settings() -> Settings:
    return Settings()
