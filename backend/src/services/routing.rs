//! Server-side route computation — `GET /api/routes/safe`.
//!
//! The app's primary routing UX stays **client-side** (Flutter `RouteService`
//! calls the public OSRM API and inserts density-avoiding via-points); that
//! behaviour is preserved untouched. This module ports the same
//! nearest/safest algorithm to the server so the legacy Java API contract
//! (`RouteResponseDTO`) keeps working with equivalent output.

use crate::error::AppResult;
use crate::models::{RoutePointDto, RouteResponseDto};
use crate::services::geohash::{haversine_m, neighbors};
use crate::state::AppState;

/// Levels considered dangerous for the "safest" preference. The Flutter
/// client checks `RED|YELLOW|HIGH`; `MEDIUM` was added so the new
/// LOW/MEDIUM/HIGH labels keep the old GREEN/YELLOW/RED semantics.
pub fn is_dangerous_level(level: &str) -> bool {
    matches!(
        level.to_uppercase().as_str(),
        "RED" | "YELLOW" | "HIGH" | "MEDIUM"
    )
}

/// Straight line from origin to destination (the "nearest" route).
pub fn straight_route(origin: (f64, f64), dest: (f64, f64)) -> Vec<RoutePointDto> {
    vec![
        RoutePointDto {
            lat: origin.0,
            lon: origin.1,
        },
        RoutePointDto {
            lat: dest.0,
            lon: dest.1,
        },
    ]
}

/// Compute a via-point that steers the corridor away from dangerous tiles —
/// faithful port of Flutter `_computeSafestRoute` (midpoint → centroid of
/// nearby dangerous tiles → perpendicular offset of ~0.003° × 3).
pub fn safest_via_point(
    origin: (f64, f64),
    dest: (f64, f64),
    dangerous: &[(f64, f64)],
) -> Option<(f64, f64)> {
    if dangerous.is_empty() {
        return None;
    }
    let mid_lat = (origin.0 + dest.0) / 2.0;
    let mid_lon = (origin.1 + dest.1) / 2.0;

    // Dangerous tiles within 500 m of the straight-line midpoint.
    let near: Vec<(f64, f64)> = dangerous
        .iter()
        .copied()
        .filter(|(tlat, tlon)| haversine_m(mid_lat, mid_lon, *tlat, *tlon) < 500.0)
        .collect();
    if near.is_empty() {
        return None;
    }

    let (mut center_lat, mut center_lon) = (0.0, 0.0);
    for (tlat, tlon) in &near {
        center_lat += tlat;
        center_lon += tlon;
    }
    center_lat /= near.len() as f64;
    center_lon /= near.len() as f64;

    let route_dx = dest.1 - origin.1;
    let route_dy = dest.0 - origin.0;
    let route_len = (route_dx * route_dx + route_dy * route_dy).sqrt();
    if route_len < 1e-8 {
        return None;
    }

    let perp_dx = -route_dy / route_len;
    let perp_dy = route_dx / route_len;

    let danger_dx = center_lon - mid_lon;
    let danger_dy = center_lat - mid_lat;
    let side = danger_dx * perp_dx + danger_dy * perp_dy;

    const OFFSET_DEG: f64 = 0.003;
    let factor = if side > 0.0 { -1.0 } else { 1.0 };
    let via_lat = mid_lat + factor * perp_dy * OFFSET_DEG * 3.0;
    let via_lon = mid_lon + factor * perp_dx * OFFSET_DEG * 3.0;
    Some((via_lat, via_lon))
}

/// Load dangerous tile centres near the origin→destination corridor.
async fn dangerous_tiles_near(
    state: &AppState,
    origin: (f64, f64),
    dest: (f64, f64),
) -> AppResult<Vec<(f64, f64)>> {
    let db = state.require_db()?;
    // Bounding box of the corridor padded by ~0.01° (≈1.1 km).
    let pad = 0.01;
    let min_lat = (origin.0.min(dest.0) - pad).max(-90.0);
    let max_lat = (origin.0.max(dest.0) + pad).min(90.0);
    let min_lon = (origin.1.min(dest.1) - pad).max(-180.0);
    let max_lon = (origin.1.max(dest.1) + pad).min(180.0);

    let rows: Vec<(f64, f64, String)> = sqlx::query_as(
        r#"SELECT lat, lon, density_level FROM crowd_tiles
           WHERE lat BETWEEN $1 AND $2 AND lon BETWEEN $3 AND $4"#,
    )
    .bind(min_lat)
    .bind(max_lat)
    .bind(min_lon)
    .bind(max_lon)
    .fetch_all(db)
    .await?;

    Ok(rows
        .into_iter()
        .filter(|(_, _, level)| is_dangerous_level(level))
        .map(|(lat, lon, _)| (lat, lon))
        .collect())
}

