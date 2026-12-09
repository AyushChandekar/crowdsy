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
    HOST: str = "0.0.0.0"
    PORT: int = 8000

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

    # -- PET crowd estimation model --------------------------------------------
    PET_WEIGHTS_PATH: str = "src/crowdsy/ml/pet/PET_Finetuned.safetensors"
    PET_DEVICE: str = "cpu"
    PET_THRESHOLD: float = 0.25  # Lowered to 0.25 for maximum detection sensitivity
    PET_OUTPUT_DIR: str = "src/crowdsy/ml/pet/outputs"


settings = Settings()
