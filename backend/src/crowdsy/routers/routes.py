"""Safe-routing endpoint for the ML microservice.

POST /ml/route - compute a safe route given crowd tiles and weather risk
                 (both pre-fetched and passed by the Spring Boot backend).
"""

from __future__ import annotations

import logging

from fastapi import APIRouter

from crowdsy.config import settings
from crowdsy.ml.route_engine import RouteEngine
from crowdsy.schemas import RouteComputeRequest, RouteComputeResponse

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/ml")

_route_engine: RouteEngine | None = None


def _get_route_engine() -> RouteEngine:
    global _route_engine
    if _route_engine is None:
        _route_engine = RouteEngine()
    return _route_engine


@router.post(
    "/route",
    response_model=RouteComputeResponse,
    summary="Compute a safe route between two points",
)
async def compute_route(body: RouteComputeRequest) -> RouteComputeResponse:
    """Compute a pedestrian-safe route.

    The Spring Boot backend pre-fetches crowd tiles and weather risk,
    then passes them here for the A* pathfinding computation.
    """
    # Convert the crowd_tiles list[dict] into the format RouteEngine expects.
    # Each tile needs at least: lat, lon, densityValue.
    tiles = [
        {
            "lat": t.get("lat", 0.0),
            "lon": t.get("lon", 0.0),
            "densityValue": t.get("density_value", t.get("densityValue", 0.0)),
            "densityLevel": t.get("density_level", t.get("densityLevel", "LOW")),
        }
        for t in body.crowd_tiles
    ]

    # Convert the scalar weather_risk into the weather_data dict that
    # RouteEngine._weather_risk_score() expects.  We map the pre-computed
    # risk (0-1) into a synthetic rainfall value so the engine's existing
    # risk function produces the same score.
    # _weather_risk_score normalises rainfall as min(rain / 50, 1.0), so
    # rainfall = weather_risk * 50 reproduces the original score.
    weather_data = {"rainfall": body.weather_risk * 50.0} if body.weather_risk > 0 else {}

    engine = _get_route_engine()
    result = engine.compute_route(
        origin=(body.origin_lat, body.origin_lon),
        destination=(body.dest_lat, body.dest_lon),
        crowd_tiles=tiles,
        weather_data=weather_data,
        preference=body.preference,
    )

    return RouteComputeResponse(
        route=result["route"],
        total_distance=result["total_distance"],
        total_cost=result["total_cost"],
        preference=body.preference,
    )