/// Compute the route for `preference` (`nearest` | `safest`).
pub async fn compute_route(
    state: &AppState,
    origin_lat: f64,
    origin_lon: f64,
    dest_lat: f64,
    dest_lon: f64,
    preference: &str,
) -> AppResult<RouteResponseDto> {
    let origin = (origin_lat, origin_lon);
    let dest = (dest_lat, dest_lon);
    let pref = preference.to_lowercase();

    let route = if pref == "safest" {
        match dangerous_tiles_near(state, origin, dest).await {
            Ok(dangerous) => match safest_via_point(origin, dest, &dangerous) {
                Some(via) => vec![
                    RoutePointDto {
                        lat: origin.0,
                        lon: origin.1,
                    },
                    RoutePointDto {
                        lat: via.0,
                        lon: via.1,
                    },
                    RoutePointDto {
                        lat: dest.0,
                        lon: dest.1,
                    },
                ],
                None => straight_route(origin, dest),
            },
            Err(e) => {
                tracing::warn!("tile lookup for safest route failed: {e}");
                straight_route(origin, dest)
            }
        }
    } else {
        straight_route(origin, dest)
    };

    let mut total_distance = 0.0;
    for pair in route.windows(2) {
        total_distance += haversine_m(pair[0].lat, pair[0].lon, pair[1].lat, pair[1].lon);
    }

    Ok(RouteResponseDto {
        route,
        total_distance,
        // The legacy response exposed a separate cost field; with the
        // distance/density/weather weights never implemented server-side the
        // honest value is the distance itself.
        total_cost: total_distance,
        preference: preference.to_string(),
    })
}

/// Neighbour tiles used by the location flow (re-export for handlers).
pub fn neighbor_tiles(tile_id: &str) -> Vec<String> {
    neighbors(tile_id)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dangerous_levels() {
        assert!(is_dangerous_level("RED"));
        assert!(is_dangerous_level("yellow"));
        assert!(is_dangerous_level("HIGH"));
        assert!(is_dangerous_level("MEDIUM"));
        assert!(!is_dangerous_level("LOW"));
        assert!(!is_dangerous_level("GREEN"));
    }

    #[test]
    fn nearest_route_is_straight_line() {
        let route = straight_route((18.5, 73.8), (18.6, 73.9));
        assert_eq!(route.len(), 2);
        assert_eq!(route[0].lat, 18.5);
        assert_eq!(route[1].lon, 73.9);
    }

    #[test]
    fn no_dangerous_tiles_means_no_via_point() {
        let via = safest_via_point((18.5, 73.8), (18.6, 73.9), &[]);
        assert!(via.is_none());
    }

    #[test]
    fn dangerous_tile_far_from_midpoint_is_ignored() {
        // ~5 km away from the midpoint → beyond the 500 m filter.
        let via = safest_via_point((18.5, 73.8), (18.6, 73.9), &[(19.0, 74.3)]);
        assert!(via.is_none());
    }

    #[test]
    fn dangerous_tile_near_midpoint_produces_via_point() {
        let origin = (18.50, 73.80);
        let dest = (18.60, 73.90);
        // Right next to the midpoint (18.55, 73.85), slightly north.
        let via = safest_via_point(origin, dest, &[(18.552, 73.850)]);
        assert!(via.is_some());
        let (vlat, vlon) = via.unwrap();
        // Via point stays in the neighbourhood of the corridor.
        assert!((vlat - 18.55).abs() < 0.05);
        assert!((vlon - 73.85).abs() < 0.05);
        // It must differ from the plain midpoint.
        assert!((vlat - 18.55).abs() > 1e-6 || (vlon - 73.85).abs() > 1e-6);
    }

    #[test]
    fn degenerate_route_is_handled() {
        // Origin == destination → route_len ~0 → no via point, no panic.
        let via = safest_via_point((18.5, 73.8), (18.5, 73.8), &[(18.5, 73.8)]);
        assert!(via.is_none());
    }
}
