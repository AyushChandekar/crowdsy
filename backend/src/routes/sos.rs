//! SOS emergency requests — creation (Twilio + FCM), listing, status
//! updates with server-side role/ownership checks (port of the Java
//! `SOSService` + the Firestore rules that guarded writes).

use axum::extract::{Extension, Path, Query, State};
use axum::Json;
use chrono::{DateTime, Utc};
use serde_json::{json, Value};

use crate::auth::AuthUser;
use crate::error::{AppError, AppResult};
use crate::firebase::role_topic;
use crate::models::{SosCreateDto, SosDto, SosListQuery, SosStatusUpdateDto};
use crate::services::twilio::TwilioService;
use crate::state::AppState;

const SOS_COLUMNS: &str = "sos_id, user_id, emergency_type, lat, lon, city, status, \
                           sms_status, whatsapp_status, responder_id, created_at, updated_at";

type SosRow = (
    uuid::Uuid,
    String,
    String,
    f64,
    f64,
    String,
    String,
    Option<String>,
    Option<String>,
    Option<String>,
    DateTime<Utc>,
    Option<DateTime<Utc>>,
);

const ALLOWED_CREATE_STATUSES: [&str; 6] = [
    "NEW",
    "ACTIVE",
    "ACKNOWLEDGED",
    "RESPONDING",
    "RESOLVED",
    "CANCELLED",
];

fn row_to_dto(row: SosRow) -> SosDto {
    SosDto {
        sos_id: row.0.to_string(),
        user_id: row.1,
        emergency_type: row.2,
        lat: row.3,
        lon: row.4,
        city: row.5,
        status: row.6,
        sms_status: row.7,
        whatsapp_status: row.8,
        responder_id: row.9,
        created_at: row.10.to_rfc3339(),
        updated_at: row.11.map(|t| t.to_rfc3339()),
    }
}

/// POST /api/sos/create — create an SOS, alert emergency contacts over
/// Twilio (when configured) and notify public-service responders via FCM.
pub async fn create_sos(
    State(state): State<AppState>,
    Extension(user): Extension<AuthUser>,
    Json(dto): Json<SosCreateDto>,
) -> AppResult<Json<SosDto>> {
    // Ownership: the SOS must belong to the authenticated caller.
    if let Some(ref given) = dto.user_id {
        if given != &user.uid {
            return Err(AppError::Forbidden(
                "userId does not match the authenticated user".into(),
            ));
        }
    }
    if !(-90.0..=90.0).contains(&dto.lat) || !(-180.0..=180.0).contains(&dto.lon) {
        return Err(AppError::BadRequest("latitude/longitude out of range".into()));
    }
    let status = dto.status.clone().unwrap_or_else(|| "ACTIVE".to_string());
    if !ALLOWED_CREATE_STATUSES.contains(&status.as_str()) {
        return Err(AppError::BadRequest(format!("invalid status '{status}'")));
    }

    let db = state.require_db()?;

    // Profile (name + emergency contacts) — Firestore may be unconfigured
    // during local bring-up, in which case we degrade like the old Java code.
    let profile = state.caller_profile(&user).await.unwrap_or_default();
    let user_name = profile
        .name
        .clone()
        .unwrap_or_else(|| "Unknown User".to_string());
    let contacts = profile.emergency_contacts.clone();

    let (sms_status, whatsapp_status) = if contacts.is_empty() {
        ("NO_CONTACTS".to_string(), "NO_CONTACTS".to_string())
    } else {
        let twilio = TwilioService::new(state.http.clone(), &state.cfg);
        twilio
            .send_sos_alerts(&dto.emergency_type, dto.lat, dto.lon, &user_name, &contacts)
            .await;
        ("SENT".to_string(), "SENT".to_string())
    };

    let sos_id = uuid::Uuid::new_v4();
    let now = Utc::now();
    sqlx::query(
        "INSERT INTO sos_requests (sos_id, user_id, emergency_type, lat, lon, city, status, \
         sms_status, whatsapp_status, created_at) \
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)",
    )
    .bind(sos_id)
    .bind(&user.uid)
    .bind(&dto.emergency_type)
    .bind(dto.lat)
    .bind(dto.lon)
    .bind(&dto.city)
    .bind(&status)
    .bind(&sms_status)
    .bind(&whatsapp_status)
    .bind(now)
    .execute(db)
    .await?;

    // Notify public-service responders (role_publicService is the topic the
    // Flutter client subscribes to — the old psu_<city> topic reached nobody).
    state
        .firebase
        .send_to_topic(
            &role_topic("publicService"),
            &format!("SOS Alert: {}", dto.emergency_type),
            &format!(
                "Emergency {} reported at ({:.6}, {:.6}) in {}. Immediate response required.",
                dto.emergency_type, dto.lat, dto.lon, dto.city
            ),
            &[
                ("type", "SOS".to_string()),
                ("emergencyType", dto.emergency_type.clone()),
                ("lat", dto.lat.to_string()),
                ("lon", dto.lon.to_string()),
                ("city", dto.city.clone()),
            ],
        )
        .await;

    tracing::info!(
        "SOS created: id={sos_id}, type={}, city={}, by={}",
        dto.emergency_type,
        dto.city,
        user.uid
    );

    Ok(Json(SosDto {
        sos_id: sos_id.to_string(),
        user_id: user.uid.clone(),
        emergency_type: dto.emergency_type,
        lat: dto.lat,
        lon: dto.lon,
        city: dto.city,
        status,
        sms_status: Some(sms_status),
        whatsapp_status: Some(whatsapp_status),
        responder_id: None,
        created_at: now.to_rfc3339(),
        updated_at: None,
    }))
}

