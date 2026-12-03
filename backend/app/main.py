"""FastAPI entry point. Every route is served under /api/v1 (SRS 8.4)."""

from collections.abc import AsyncIterator
from contextlib import asynccontextmanager

from fastapi import FastAPI

from app import errors
from app.api.v1 import router as v1_router
from app.db import pool


@asynccontextmanager
async def lifespan(_: FastAPI) -> AsyncIterator[None]:
    pool.open()
    yield
    pool.close()


app = FastAPI(title="ClearIssue API", version="0.1.0", lifespan=lifespan)
errors.register(app)
app.include_router(v1_router, prefix="/api/v1")
