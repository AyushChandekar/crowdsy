"""Crowdsy ML Microservice - called by Spring Boot backend.

Endpoints:
    POST /ml/estimate - PET transformer crowd estimation from image
    GET  /health      - health check
"""

from __future__ import annotations

import logging
from contextlib import asynccontextmanager
from typing import AsyncIterator

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from crowdsy.config import settings

logger = logging.getLogger(__name__)


@asynccontextmanager
async def lifespan(app: FastAPI) -> AsyncIterator[None]:
    """Startup / shutdown lifecycle hook."""
    import asyncio
    import logging as _logging
    import sys

    # Ensure startup logs are always visible regardless of uvicorn's config.
    _logging.basicConfig(
        stream=sys.stdout,
        level=_logging.INFO,
        format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
        force=True,
    )

    logger.info("Starting %s ML microservice ...", settings.APP_NAME)

    # Pre-warm the PET model in a thread so the asyncio event loop stays free.
    loop = asyncio.get_running_loop()
    try:
        from crowdsy.routers.ml_router import _get_pet_detector

        def _warmup():
            logger.info("Pre-loading PET crowd detector (this may take ~30 s on CPU) ...")
            det = _get_pet_detector()
            det._ensure_model()
            logger.info("PET crowd detector ready — first /ml/estimate will be fast.")

        await loop.run_in_executor(None, _warmup)
    except Exception as exc:
        logger.warning("PET pre-warm failed (will retry on first request): %s", exc)

    yield
    logger.info("Shutting down %s ML microservice.", settings.APP_NAME)


app = FastAPI(
    title="Crowdsy ML Service",
    version="0.2.0",
    description=(
        "ML-only microservice for PET transformer crowd estimation. "
        "Called by the Spring Boot main API."
    ),
    lifespan=lifespan,
)

# -- CORS (permissive - Spring Boot is the primary caller) --------------------
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

# -- ML Routers ---------------------------------------------------------------
from crowdsy.routers.ml_router import router as ml_router  # noqa: E402

app.include_router(ml_router, tags=["ML"])


# -- Health check --------------------------------------------------------------
@app.get("/health", tags=["Health"])
async def health_check() -> dict[str, str]:
    return {"status": "ok", "service": "ml", "app": settings.APP_NAME}


# -- CLI entry point -----------------------------------------------------------
def start() -> None:
    """Launch the application via ``uvicorn``."""
    import uvicorn
    uvicorn.run(
        "crowdsy.main:app",
        host=settings.HOST,
        port=settings.PORT,
        reload=settings.DEBUG,
    )


if __name__ == "__main__":
    start()