/// GET /api/sos?city=&status= — list SOS requests (all authenticated users
/// may read, matching the old Firestore rules).
pub async fn list_sos(
    State(state): State<AppState>,
    Query(query): Query<SosListQuery>,
) -> AppResult<Json<Vec<SosDto>>> {
    let db = state.require_db()?;
    let rows: Vec<SosRow> = sqlx::query_as(&format!(
        "SELECT {SOS_COLUMNS} FROM sos_requests \
         WHERE ($1::text IS NULL OR city = $1) \
           AND ($2::text IS NULL OR status = $2) \
         ORDER BY created_at DESC LIMIT 1000"
    ))
    .bind(query.city)
    .bind(query.status)
    .fetch_all(db)
    .await?;

    Ok(Json(rows.into_iter().map(row_to_dto).collect()))
}

/// GET /api/sos/stats (+ legacy /api/admin/sos/stats).
pub async fn get_stats(
    State(state): State<AppState>,
    Extension(user): Extension<AuthUser>,
    Query(query): Query<SosListQuery>,
) -> AppResult<Json<Value>> {
    // Same gate the Java controller intended (admin or verified PSU).
    state.require_admin_or_psu(&user).await?;
    let db = state.require_db()?;
    let city = query.city.clone();

    let rows: Vec<SosRow> = sqlx::query_as(&format!(
        "SELECT {SOS_COLUMNS} FROM sos_requests \
         WHERE ($1::text IS NULL OR city = $1) ORDER BY created_at DESC LIMIT 10000"
    ))
    .bind(city.clone())
    .fetch_all(db)
    .await?;

    let total = rows.len() as i64;
    // The app creates records with status NEW; the old Java code only
    // counted ACTIVE — both are treated as active here.
    let active = rows
        .iter()
        .filter(|r| r.6 == "ACTIVE" || r.6 == "NEW")
        .count() as i64;
    let resolved = rows.iter().filter(|r| r.6 == "RESOLVED").count() as i64;
    let cancelled = rows.iter().filter(|r| r.6 == "CANCELLED").count() as i64;

    let mut by_type: serde_json::Map<String, Value> = serde_json::Map::new();
    for row in &rows {
        let entry = by_type
            .entry(row.2.clone())
            .or_insert(Value::from(0));
        if let Some(n) = entry.as_i64() {
            *entry = Value::from(n + 1);
        }
    }

    Ok(Json(json!({
        "total": total,
        "active": active,
        "resolved": resolved,
        "cancelled": cancelled,
        "byType": Value::Object(by_type),
        "city": city,
    })))
}

