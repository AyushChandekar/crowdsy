//! Health check (public, no auth) — same payload the Flutter tooling expects.

use axum::Json;
use serde_json::{json, Value};

pub async fn health() -> Json<Value> {
    Json(json!({
        "status": "UP",
        "service": "crowdnavia-api",
        "timestamp": chrono::Utc::now().to_rfc3339()
    }))
}

/// Health check for a dedicated PET replica (`CROWDNAVIA_ROLE=pet`).
pub async fn pet_health() -> Json<Value> {
    Json(json!({
        "status": "UP",
        "service": "crowdnavia-pet",
        "timestamp": chrono::Utc::now().to_rfc3339()
    }))
}
