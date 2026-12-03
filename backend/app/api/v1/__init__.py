"""Version 1 of the API. Each feature area gets its own module in this
package with an APIRouter, included here."""

from fastapi import APIRouter

from app.api.v1 import health

router = APIRouter()
router.include_router(health.router)
