//! CrowdNavia unified Rust backend — binary entry point.
//!
//! One service replaces the old Spring Boot API *and* the Python ML
//! microservice: HTTP APIs, business rules, geospatial processing, scheduled
//! jobs, the FCM integration and native Rust PET inference all live here.
//!
//! Run with `cargo run` (see the repository README for local development).

use std::sync::Arc;
use std::time::Duration;

use tracing_subscriber::EnvFilter;

use crowdnavia_backend::config::{Config, ServiceRole};
use crowdnavia_backend::routes::pet::PetServiceState;
use crowdnavia_backend::services::pet::PetEngine;
use crowdnavia_backend::services::pet_remote::RemotePetPool;
use crowdnavia_backend::state::AppState;
use crowdnavia_backend::{firebase, jobs, routes, state};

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
        "starting CrowdNavia backend on {} (project: {}, role: {:?})",
        cfg.bind_addr,
        cfg.firebase_project_id,
        cfg.role
    );

    match cfg.role {
        ServiceRole::Pet => run_pet_replica(cfg).await,
        ServiceRole::Api => run_api(cfg).await,
    }
}

/// Dedicated PET inference replica (`CROWDNAVIA_ROLE=pet`).
///
/// Loads only the Candle checkpoint: no database pool, no Firebase client and
/// no background jobs, so the entire RAM budget goes to the model.
async fn run_pet_replica(cfg: Config) -> anyhow::Result<()> {
    let engine = PetEngine::load(
        &cfg.pet_model_path,
        cfg.pet_canvas_width,
        cfg.pet_canvas_height,
        cfg.pet_threshold,
    )
    .map_err(|error| anyhow::anyhow!("PET replica cannot start: {error}"))?;

    tracing::info!(
        "PET replica ready — checkpoint {} loaded (CPU, canvas {}x{})",
        cfg.pet_model_path.display(),
        cfg.pet_canvas_width,
        cfg.pet_canvas_height
    );

    let addr = cfg.bind_addr.clone();
    let shared_secret = cfg.pet_shared_secret.clone();
    let app = routes::build_pet_router(PetServiceState {
        engine: Arc::new(engine),
        cfg: Arc::new(cfg),
        shared_secret,
    });

    let listener = tokio::net::TcpListener::bind(&addr).await?;
    tracing::info!("PET replica listening on http://{addr}");
    axum::serve(listener, app).await?;
    Ok(())
}

/// The public API. Uses a local PET engine when one was compiled in and loaded,
/// and otherwise dispatches crowd estimation to `PET_SERVICE_URLS` replicas.
async fn run_api(cfg: Config) -> anyhow::Result<()> {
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
        Ok(engine) => {
            tracing::info!("local PET engine active — crowd estimation runs in-process");
            Some(engine)
        }
        Err(e) => {
            tracing::warn!("no local PET engine available: {e}");
            None
        }
    };

    // ── Remote PET replicas (used when there is no local engine) ───────────
    let pet_remote = if cfg.pet_service_urls.is_empty() {
        None
    } else {
        tracing::info!(
            "crowd estimation will be dispatched to {} PET replica(s): {}",
            cfg.pet_service_urls.len(),
            cfg.pet_service_urls.join(", ")
        );
        Some(Arc::new(RemotePetPool::new(
            cfg.pet_service_urls.clone(),
            cfg.pet_shared_secret.clone(),
            http.clone(),
        )))
    };

    if pet.is_none() && pet_remote.is_none() {
        tracing::warn!(
            "crowd estimation is not configured — /api/crowd/estimate will return 503. \
             Build with the native-pet feature, or set PET_SERVICE_URLS to one or more \
             PET replicas (see README §11)."
        );
    }

    let state = AppState {
        cfg: Arc::new(cfg),
        db,
        firebase,
        http,
        pet: Arc::new(pet),
        pet_remote,
    };

    // ── Background prediction job (5-minute cadence) ───────────────────────
    tokio::spawn(jobs::prediction_loop(state.clone()));

    // ── HTTP server ────────────────────────────────────────────────────────
    let addr = state.cfg.bind_addr.clone();
    let app = routes::build_router(state);
    let listener = tokio::net::TcpListener::bind(&addr).await?;
    tracing::info!("CrowdNavia backend listening on http://{addr}");
    axum::serve(listener, app).await?;
    Ok(())
}
