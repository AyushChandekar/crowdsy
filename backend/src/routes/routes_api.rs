//! Legacy server-side routing endpoint (`GET /api/routes/safe`).

use axum::extract::{Query, State};
use axum::Json;

use crate::error::AppResult;
use crate::models::{RouteResponseDto, SafeRouteQuery};
use crate::services::routing::compute_route;
use crate::state::AppState;

/// GET /api/routes/safe?originLat=&originLon=&destLat=&destLon=&preference=
///
/// The Flutter app performs its own OSRM-based routing; this endpoint keeps
/// the old Java contract alive with the same nearest/safest behaviour.
pub async fn get_safe_route(
    State(state): State<AppState>,
    Query(query): Query<SafeRouteQuery>,
) -> AppResult<Json<RouteResponseDto>> {
    let pref = query.preference.to_lowercase();
    if pref != "nearest" && pref != "safest" {
        return Err(crate::error::AppError::BadRequest(
            "preference must be 'nearest' or 'safest'".into(),
        ));
    }
    let response = compute_route(
        &state,
        query.origin_lat,
        query.origin_lon,
        query.dest_lat,
        query.dest_lon,
        &pref,
    )
    .await?;
    Ok(Json(response))
}
