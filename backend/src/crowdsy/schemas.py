"""Pydantic schemas for the Crowdsy ML microservice API contracts."""

from __future__ import annotations

from pydantic import BaseModel, Field


# -- Prediction (LSTM + ARIMA ensemble) ----------------------------------------


class PredictionRequest(BaseModel):
    tile_id: str = Field(..., min_length=1, description="Geohash tile identifier")
    density_history: list[float] = Field(
        ..., min_length=1, description="Chronological density readings"
    )


class PredictionResponse(BaseModel):
    tile_id: str
    current_density: float
    predicted_density: float
    lstm_prediction: float
    arima_prediction: float
    model_used: str


# -- OpenCV crowd estimation ---------------------------------------------------


class EstimationResponse(BaseModel):
    person_count: int
    density_value: float
    density_level: str


# -- Safe route computation ----------------------------------------------------


class RouteComputeRequest(BaseModel):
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


class RouteComputeResponse(BaseModel):
    route: list[dict]
    total_distance: float
    total_cost: float
    preference: str
