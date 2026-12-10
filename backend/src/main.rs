//! Crowdsy unified Rust backend — binary entry point.
//!
//! One service replaces the old Spring Boot API *and* the Python ML
//! microservice: HTTP APIs, business rules, geospatial processing, scheduled
//! jobs, FCM/Twilio integrations and native Rust PET inference all live here.
//!
//! Run with `cargo run` (see the repository README for local development).

use std::sync::Arc;
use std::time::Duration;

use tracing_subscriber::EnvFilter;

use crowdsy_backend::config::Config;
use crowdsy_backend::services::pet::PetEngine;
use crowdsy_backend::state::AppState;
use crowdsy_backend::{firebase, jobs, routes, state};

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    tracing_subscriber::fmt()
        .with_env_filter(
            EnvFilter::try_from_default_env()
                .unwrap_or_else(|_| EnvFilter::new("info,sqlx=warn,tower_http=info")),
        )
        .init();

    let cfg = Config::from_env();
    tracing::info!(
        "starting Crowdsy backend on {} (project: {})",
        cfg.bind_addr,
        cfg.firebase_project_id
    );

    // ── Database (Supabase Postgres + PostGIS) ─────────────────────────────
    let db = state::connect_db(&cfg).await?;

    // ── Firebase (ID tokens always; Firestore/FCM need a service account) ──
    let firebase = match firebase::FirebaseClient::new(&cfg) {
        Ok(f) => {
            if !f.has_service_account() {
                tracing::warn!(
                    "FIREBASE_SERVICE_ACCOUNT_KEY not set — admin/SOS profile lookups and \
                     push notifications will be disabled until configured"
                );
            }
            Arc::new(f)
        }
        Err(e) => {
            tracing::error!("Firebase client init failed: {e}");
            return Err(anyhow::anyhow!(e));
        }
    };

    // ── Shared HTTP client for outbound calls ──────────────────────────────
    let http = reqwest::Client::builder()
        .timeout(Duration::from_secs(20))
        .build()?;

    // ── Native Rust PET checkpoint (SafeTensors, CPU) ──────────────────────
    let pet: Option<PetEngine> = match PetEngine::load(
        &cfg.pet_model_path,
        cfg.pet_canvas_width,
        cfg.pet_canvas_height,
        cfg.pet_threshold,
    ) {
        Ok(engine) => Some(engine),
        Err(e) => {
            tracing::warn!(
                "PET model not available — /api/crowd/estimate will return 503 until \
                 PET_Finetuned.safetensors is placed at {}: {e}",
                cfg.pet_model_path.display()
            );
            None
        }
    };

    let state = AppState {
        cfg: Arc::new(cfg),
        db,
        firebase,
        http,
        pet: Arc::new(pet),
    };

    // ── Background prediction job (5-minute cadence) ───────────────────────
    tokio::spawn(jobs::prediction_loop(state.clone()));

    // ── HTTP server ────────────────────────────────────────────────────────
    let addr = state.cfg.bind_addr.clone();
    let app = routes::build_router(state);
    let listener = tokio::net::TcpListener::bind(&addr).await?;
    tracing::info!("Crowdsy backend listening on http://{addr}");
    axum::serve(listener, app).await?;
    Ok(())
}
