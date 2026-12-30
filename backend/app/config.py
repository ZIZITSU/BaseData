"""Application settings, read from environment variables (see .env.example)."""

from functools import lru_cache

from pydantic_settings import BaseSettings


class Settings(BaseSettings):
    # The API logs in as clearissue_app: no DELETE, row-level security applies.
    database_url: str = "postgresql://clearissue_app:clearissue_app@localhost:5433/clearissue"
    app_env: str = "development"
    ollama_base_url: str = "http://localhost:11434"
    ollama_model: str = "qwen3.5:9b"
    ollama_timeout_seconds: int = 300
    english_whisper_model: str = "small"
    bangla_whisper_model: str = "SayedShaun/bengali-whisper-medium-ct2"
    # Where the web app runs; emailed links point here.
    web_base_url: str = "http://localhost:3000"
    # Outgoing email. Empty host: emails are kept in memory (app.email.outbox),
    # which the tests read. In docker compose they go to Mailpit.
    smtp_host: str = ""
    smtp_port: int = 1025
    smtp_username: str = ""
    smtp_password: str = ""
    smtp_use_tls: bool = False
    mail_from: str = "ClearIssue <no-reply@clearissue.local>"
    # Uploaded attachments (a docker volume in development).
    upload_dir: str = "/data/uploads"
    # Session cookies are Secure (HTTPS only). docker-compose.yml turns this
    # off for local development over http, which Safari would otherwise refuse.
    cookie_secure: bool = True


@lru_cache
def get_settings() -> Settings:
    return Settings()
