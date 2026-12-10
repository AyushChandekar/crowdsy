//! Admin alert broadcasts — create/edit/delete with role + ownership checks,
//! city-wide FCM delivery, and listing for the map/history views.

use axum::extract::{Extension, Path, Query, State};
use axum::Json;
use chrono::{DateTime, Utc};
use serde_json::json;

use crate::auth::AuthUser;
use crate::error::{AppError, AppResult};
use crate::firebase::city_topic;
use crate::models::{AlertCreateDto, AlertDto, AlertListQuery, AlertUpdateDto};
use crate::routes::sos::parse_uuid;
use crate::state::AppState;

const ALERT_COLUMNS: &str = "alert_id, title, message, target_city, target_zone, lat, lon, \
                             created_by, created_by_name, created_at";

type AlertRow = (
    uuid::Uuid,
    String,
    String,
    String,
    Option<String>,
    Option<f64>,
    Option<f64>,
    String,
    String,
    DateTime<Utc>,
);

fn row_to_dto(row: AlertRow) -> AlertDto {
    AlertDto {
        alert_id: row.0.to_string(),
        title: row.1,
        message: row.2,
        target_city: row.3,
        target_zone: row.4,
        lat: row.5,
        lon: row.6,
        created_by: row.7,
        created_by_name: Some(row.8),
        created_at: row.9.to_rfc3339(),
    }
}

/// GET /api/alerts?city= — broadcast history + map markers.
pub async fn list_alerts(
    State(state): State<AppState>,
    Query(query): Query<AlertListQuery>,
) -> AppResult<Json<Vec<AlertDto>>> {
    let db = state.require_db()?;
    let rows: Vec<AlertRow> = sqlx::query_as(&format!(
        "SELECT {ALERT_COLUMNS} FROM alerts \
         WHERE ($1::text IS NULL OR target_city = $1) \
         ORDER BY created_at DESC LIMIT 500"
    ))
    .bind(query.city)
    .fetch_all(db)
    .await?;
    Ok(Json(rows.into_iter().map(row_to_dto).collect()))
}

/// POST /api/alerts (+ legacy POST /api/admin/alerts/broadcast) — admin only,
/// then FCM push to the `city_<City>` topic.
pub async fn create_alert(
    State(state): State<AppState>,
    Extension(user): Extension<AuthUser>,
    Json(dto): Json<AlertCreateDto>,
) -> AppResult<Json<AlertDto>> {
    state.require_admin(&user).await?;
    let db = state.require_db()?;

    if dto.title.trim().is_empty() {
        return Err(AppError::BadRequest("Title is required".into()));
    }
    if dto.message.trim().is_empty() {
        return Err(AppError::BadRequest("Message is required".into()));
    }
    if dto.target_city.trim().is_empty() {
        return Err(AppError::BadRequest("Target city is required".into()));
    }

    let created_by_name = match dto.created_by_name.clone().filter(|s| !s.is_empty()) {
        Some(name) => name,
        None => state
            .caller_profile(&user)
            .await
            .ok()
            .and_then(|p| p.name)
            .unwrap_or_default(),
    };

    let alert_id = uuid::Uuid::new_v4();
    let now = Utc::now();
    sqlx::query(
        "INSERT INTO alerts (alert_id, title, message, target_city, target_zone, lat, lon, \
         created_by, created_by_name, created_at) \
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)",
    )
    .bind(alert_id)
    .bind(&dto.title)
    .bind(&dto.message)
    .bind(&dto.target_city)
    .bind(&dto.target_zone)
    .bind(dto.lat)
    .bind(dto.lon)
    .bind(&user.uid)
    .bind(&created_by_name)
    .bind(now)
    .execute(db)
    .await?;

    // Push to everyone subscribed to the city topic.
    state
        .firebase
        .send_to_topic(
            &city_topic(&dto.target_city),
            &dto.title,
            &dto.message,
            &[],
        )
        .await;

    tracing::info!(
        "alert broadcast: id={alert_id}, city={}, by={}",
        dto.target_city,
        user.uid
    );

    Ok(Json(AlertDto {
        alert_id: alert_id.to_string(),
        title: dto.title,
        message: dto.message,
        target_city: dto.target_city,
        target_zone: dto.target_zone,
        lat: dto.lat,
        lon: dto.lon,
        created_by: user.uid,
        created_by_name: Some(created_by_name),
        created_at: now.to_rfc3339(),
    }))
}

/// PUT /api/alerts/{id} — admin or the original creator.
pub async fn update_alert(
    State(state): State<AppState>,
    Extension(user): Extension<AuthUser>,
    Path(alert_id): Path<String>,
    Json(dto): Json<AlertUpdateDto>,
) -> AppResult<Json<AlertDto>> {
    let db = state.require_db()?;
    let id = parse_uuid(&alert_id)?;

    let current: Option<AlertRow> =
        sqlx::query_as(&format!("SELECT {ALERT_COLUMNS} FROM alerts WHERE alert_id = $1"))
            .bind(id)
            .fetch_optional(db)
            .await?;
    let current = current.ok_or_else(|| AppError::NotFound("Alert not found".into()))?;

    ensure_admin_or_owner(&state, &user, &current.7).await?;

    let title = dto.title.clone().unwrap_or_else(|| current.1.clone());
    let message = dto.message.clone().unwrap_or_else(|| current.2.clone());
    let target_city = dto
        .target_city
        .clone()
        .unwrap_or_else(|| current.3.clone());
    let target_zone = dto.target_zone.clone().or_else(|| current.4.clone());
    let lat = dto.lat.or(current.5);
    let lon = dto.lon.or(current.6);

    sqlx::query(
        "UPDATE alerts SET title = $1, message = $2, target_city = $3, target_zone = $4, \
         lat = $5, lon = $6 WHERE alert_id = $7",
    )
    .bind(&title)
    .bind(&message)
    .bind(&target_city)
    .bind(&target_zone)
    .bind(lat)
    .bind(lon)
    .bind(id)
    .execute(db)
    .await?;

    let updated: AlertRow =
        sqlx::query_as(&format!("SELECT {ALERT_COLUMNS} FROM alerts WHERE alert_id = $1"))
            .bind(id)
            .fetch_one(db)
            .await?;
    Ok(Json(row_to_dto(updated)))
}

/// DELETE /api/alerts/{id} — admin or the original creator.
pub async fn delete_alert(
    State(state): State<AppState>,
    Extension(user): Extension<AuthUser>,
    Path(alert_id): Path<String>,
) -> AppResult<Json<serde_json::Value>> {
    let db = state.require_db()?;
    let id = parse_uuid(&alert_id)?;

    let current: Option<AlertRow> =
        sqlx::query_as(&format!("SELECT {ALERT_COLUMNS} FROM alerts WHERE alert_id = $1"))
            .bind(id)
            .fetch_optional(db)
            .await?;
    let current = current.ok_or_else(|| AppError::NotFound("Alert not found".into()))?;

    ensure_admin_or_owner(&state, &user, &current.7).await?;

    sqlx::query("DELETE FROM alerts WHERE alert_id = $1")
        .bind(id)
        .execute(db)
        .await?;
    tracing::info!("alert deleted: id={id} by {}", user.uid);
    Ok(Json(json!({ "deleted": true })))
}

/// Admin *or* the user who created the record (ownership check).
async fn ensure_admin_or_owner(
    state: &AppState,
    user: &AuthUser,
    owner: &str,
) -> AppResult<()> {
    if owner == user.uid {
        return Ok(());
    }
    state.require_admin(user).await
}
