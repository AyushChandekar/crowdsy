//! Location updates, tile lookups and live user-location reads.
//! Port of the Java `LocationService` + `LocationController`.

use axum::extract::{Extension, Query, State};
use axum::Json;
use chrono::{DateTime, Utc};

use crate::auth::AuthUser;
use crate::error::{AppError, AppResult};
use crate::models::{CrowdTileDto, LocationUpdateDto, TileBoundsQuery, UserLocationDto};
use crate::services::geohash::{calculate_density, classify_density_count, encode, neighbors};
use crate::services::movement::{analyze_movement, UserVector};
use crate::state::AppState;

const GEOHASH_PRECISION: usize = 6;

type TileRow = (String, f64, f64, i64, i64, String, f64, DateTime<Utc>);

fn tile_from_row(row: TileRow) -> CrowdTileDto {
    CrowdTileDto {
        tile_id: row.0,
        lat: row.1,
        lon: row.2,
        user_count: row.3,
        opencv_count: row.4,
        density_level: row.5,
        density_value: row.6,
        updated_at: row.7.to_rfc3339(),
    }
}

const TILE_COLUMNS: &str =
    "tile_id, lat, lon, user_count::bigint, opencv_count::bigint, density_level, \
     density_value, updated_at";

/// POST /api/location/update — receive a GPS ping, update velocity, recompute
/// the crowd tile, raise surge alerts.
pub async fn update_location(
    State(state): State<AppState>,
    Extension(user): Extension<AuthUser>,
    Json(dto): Json<LocationUpdateDto>,
) -> AppResult<Json<CrowdTileDto>> {
    // Ownership: the ping must come from the authenticated user.
    if dto.user_id != user.uid {
        return Err(AppError::Forbidden(
            "userId does not match the authenticated user".into(),
        ));
    }
    if !(-90.0..=90.0).contains(&dto.lat) || !(-180.0..=180.0).contains(&dto.lon) {
        return Err(AppError::BadRequest("latitude/longitude out of range".into()));
    }

    let db = state.require_db()?;
    let tile_id = encode(dto.lat, dto.lon, GEOHASH_PRECISION);
    let now = Utc::now();

    // 1. Previous location → velocity (degrees/second).
    let prev: Option<(f64, f64, DateTime<Utc>)> =
        sqlx::query_as("SELECT lat, lon, updated_at FROM user_locations WHERE user_id = $1")
            .bind(&user.uid)
            .fetch_optional(db)
            .await?;

    let (mut vx, mut vy) = (0.0f64, 0.0f64);
    if let Some((prev_lat, prev_lon, prev_time)) = prev {
        let seconds = (now - prev_time).num_seconds();
        if seconds > 0 && seconds < 60 {
            vx = (dto.lon - prev_lon) / seconds as f64;
            vy = (dto.lat - prev_lat) / seconds as f64;
        }
    }

    // 2. Upsert the user's (privacy-preserving) location record.
    sqlx::query(
        r#"INSERT INTO user_locations (user_id, lat, lon, vx, vy, city, tile_id, geom, updated_at)
           VALUES ($1, $2, $3, $4, $5, $6, $7,
                   ST_SetSRID(ST_MakePoint($3, $2), 4326)::geography, now())
           ON CONFLICT (user_id) DO UPDATE SET
               lat = EXCLUDED.lat, lon = EXCLUDED.lon, vx = EXCLUDED.vx,
               vy = EXCLUDED.vy, city = EXCLUDED.city, tile_id = EXCLUDED.tile_id,
               geom = EXCLUDED.geom, updated_at = now()"#,
    )
    .bind(&user.uid)
    .bind(dto.lat)
    .bind(dto.lon)
    .bind(vx)
    .bind(vy)
    .bind(&dto.city)
    .bind(&tile_id)
    .execute(db)
    .await?;

    // 3. Nearby users in this tile + the 8 neighbouring tiles.
    let mut target_tiles = neighbors(&tile_id);
    target_tiles.push(tile_id.clone());
    let nearby_rows: Vec<(String, f64, f64, f64, f64)> = sqlx::query_as(
        "SELECT user_id, lat, lon, vx, vy FROM user_locations \
         WHERE tile_id = ANY($1) AND user_id <> $2",
    )
    .bind(&target_tiles)
    .bind(&user.uid)
    .fetch_all(db)
    .await?;

    let nearby: Vec<UserVector> = nearby_rows
        .into_iter()
        .map(|(user_id, lat, lon, vx, vy)| UserVector {
            user_id,
            lat,
            lon,
            vx,
            vy,
        })
        .collect();

    // 4. Crowd-surge analysis (same dot-product algorithm as the old
    //    Python `POST /ml/analyze-movement`).
    if !nearby.is_empty() {
        let analysis = analyze_movement(
            dto.lat,
            dto.lon,
            &nearby,
            state.cfg.crowd_alert_threshold,
        );
        if analysis.is_alert {
            sqlx::query(
                "INSERT INTO user_alerts (user_id, message, intensity, suggested_direction, \
                 created_at, is_read) VALUES ($1, $2, $3, $4, now(), false)",
            )
            .bind(&user.uid)
            .bind(analysis.message.clone().unwrap_or_default())
            .bind(analysis.surge_intensity)
            .bind(&analysis.suggested_direction)
            .execute(db)
            .await?;
            tracing::info!(
                "crowd alert raised for {}: {}",
                user.uid,
                analysis.message.unwrap_or_default()
            );
        }
    }

    // 5. Recompute tile density (GPS count + image count from estimation).
    let user_count: i64 =
        sqlx::query_scalar("SELECT COUNT(*) FROM user_locations WHERE tile_id = $1")
            .bind(&tile_id)
            .fetch_one(db)
            .await?;

    let opencv_count: i64 =
        sqlx::query_scalar("SELECT opencv_count::bigint FROM crowd_tiles WHERE tile_id = $1")
            .bind(&tile_id)
            .fetch_optional(db)
            .await?
            .unwrap_or(0);

    let density = calculate_density(user_count, opencv_count, state.cfg.tile_area);
    let density_level = classify_density_count(
        user_count + opencv_count,
        state.cfg.density_count_low,
        state.cfg.density_count_medium,
    )
    .to_string();

    let (center_lat, center_lon) = crate::services::geohash::decode(&tile_id);

    sqlx::query(
        r#"INSERT INTO crowd_tiles (tile_id, lat, lon, user_count, opencv_count,
                                    density_level, density_value, geom, updated_at)
           VALUES ($1, $2, $3, $4, $5, $6, $7,
                   ST_SetSRID(ST_MakePoint($3, $2), 4326)::geography, now())
           ON CONFLICT (tile_id) DO UPDATE SET
               lat = EXCLUDED.lat, lon = EXCLUDED.lon, user_count = EXCLUDED.user_count,
               opencv_count = EXCLUDED.opencv_count, density_level = EXCLUDED.density_level,
               density_value = EXCLUDED.density_value, geom = EXCLUDED.geom,
               updated_at = now()"#,
    )
    .bind(&tile_id)
    .bind(center_lat)
    .bind(center_lon)
    .bind(user_count)
    .bind(opencv_count)
    .bind(&density_level)
    .bind(density)
    .execute(db)
    .await?;

    // Density history for the prediction model.
    sqlx::query(
        "INSERT INTO crowd_density_history (tile_id, density_value, user_count, created_at) \
         VALUES ($1, $2, $3, now())",
    )
    .bind(&tile_id)
    .bind(density)
    .bind(user_count)
    .execute(db)
    .await?;

    tracing::debug!(
        "updated tile {tile_id} — users: {user_count}, density: {density}, level: {density_level}"
    );

    Ok(Json(CrowdTileDto {
        tile_id,
        lat: center_lat,
        lon: center_lon,
        user_count,
        opencv_count,
        density_level,
        density_value: density,
        updated_at: now.to_rfc3339(),
    }))
}