/// PUT /api/sos/{id}/status — admin: any SOS; verified PSU: only SOS of the
/// matching service type (Fire↔FIRE, Police↔POLICE, Ambulance↔AMBULANCE),
/// mirroring the old Firestore rules.
pub async fn update_status(
    State(state): State<AppState>,
    Extension(user): Extension<AuthUser>,
    Path(sos_id): Path<String>,
    Json(dto): Json<SosStatusUpdateDto>,
) -> AppResult<Json<SosDto>> {
    let db = state.require_db()?;
    let sos_uuid = parse_uuid(&sos_id)?;

    let current: Option<SosRow> =
        sqlx::query_as(&format!("SELECT {SOS_COLUMNS} FROM sos_requests WHERE sos_id = $1"))
            .bind(sos_uuid)
            .fetch_optional(db)
            .await?;
    let current = current.ok_or_else(|| AppError::NotFound("SOS request not found".into()))?;

    let status_trimmed = dto.status.trim();
    if status_trimmed.is_empty() {
        return Err(AppError::BadRequest("status is required".into()));
    }

    let profile = state.caller_profile(&user).await.unwrap_or_default();
    let is_admin = profile.role == "admin";
    let is_verified_psu = profile.role == "publicService"
        && profile.verification_status.as_deref() == Some("APPROVED");
    let service_matches = psu_service_matches(profile.service_type.as_deref(), &current.2);

    if !(is_admin || (is_verified_psu && service_matches)) {
        return Err(AppError::Forbidden(
            "Admin or matching public-service access required".into(),
        ));
    }

    sqlx::query(
        "UPDATE sos_requests SET status = $1, responder_id = $2, updated_at = now() \
         WHERE sos_id = $3",
    )
    .bind(status_trimmed)
    .bind(&user.uid)
    .bind(sos_uuid)
    .execute(db)
    .await?;

    let updated: SosRow =
        sqlx::query_as(&format!("SELECT {SOS_COLUMNS} FROM sos_requests WHERE sos_id = $1"))
            .bind(sos_uuid)
            .fetch_one(db)
            .await?;
    tracing::info!("SOS {sos_id} status updated to {status_trimmed} by {}", user.uid);
    Ok(Json(row_to_dto(updated)))
}

/// Map a profile `serviceType` (Fire/Police/Ambulance) to the SOS emergency
/// type it may act on (FIRE/POLICE/AMBULANCE).
fn psu_service_matches(service_type: Option<&str>, emergency_type: &str) -> bool {
    match service_type {
        Some("Fire") => emergency_type == "FIRE",
        Some("Police") => emergency_type == "POLICE",
        Some("Ambulance") => emergency_type == "AMBULANCE",
        _ => false,
    }
}

pub(crate) fn parse_uuid(id: &str) -> AppResult<uuid::Uuid> {
    uuid::Uuid::parse_str(id)
        .map_err(|_| AppError::BadRequest(format!("invalid id '{id}'")))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn service_type_mapping() {
        assert!(psu_service_matches(Some("Fire"), "FIRE"));
        assert!(psu_service_matches(Some("Police"), "POLICE"));
        assert!(psu_service_matches(Some("Ambulance"), "AMBULANCE"));
        assert!(!psu_service_matches(Some("Fire"), "POLICE"));
        assert!(!psu_service_matches(None, "FIRE"));
        assert!(!psu_service_matches(Some("fire"), "FIRE"));
    }
}
