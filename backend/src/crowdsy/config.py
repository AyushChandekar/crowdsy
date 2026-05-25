"""Application settings for the Crowdsy ML microservice."""

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    """Configuration for the Crowdsy ML microservice.

    Values are loaded from environment variables first, then from a ``.env``
    file in the working directory.
    """

    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        case_sensitive=False,
        extra="ignore",
    )

    # -- General ---------------------------------------------------------------
    APP_NAME: str = "Crowdsy"
    DEBUG: bool = False

    # -- Crowd-density grid settings -------------------------------------------
    GRID_SIZE_METERS: float = 100.0
    TILE_AREA: float = 10000.0           # 100 m x 100 m
    DENSITY_THRESHOLD_LOW: float = 0.5   # persons per m**2
    DENSITY_THRESHOLD_HIGH: float = 2.0  # persons per m**2

    # -- Route scoring weights (must sum to 1.0) -------------------------------
    ROUTE_WEIGHT_DISTANCE: float = 0.4
    ROUTE_WEIGHT_DENSITY: float = 0.4
    ROUTE_WEIGHT_WEATHER: float = 0.2

    # -- ML model persistence --------------------------------------------------
    ML_MODEL_PATH: str = "models"


settings = Settings()
