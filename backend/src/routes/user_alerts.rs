//! Per-user crowd-surge alerts (raised by `/api/location/update`).

use axum::extract::{Extension, Path, State};
use axum::Json;
use chrono::{DateTime, Utc};

use crate::auth::AuthUser;
use crate::error::{AppError, AppResult};
use crate::models::UserAlertDto;
use crate::routes::sos::parse_uuid;
use crate::state::AppState;

type AlertRow = (uuid::Uuid, String, String, f64, Option<String>, DateTime<Utc>, bool);

fn row_to_dto(row: AlertRow) -> UserAlertDto {
    UserAlertDto {
        id: row.0.to_string(),
        user_id: row.1,
        message: row.2,
        intensity: row.3,
        suggested_direction: row.4,
        timestamp: row.5.to_rfc3339(),
        read: row.6,
    }
}

/// GET /api/user-alerts — the caller's *unread* surge alerts, newest first.
pub async fn list_user_alerts(
    State(state): State<AppState>,
    Extension(user): Extension<AuthUser>,
) -> AppResult<Json<Vec<UserAlertDto>>> {
    let db = state.require_db()?;
    let rows: Vec<AlertRow> = sqlx::query_as(
        "SELECT id, user_id, message, intensity, suggested_direction, created_at, is_read \
         FROM user_alerts WHERE user_id = $1 AND is_read = false \
         ORDER BY created_at DESC LIMIT 20",
    )
    .bind(&user.uid)
    .fetch_all(db)
    .await?;
    Ok(Json(rows.into_iter().map(row_to_dto).collect()))
}

/// PUT /api/user-alerts/{id}/dismiss — mark one of the caller's alerts read.
pub async fn dismiss_user_alert(
    State(state): State<AppState>,
    Extension(user): Extension<AuthUser>,
    Path(alert_id): Path<String>,
) -> AppResult<Json<serde_json::Value>> {
    let db = state.require_db()?;
    let id = parse_uuid(&alert_id)?;

    let result = sqlx::query(
        "UPDATE user_alerts SET is_read = true WHERE id = $1 AND user_id = $2",
    )
    .bind(id)
    .bind(&user.uid)
    .execute(db)
    .await?;

    if result.rows_affected() == 0 {
        return Err(AppError::NotFound("Alert not found".into()));
    }
    Ok(Json(serde_json::json!({ "dismissed": true })))
}