/// GET /api/location/tiles and GET /api/crowd/heatmap — tiles inside an
/// optional bounding box (PostGIS envelope query). Without a bbox every tile
/// is returned (the crowd-monitor screen consumes the full list).
pub async fn get_tiles(
    State(state): State<AppState>,
    Query(bounds): Query<TileBoundsQuery>,
) -> AppResult<Json<Vec<CrowdTileDto>>> {
    let db = state.require_db()?;

    let rows: Vec<TileRow> = match (
        bounds.min_lat,
        bounds.min_lon,
        bounds.max_lat,
        bounds.max_lon,
    ) {
        (Some(min_lat), Some(min_lon), Some(max_lat), Some(max_lon)) => {
            if min_lat > max_lat || min_lon > max_lon {
                return Err(AppError::BadRequest(
                    "min_lat/min_lon must be <= max_lat/max_lon".into(),
                ));
            }
            sqlx::query_as(&format!(
                "SELECT {TILE_COLUMNS} FROM crowd_tiles
                 WHERE ST_Intersects(geom,
                       ST_SetSRID(ST_MakeEnvelope($1, $2, $3, $4), 4326)::geography)"
            ))
            .bind(min_lon)
            .bind(min_lat)
            .bind(max_lon)
            .bind(max_lat)
            .fetch_all(db)
            .await?
        }
        _ => {
            sqlx::query_as(&format!(
                "SELECT {TILE_COLUMNS} FROM crowd_tiles ORDER BY updated_at DESC LIMIT 5000"
            ))
            .fetch_all(db)
            .await?
        }
    };

    Ok(Json(rows.into_iter().map(tile_from_row).collect()))
}

/// GET /api/location/users — live anonymised dots for the crowd map
/// (authenticated readers only, as the old Firestore rules allowed).
pub async fn get_users(
    State(state): State<AppState>,
) -> AppResult<Json<Vec<UserLocationDto>>> {
    let db = state.require_db()?;
    let rows: Vec<(String, f64, f64, f64, f64, Option<String>, Option<String>, DateTime<Utc>)> =
        sqlx::query_as(
            "SELECT user_id, lat, lon, vx, vy, city, tile_id, updated_at \
             FROM user_locations ORDER BY updated_at DESC LIMIT 5000",
        )
        .fetch_all(db)
        .await?;

    Ok(Json(
        rows.into_iter()
            .map(|(user_id, lat, lon, vx, vy, city, tile_id, updated_at)| UserLocationDto {
                user_id,
                lat,
                lon,
                vx,
                vy,
                city,
                tile_id,
                updated_at: updated_at.to_rfc3339(),
            })
            .collect(),
    ))
}

/// Small helper used by tests and the prediction job.
pub fn encode_tile(lat: f64, lon: f64) -> String {
    encode(lat, lon, GEOHASH_PRECISION)
}
