//! Routes for the dedicated PET inference replica (`CROWDNAVIA_ROLE=pet`).
//!
//! This process loads only the Candle checkpoint — no database, no Firebase and
//! no background jobs — so the whole RAM budget is available to the model.

use std::sync::Arc;

use axum::extract::{Multipart, State};
use axum::http::HeaderMap;
use axum::Json;

use crate::config::Config;
use crate::error::{AppError, AppResult};
use crate::models::EstimateResponseDto;
use crate::services::pet::PetEngine;
use crate::services::pet_remote::TOKEN_HEADER;
use crate::routes::crowd::{read_image, shape_response};

#[derive(Clone)]
pub struct PetServiceState {
    pub engine: Arc<PetEngine>,
    pub cfg: Arc<Config>,
    /// When set, callers must present `X-Pet-Token: <secret>`.
    pub shared_secret: Option<String>,
}

/// POST /pet/estimate — multipart image in, counts + normalized points out.
pub async fn estimate(
    State(state): State<PetServiceState>,
    headers: HeaderMap,
    multipart: Multipart,
) -> AppResult<Json<EstimateResponseDto>> {
    if let Some(expected) = &state.shared_secret {
        let presented = headers
            .get(TOKEN_HEADER)
            .and_then(|value| value.to_str().ok());
        if presented != Some(expected.as_str()) {
            return Err(AppError::Unauthorized(
                "invalid or missing X-Pet-Token".into(),
            ));
        }
    }

    let (bytes, _content_type) = read_image(multipart).await?;

    let engine = state.engine.clone();
    let cfg = state.cfg.clone();
    let output = tokio::task::spawn_blocking(move || engine.estimate(&bytes))
        .await
        .map_err(|error| AppError::Internal(format!("inference task failed: {error}")))??;

    Ok(Json(shape_response(output, &cfg)))
}
