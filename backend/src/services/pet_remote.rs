//! Client for dedicated PET inference replicas.
//!
//! When the API process has no local PET engine (it was built without Candle,
//! or the checkpoint is missing), crowd estimation is forwarded to one of the
//! `PET_SERVICE_URLS` replicas. Replicas are tried in round-robin order and the
//! request fails over to the next one on any transport or upstream error, so a
//! sleeping or OOM-ing replica does not fail the user's request.

use std::sync::atomic::{AtomicUsize, Ordering};

use crate::error::{AppError, AppResult};
use crate::models::EstimateResponseDto;

/// Path every PET replica serves (see `routes::build_pet_router`).
const ESTIMATE_PATH: &str = "/pet/estimate";
/// Header carrying the optional shared secret.
pub const TOKEN_HEADER: &str = "X-Pet-Token";

pub struct RemotePetPool {
    urls: Vec<String>,
    secret: Option<String>,
    http: reqwest::Client,
    /// Rotates the starting replica so load spreads evenly across replicas.
    next: AtomicUsize,
}

impl RemotePetPool {
    pub fn new(urls: Vec<String>, secret: Option<String>, http: reqwest::Client) -> Self {
        Self {
            urls,
            secret,
            http,
            next: AtomicUsize::new(0),
        }
    }

    pub fn len(&self) -> usize {
        self.urls.len()
    }

    pub fn is_empty(&self) -> bool {
        self.urls.is_empty()
    }

    /// Forward one image to a healthy replica, returning the replica's result.
    pub async fn estimate(&self, image: &[u8], content_type: &str) -> AppResult<EstimateResponseDto> {
        if self.urls.is_empty() {
            return Err(AppError::Unavailable(
                "no PET replicas configured (set PET_SERVICE_URLS)".into(),
            ));
        }

        let start = self.next.fetch_add(1, Ordering::Relaxed) % self.urls.len();
        let mut last_error: Option<AppError> = None;

        for offset in 0..self.urls.len() {
            let base = &self.urls[(start + offset) % self.urls.len()];
            match self.try_one(base, image, content_type).await {
                Ok(response) => return Ok(response),
                Err(error) => {
                    tracing::warn!("PET replica {base} unavailable ({error}); failing over");
                    last_error = Some(error);
                }
            }
        }

        Err(last_error
            .unwrap_or_else(|| AppError::Unavailable("no PET replica responded".into())))
    }

    async fn try_one(
        &self,
        base: &str,
        image: &[u8],
        content_type: &str,
    ) -> AppResult<EstimateResponseDto> {
        let endpoint = format!("{base}{ESTIMATE_PATH}");
        let extension = if content_type == "image/png" { "png" } else { "jpg" };
        let part = reqwest::multipart::Part::bytes(image.to_vec())
            .file_name(format!("upload.{extension}"))
            .mime_str(content_type)
            .map_err(|error| AppError::Internal(format!("invalid content type: {error}")))?;

        let mut request = self
            .http
            .post(&endpoint)
            .multipart(reqwest::multipart::Form::new().part("file", part));
        if let Some(secret) = &self.secret {
            request = request.header(TOKEN_HEADER, secret);
        }

        let response = request.send().await?;
        let status = response.status();
        let body = response.text().await.unwrap_or_default();
        if !status.is_success() {
            return Err(AppError::Unavailable(format!(
                "PET replica {base} returned {status}: {}",
                body.trim()
            )));
        }

        serde_json::from_str::<EstimateResponseDto>(&body).map_err(|error| {
            AppError::Internal(format!("PET replica {base} returned invalid JSON: {error}"))
        })
    }
}
