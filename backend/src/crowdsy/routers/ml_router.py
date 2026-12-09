"""PET crowd estimation endpoint.

POST /ml/estimate - PET transformer crowd count from uploaded image
"""

from __future__ import annotations

import logging

from fastapi import APIRouter, File, HTTPException, UploadFile, status

from crowdsy.config import settings
from crowdsy.ml.pet_detector import PETCrowdDetector
from crowdsy.schemas import EstimationResponse, MovementAnalysisRequest, MovementAnalysisResponse
from crowdsy.services.geohash_service import calculate_density, classify_density

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/ml")

# Lazily-initialised ML models.
_pet_detector: PETCrowdDetector | None = None


def _get_pet_detector() -> PETCrowdDetector:
    global _pet_detector
    if _pet_detector is None:
        _pet_detector = PETCrowdDetector(
            weights_path=settings.PET_WEIGHTS_PATH,
            device=settings.PET_DEVICE,
            threshold=settings.PET_THRESHOLD,
        )
    return _pet_detector


@router.post(
    "/estimate",
    response_model=EstimationResponse,
    summary="Upload an image for PET transformer crowd count estimation",
)
def estimate_crowd(
    file: UploadFile = File(..., description="JPEG or PNG image of a crowd"),
) -> EstimationResponse:
    """Accept an uploaded image, run the PET crowd detector, and return the
    estimated person count along with a density classification and per-person
    point coordinates.

    NOTE: This is a plain ``def`` (not ``async def``) so FastAPI automatically
    runs it in a thread-pool executor, keeping the event loop free during the
    CPU-heavy PET inference pass.
    """
    import cv2

    if file.content_type not in ("image/jpeg", "image/png"):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Only JPEG and PNG images are accepted.",
        )

    contents = file.file.read()  # sync read from the underlying file object
    if not contents:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Uploaded file is empty.",
        )

    # ── Server-side pre-downscale ────────────────────────────────────────────
    # Cap the image at MAX_SIDE pixels before handing it to the PET model.
    MAX_SIDE = 1280
    buf = __import__("numpy").frombuffer(contents, dtype=__import__("numpy").uint8)
    img_bgr = cv2.imdecode(buf, cv2.IMREAD_COLOR)
    if img_bgr is not None:
        h, w = img_bgr.shape[:2]
        max_side = max(h, w)
        if max_side > MAX_SIDE:
            scale = MAX_SIDE / max_side
            new_w = max(1, int(round(w * scale)))
            new_h = max(1, int(round(h * scale)))
            img_bgr = cv2.resize(img_bgr, (new_w, new_h), interpolation=cv2.INTER_AREA)
            ok, encoded = cv2.imencode(".jpg", img_bgr, [cv2.IMWRITE_JPEG_QUALITY, 90])
            if ok:
                contents = encoded.tobytes()
                logger.debug("Pre-downscaled image to %dx%d for PET inference", new_w, new_h)

    detector = _get_pet_detector()
    count, points = detector.detect_with_points(contents)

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
        points=points,
    )


# -- Movement Analysis / Crowd Alert ------------------------------------------


@router.post(
    "/analyze-movement",
    response_model=MovementAnalysisResponse,
    summary="Analyze movement of nearby users to detect potential crowd surges",
)
async def analyze_movement(body: MovementAnalysisRequest) -> MovementAnalysisResponse:
    """Detect if a user is in the path of a potential crowd surge.

    Calculates the dot product between nearby users' velocity vectors and
    the vector pointing towards the target user.
    """
    import math

    target_lat = body.target_lat
    target_lon = body.target_lon
    nearby_users = body.nearby_users
    threshold = body.threshold

    if not nearby_users:
        return MovementAnalysisResponse(is_alert=False, surge_intensity=0.0)

    heading_towards_count = 0
    avg_surge_vx = 0.0
    avg_surge_vy = 0.0

    for user in nearby_users:
        # Vector from nearby user to target user
        dx = target_lon - user.lon
        dy = target_lat - user.lat

        # Normalize the 'towards' vector
        mag = math.sqrt(dx*dx + dy*dy)
        if mag < 1e-9:
            continue
        ux, uy = dx/mag, dy/mag

        # Dot product with user velocity
        # If dot > 0, they are moving towards the target
        dot = user.vx * ux + user.vy * uy

        # We consider them 'heading towards' if dot product is positive
        # and velocity magnitude is non-trivial.
        if dot > 1e-7:
            heading_towards_count += 1
            avg_surge_vx += user.vx
            avg_surge_vy += user.vy

    is_alert = heading_towards_count >= threshold
    intensity = min(1.0, heading_towards_count / (threshold * 2)) if threshold > 0 else 0.0

    suggested_direction = None
    if is_alert:
        # Suggest moving opposite to the average surge direction
        # Or suggest a direction with least incoming flow (simplified)
        if abs(avg_surge_vx) > abs(avg_surge_vy):
            suggested_direction = "West" if avg_surge_vx > 0 else "East"
        else:
            suggested_direction = "South" if avg_surge_vy > 0 else "North"

    message = None
    if is_alert:
        message = f"Potential crowd surge! {heading_towards_count} people heading your way. Suggested direction: {suggested_direction}."

    return MovementAnalysisResponse(
        is_alert=is_alert,
        surge_intensity=round(intensity, 2),
        suggested_direction=suggested_direction,
        message=message
    )
