"""Version 1 of the API. Each feature area gets its own module in this
package with an APIRouter, included here."""

from fastapi import APIRouter

from app.api.v1 import (
    admin,
    audit,
    auth,
    categories,
    complaints,
    emergency,
    health,
    intake,
    lifecycle,
    manage,
    notifications,
    platform,
    public,
    reports,
    review,
    tasks,
)

router = APIRouter()
router.include_router(health.router)
router.include_router(intake.router)
router.include_router(auth.router)
router.include_router(categories.router)
router.include_router(complaints.router)
router.include_router(lifecycle.router)
router.include_router(admin.router)
router.include_router(audit.router)
router.include_router(platform.router)
router.include_router(review.router)
router.include_router(manage.router)
router.include_router(tasks.router)
router.include_router(notifications.router)
router.include_router(public.router)
router.include_router(reports.router)
router.include_router(emergency.router)
