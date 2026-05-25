"""Crowdsy ML Microservice - called by Spring Boot backend.

Endpoints:
    POST /ml/predict  - crowd density prediction (LSTM + ARIMA ensemble)
    POST /ml/estimate - OpenCV crowd estimation from image
    POST /ml/route    - safe route computation
    GET  /health      - health check
"""

from __future__ import annotations

import logging
from contextlib import asynccontextmanager
from typing import AsyncIterator

import uvicorn
from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from crowdsy.config import settings

logger = logging.getLogger(__name__)


@asynccontextmanager
async def lifespan(app: FastAPI) -> AsyncIterator[None]:
    """Startup / shutdown lifecycle hook."""
    logger.info("Starting %s ML microservice ...", settings.APP_NAME)
    yield
    logger.info("Shutting down %s ML microservice.", settings.APP_NAME)


app = FastAPI(
    title="Crowdsy ML Service",
    version="0.2.0",
    description=(
        "ML-only microservice for crowd density prediction, "
        "OpenCV crowd estimation, and safe-route computation. "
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
from crowdsy.routers.routes import router as route_router  # noqa: E402

app.include_router(ml_router, tags=["ML"])
app.include_router(route_router, tags=["ML Routes"])


# -- Health check --------------------------------------------------------------
@app.get("/health", tags=["Health"])
async def health_check() -> dict[str, str]:
    return {"status": "ok", "service": "ml", "app": settings.APP_NAME}


# -- CLI entry point -----------------------------------------------------------
def start() -> None:
    """Launch the application via ``uvicorn``.

    Called by the ``crowdsy`` console script defined in ``pyproject.toml``.
    """
    uvicorn.run(
        "crowdsy.main:app",
        host="0.0.0.0",
        port=8000,
        reload=settings.DEBUG,
        log_level="debug" if settings.DEBUG else "info",
    )
