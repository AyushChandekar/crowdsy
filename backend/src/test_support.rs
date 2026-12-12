//! Helpers for integration tests. Compiled into the library so `tests/*.rs`
//! can build the exact same router the server uses, without any external
//! service being reachable.

use std::sync::Arc;

use axum::Router;

use crate::config::Config;
use crate::firebase::FirebaseClient;
use crate::routes::build_router;
use crate::state::AppState;

/// Application state with whatever the environment provides:
/// * database — only when `SUPABASE_DB_URL` is set (migrations run, idempotent),
/// * Firebase — service account only when the key file exists,
/// * PET model — never loaded (fast, hermetic tests).
pub async fn test_state() -> AppState {
    let cfg = Config::from_env();
    let db = crate::state::connect_db(&cfg)
        .await
        .unwrap_or_else(|e| {
            tracing::warn!("test state: database unavailable ({e}) — continuing without it");
            None
        });
    let firebase = Arc::new(FirebaseClient::new(&cfg).unwrap_or_else(|e| {
        tracing::warn!("test state: Firebase unavailable ({e}) — continuing without it");
        FirebaseClient::unconfigured()
    }));
    let http = reqwest::Client::builder()
        .timeout(std::time::Duration::from_secs(10))
        .build()
        .expect("http client");
    AppState {
        cfg: Arc::new(cfg),
        db,
        firebase,
        http,
        pet: Arc::new(None),
        pet_remote: None,
    }
}

/// The production router with a test-provided state.
pub fn build_test_app(state: AppState) -> Router {
    build_router(state)
}
