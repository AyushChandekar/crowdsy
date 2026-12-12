//! Health check (public, no auth) — same payload the Flutter tooling expects.

use axum::Json;
use serde_json::{json, Value};

pub async fn health() -> Json<Value> {
    Json(json!({
        "status": "UP",
        "service": "crowdsy-api",
        "timestamp": chrono::Utc::now().to_rfc3339()
    }))
}

/// Health check for a dedicated PET replica (`CROWDSY_ROLE=pet`).
pub async fn pet_health() -> Json<Value> {
    Json(json!({
        "status": "UP",
        "service": "crowdsy-pet",
        "timestamp": chrono::Utc::now().to_rfc3339()
    }))
}
