//! Crowd endpoints: heatmap tiles, congestion prediction and PET-based
//! image crowd estimation.

use axum::extract::{Extension, Multipart, Path, Query, State};
use axum::Json;

use crate::auth::AuthUser;
use crate::config::Config;
use crate::error::{AppError, AppResult};
use crate::models::{CrowdTileDto, EstimateResponseDto, PredictionDto, TileBoundsQuery};
use crate::services::geohash::{calculate_density, classify_density_count};
use crate::services::pet::{EstimateOutput, PetEngine};
use crate::services::prediction::{holt_forecast, round4};
use crate::state::AppState;

/// GET /api/crowd/heatmap — identical data to `/api/location/tiles`
/// (the legacy Java API exposed both paths).
pub async fn get_heatmap(
    State(state): State<AppState>,
    Query(bounds): Query<TileBoundsQuery>,
) -> AppResult<Json<Vec<CrowdTileDto>>> {
    crate::routes::location::get_tiles(State(state), Query(bounds)).await
}

/// GET /api/crowd/predict/{tileId} — congestion forecast from the stored
/// density history (also refreshed by the background 5-minute job).
pub async fn predict_density(
    State(state): State<AppState>,
    Path(tile_id): Path<String>,
) -> AppResult<Json<PredictionDto>> {
    let db = state.require_db()?;

    // Last 24 readings, oldest first.
    let mut history: Vec<f64> = sqlx::query_scalar(
        "SELECT density_value FROM crowd_density_history WHERE tile_id = $1 \
         ORDER BY created_at DESC LIMIT 24",
    )
    .bind(&tile_id)
    .fetch_all(db)
    .await?;
    history.reverse();

    // Fall back to the tile's current density when no history exists yet
    // (matches the old Java fallback behaviour).
    if history.is_empty() {
        let current: Option<f64> =
            sqlx::query_scalar("SELECT density_value FROM crowd_tiles WHERE tile_id = $1")
                .bind(&tile_id)
                .fetch_optional(db)
                .await?;
        if let Some(current) = current {
            history.push(current);
        }
    }

    let (current, predicted) = holt_forecast(&history);

    sqlx::query(
        "INSERT INTO crowd_predictions (tile_id, current_density, predicted_density, \
         model_used, prediction_time) VALUES ($1, $2, $3, $4, now())",
    )
    .bind(&tile_id)
    .bind(current)
    .bind(predicted)
    .bind("holt-linear")
    .execute(db)
    .await?;

    Ok(Json(PredictionDto {
        tile_id,
        current_density: round4(current),
        predicted_density: round4(predicted),
        prediction_time: chrono::Utc::now().to_rfc3339(),
        model_used: "holt-linear".to_string(),
    }))
}

/// POST /api/crowd/estimate — native Rust PET crowd counting from an uploaded image.
/// Response keys (`personCount`, `points`, …) match the old Python service.
///
/// Runs inference locally when this process has a loaded PET engine (an
/// all-in-one deployment); otherwise the image is forwarded to a dedicated PET
/// replica configured through `PET_SERVICE_URLS`.
pub async fn estimate_crowd(
    State(state): State<AppState>,
    Extension(_user): Extension<AuthUser>,
    multipart: Multipart,
) -> AppResult<Json<EstimateResponseDto>> {
    let (bytes, content_type) = read_image(multipart).await?;

    if state.pet.as_ref().as_ref().is_some() {
        // Clone the Arc so the blocking inference runs on the blocking pool.
        let pet = state.pet.clone();
        let cfg = state.cfg.clone();
        let output = tokio::task::spawn_blocking(move || {
            let engine: &PetEngine = pet
                .as_ref()
                .as_ref()
                .ok_or_else(|| AppError::Unavailable("PET model not loaded".into()))?;
            engine.estimate(&bytes)
        })
        .await
        .map_err(|error| AppError::Internal(format!("inference task failed: {error}")))??;
        return Ok(Json(shape_response(output, &cfg)));
    }

    if let Some(remote) = state.pet_remote.as_ref() {
        if !remote.is_empty() {
            return Ok(Json(remote.estimate(&bytes, &content_type).await?));
        }
    }

    Err(AppError::Unavailable(
        "crowd estimation is not configured — this build has no PET engine and \
         no PET_SERVICE_URLS replicas are reachable. See README §11."
            .into(),
    ))
}

/// Read the uploaded image from a multipart body and confirm it is a JPEG or
/// PNG. Returns the bytes plus a normalized content type.
pub(crate) async fn read_image(mut multipart: Multipart) -> AppResult<(Vec<u8>, String)> {
    let mut image_bytes: Option<Vec<u8>> = None;
    let mut content_type: Option<String> = None;

    while let Some(field) = multipart.next_field().await? {
        let name = field.name().map(str::to_string).unwrap_or_default();
        if name == "file" || (name.is_empty() && image_bytes.is_none()) {
            let ct = field.content_type().map(|m| m.to_string());
            let bytes = field.bytes().await?;
            if !bytes.is_empty() {
                image_bytes = Some(bytes.to_vec());
                content_type = ct;
            }
        }
    }

    let bytes = image_bytes
        .ok_or_else(|| AppError::BadRequest("Image file is required".into()))?;

    // Trust the declared type when it is precise, otherwise fall back to the
    // magic bytes so a browser sending octet-stream still works.
    let declared = content_type.unwrap_or_default();
    let normalized = match declared.as_str() {
        "image/jpeg" | "image/png" => declared,
        _ => match crate::services::storage::sniff_image_type(&bytes) {
            Some(detected) => detected.to_string(),
            None => {
                return Err(AppError::BadRequest(
                    "Only JPEG and PNG images are accepted.".into(),
                ))
            }
        },
    };

    Ok((bytes, normalized))
}

/// Turn raw model output into the client-facing DTO (density is derived here so
/// PET replicas only need to return counts and points).
pub(crate) fn shape_response(output: EstimateOutput, cfg: &Config) -> EstimateResponseDto {
    let count = output.count as i64;
    EstimateResponseDto {
        person_count: output.count,
        density_value: round4(calculate_density(count, 0, cfg.tile_area)),
        density_level: classify_density_count(
            count,
            cfg.density_count_low,
            cfg.density_count_medium,
        )
        .to_string(),
        points: output.points,
    }
}
