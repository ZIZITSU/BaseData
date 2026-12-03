"""Version 1 of the API. Each feature area gets its own module in this
package with an APIRouter, included here."""

from fastapi import APIRouter

from app.api.v1 import admin, auth, categories, complaints, health, platform

router = APIRouter()
router.include_router(health.router)
router.include_router(auth.router)
router.include_router(categories.router)
router.include_router(complaints.router)
router.include_router(admin.router)
router.include_router(platform.router)
