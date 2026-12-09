"""Pydantic schemas for the Crowdsy ML microservice API contracts."""

from __future__ import annotations

from pydantic import BaseModel, Field, ConfigDict
from pydantic.alias_generators import to_camel


class CrowdsyBaseModel(BaseModel):
    """Base model that automatically converts camelCase JSON to snake_case fields."""
    model_config = ConfigDict(
        alias_generator=to_camel,
        populate_by_name=True,
        from_attributes=True,
    )


# -- Prediction (LSTM + ARIMA ensemble) ----------------------------------------


class PredictionRequest(CrowdsyBaseModel):
    tile_id: str = Field(..., min_length=1, description="Geohash tile identifier")
    density_history: list[float] = Field(
        ..., min_length=1, description="Chronological density readings"
    )


class PredictionResponse(CrowdsyBaseModel):
    tile_id: str
    current_density: float
    predicted_density: float
    lstm_prediction: float
    arima_prediction: float
    model_used: str


# -- PET crowd estimation ------------------------------------------------------


class EstimationResponse(CrowdsyBaseModel):
    person_count: int
    density_value: float
    density_level: str
    points: list[list[float]] = Field(
        default_factory=list,
        description="Detected person coordinates as [[x, y], ...] from PET model",
    )


# -- Safe route computation ----------------------------------------------------


class RouteComputeRequest(CrowdsyBaseModel):
    origin_lat: float = Field(..., ge=-90.0, le=90.0)
    origin_lon: float = Field(..., ge=-180.0, le=180.0)
    dest_lat: float = Field(..., ge=-90.0, le=90.0)
    dest_lon: float = Field(..., ge=-180.0, le=180.0)
    preference: str = Field("safest", pattern="^(nearest|safest)$")
    crowd_tiles: list[dict] = Field(
        default_factory=list,
        description="List of {lat, lon, density_value} dicts from Spring Boot",
    )
    weather_risk: float = Field(
        0.0, ge=0.0, le=1.0, description="Pre-computed weather risk score"
    )


class RouteComputeResponse(CrowdsyBaseModel):
    route: list[dict]
    total_distance: float
    total_cost: float
    preference: str


# -- Crowd Alert / Movement Analysis -------------------------------------------


class UserVector(CrowdsyBaseModel):
    user_id: str
    lat: float
    lon: float
    vx: float = Field(..., description="Velocity in X (Longitude) direction")
    vy: float = Field(..., description="Velocity in Y (Latitude) direction")


class MovementAnalysisRequest(CrowdsyBaseModel):
    target_user_id: str
    target_lat: float
    target_lon: float
    nearby_users: list[UserVector]
    threshold: int = Field(5, description="Number of people heading towards user to trigger alert")


class MovementAnalysisResponse(CrowdsyBaseModel):
    is_alert: bool
    surge_intensity: float
    suggested_direction: str | None = None
    message: str | None = None
