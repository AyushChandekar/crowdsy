//! HTTP routing. All `/api/**` routes sit behind Firebase ID-token auth.

pub mod crowd;
pub mod environment;
pub mod health;
pub mod location;
pub mod lost_person;
pub mod pet;
pub mod routes_api;
pub mod sos;
pub mod user_alerts;
pub mod alerts;

use axum::extract::DefaultBodyLimit;
use axum::routing::{delete, get, post, put};
use axum::{middleware, Router};
use tower_http::cors::{Any, CorsLayer};

use crate::auth::require_auth;
use crate::state::AppState;

pub fn build_router(state: AppState) -> Router {
    // Phone photos / report images are multipart bodies — allow up to 20 MB
    // (axum's default is 2 MB, which rejects typical camera JPEGs).
    let body_limit = DefaultBodyLimit::max(20 * 1024 * 1024);

    let protected = Router::new()
        // ── Location / crowd tiles ────────────────────────────────────────
        .route("/location/update", post(location::update_location))
        .route("/location/tiles", get(location::get_tiles))
        .route("/location/users", get(location::get_users))
        .route("/crowd/heatmap", get(crowd::get_heatmap))
        .route("/crowd/predict/:tile_id", get(crowd::predict_density))
        .route("/crowd/estimate", post(crowd::estimate_crowd))
        // ── Routing (legacy server-side contract; app routes via OSRM) ─────
        .route("/routes/safe", get(routes_api::get_safe_route))
        // ── SOS ────────────────────────────────────────────────────────────
        .route("/sos", get(sos::list_sos))
        .route("/sos/create", post(sos::create_sos))
        .route("/sos/stats", get(sos::get_stats))
        .route("/sos/:sos_id/status", put(sos::update_status))
        // ── Lost persons ───────────────────────────────────────────────────
        .route("/lost-person/create", post(lost_person::create_report))
        .route("/lost-person/list", get(lost_person::list_approved))
        .route("/lost-person/:report_id", get(lost_person::get_report))
        .route("/lost-persons", get(lost_person::list_reports))
        .route("/lost-persons/pending", get(lost_person::list_pending))
        .route(
            "/lost-persons/:report_id/approve",
            put(lost_person::approve_report),
        )
        .route(
            "/lost-persons/:report_id/reject",
            put(lost_person::reject_report),
        )
        .route(
            "/lost-persons/:report_id",
            delete(lost_person::delete_report),
        )
        // ── Alert broadcasts ───────────────────────────────────────────────
        .route("/alerts", get(alerts::list_alerts).post(alerts::create_alert))
        .route(
            "/alerts/:alert_id",
            put(alerts::update_alert).delete(alerts::delete_alert),
        )
        // ── Per-user crowd-surge alerts ────────────────────────────────────
        .route("/user-alerts", get(user_alerts::list_user_alerts))
        .route(
            "/user-alerts/:alert_id/dismiss",
            put(user_alerts::dismiss_user_alert),
        )
        // ── Environment ────────────────────────────────────────────────────
        .route("/environment/status", get(environment::get_environment_status))
        // ── Legacy Java API aliases (kept for drop-in compatibility) ───────
        .route(
            "/admin/lost-person/pending",
            get(lost_person::list_pending),
        )
        .route(
            "/admin/lost-person/approve",
            post(lost_person::approve_report_by_query),
        )
        .route(
            "/admin/lost-person/reject",
            post(lost_person::reject_report_by_query),
        )
        .route("/admin/alerts/broadcast", post(alerts::create_alert))
        .route("/admin/sos/stats", get(sos::get_stats))
        .layer(middleware::from_fn_with_state(state.clone(), require_auth))
        .with_state(state.clone());

    let cors = CorsLayer::new()
        .allow_origin(Any)
        .allow_methods(Any)
        .allow_headers(Any);

    Router::new()
        .route("/health", get(health::health))
        .with_state(state)
        .nest("/api", protected)
        .layer(cors)
        .layer(body_limit)
}

/// Router for the dedicated PET replica (`CROWDNAVIA_ROLE=pet`).
///
/// Deliberately minimal: a health probe and the estimation endpoint. No auth
/// middleware, no database and no CORS — this service is called server-to-server
/// by the API process and optionally guarded by a shared secret.
pub fn build_pet_router(state: pet::PetServiceState) -> Router {
    Router::new()
        .route("/health", get(health::pet_health))
        .route("/pet/estimate", post(pet::estimate))
        .with_state(state)
        // Phone photos are multipart bodies; axum's 2 MB default is too small.
        .layer(DefaultBodyLimit::max(20 * 1024 * 1024))
}
