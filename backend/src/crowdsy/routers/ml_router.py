"""ML prediction and OpenCV estimation endpoints.

POST /ml/predict  - LSTM + ARIMA ensemble crowd density prediction
POST /ml/estimate - OpenCV crowd count from uploaded image
"""

from __future__ import annotations

import logging
from typing import Any

import numpy as np
from fastapi import APIRouter, File, HTTPException, UploadFile, status

from crowdsy.config import settings
from crowdsy.ml.arima_model import CrowdARIMAModel
from crowdsy.ml.lstm_model import CrowdLSTMModel
from crowdsy.ml.opencv_detector import CrowdDetector
from crowdsy.schemas import EstimationResponse, PredictionRequest, PredictionResponse
from crowdsy.services.geohash_service import calculate_density, classify_density

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/ml")

# Lazily-initialised ML models.
_lstm_model: CrowdLSTMModel | None = None
_arima_model: CrowdARIMAModel | None = None
_cv_detector: CrowdDetector | None = None


def _get_lstm() -> CrowdLSTMModel:
    global _lstm_model
    if _lstm_model is None:
        _lstm_model = CrowdLSTMModel()
    return _lstm_model


def _get_arima() -> CrowdARIMAModel:
    global _arima_model
    if _arima_model is None:
        _arima_model = CrowdARIMAModel()
    return _arima_model


def _get_cv_detector() -> CrowdDetector:
    global _cv_detector
    if _cv_detector is None:
        _cv_detector = CrowdDetector()
    return _cv_detector


# -- Prediction ----------------------------------------------------------------


@router.post(
    "/predict",
    response_model=PredictionResponse,
    summary="Predict future crowd density for a tile (LSTM + ARIMA ensemble)",
)
async def predict_density(body: PredictionRequest) -> PredictionResponse:
    """Run LSTM and ARIMA models on the provided density history and
    return the ensemble (averaged) prediction.

    The Spring Boot backend supplies ``tile_id`` and ``density_history``.
    """
    tile_id = body.tile_id
    density_history = body.density_history
    current_density = density_history[-1] if density_history else 0.0

    # If not enough data for the models, return current density as fallback.
    if len(density_history) < 5:
        return PredictionResponse(
            tile_id=tile_id,
            current_density=current_density,
            predicted_density=current_density,
            lstm_prediction=current_density,
            arima_prediction=current_density,
            model_used="fallback",
        )

    series_array = np.array(density_history, dtype=np.float64)

    # Run both models.
    lstm = _get_lstm()
    arima = _get_arima()

    # LSTM prediction -- requires a trained model with at least seq_length readings.
    try:
        if not lstm._is_fitted:
            lstm.train(density_history)
        lstm_pred = lstm.predict(density_history)
    except Exception as exc:
        logger.warning("LSTM prediction failed: %s -- using current density", exc)
        lstm_pred = current_density

    # ARIMA prediction.
    try:
        arima.train(density_history)
        arima_preds = arima.predict(steps=1)
        arima_pred = arima_preds[0] if arima_preds else current_density
    except Exception as exc:
        logger.warning("ARIMA prediction failed: %s -- using current density", exc)
        arima_pred = current_density

    # Ensemble: simple average of both model outputs.
    predicted = (lstm_pred + arima_pred) / 2.0

    return PredictionResponse(
        tile_id=tile_id,
        current_density=round(current_density, 4),
        predicted_density=round(float(predicted), 4),
        lstm_prediction=round(float(lstm_pred), 4),
        arima_prediction=round(float(arima_pred), 4),
        model_used="ensemble",
    )


# -- OpenCV crowd estimation ---------------------------------------------------


@router.post(
    "/estimate",
    response_model=EstimationResponse,
    summary="Upload an image for OpenCV crowd count estimation",
)
async def estimate_crowd(
    file: UploadFile = File(..., description="JPEG or PNG image of a crowd"),
) -> EstimationResponse:
    """Accept an uploaded image, run the OpenCV crowd detector, and
    return the estimated person count along with a density classification.
    """
    if file.content_type not in ("image/jpeg", "image/png"):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Only JPEG and PNG images are accepted.",
        )

    contents = await file.read()
    if not contents:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Uploaded file is empty.",
        )

    detector = _get_cv_detector()
    count = detector.detect_from_bytes(contents)

    # Classify based on the configured tile area.
    density_value = calculate_density(count, area=settings.TILE_AREA)
    density_level = classify_density(
        density_value,
        settings.DENSITY_THRESHOLD_LOW,
        settings.DENSITY_THRESHOLD_HIGH,
    )

    return EstimationResponse(
        person_count=count,
        density_value=round(density_value, 4),
        density_level=density_level,
    )
