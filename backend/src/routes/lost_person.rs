//! Lost-person reports — creation with image upload (Supabase Storage),
//! listing, admin verification/approval with city-wide FCM broadcast, and
//! deletion with ownership checks. Port of the Java `LostPersonService` +
//! the operations the Flutter screen performed directly in Firestore.

use axum::extract::{Extension, Multipart, Path, Query, State};
use axum::Json;
use chrono::{DateTime, Utc};
use serde_json::json;

use crate::auth::AuthUser;
use crate::error::{AppError, AppResult};
use crate::firebase::city_topic;
use crate::models::{
    LostPersonDto, LostPersonListQuery, ReportIdQuery,
};
use crate::services::storage;
use crate::state::AppState;
use crate::routes::sos::parse_uuid;

const LOST_COLUMNS: &str = "report_id, reporter_user_id, reporter_name, name, description, \
                            image_url, lat, lon, city, status, approved_at, created_at";

type LostRow = (
    uuid::Uuid,
    String,
    String,
    String,
    String,
    String,
    f64,
    f64,
    String,
    String,
    Option<DateTime<Utc>>,
    DateTime<Utc>,
);

fn row_to_dto(row: LostRow) -> LostPersonDto {
    LostPersonDto {
        report_id: row.0.to_string(),
        reporter_user_id: row.1,
        reporter_name: Some(row.2),
        name: row.3,
        description: row.4,
        image_url: row.5,
        lat: row.6,
        lon: row.7,
        city: row.8,
        status: row.9,
        approved_at: row.10.map(|t| t.to_rfc3339()),
        created_at: row.11.to_rfc3339(),
    }
}

/// POST /api/lost-person/create — multipart: text fields + optional `image`.
pub async fn create_report(
    State(state): State<AppState>,
    Extension(user): Extension<AuthUser>,
    mut multipart: Multipart,
) -> AppResult<Json<LostPersonDto>> {
    let mut name = String::new();
    let mut description = String::new();
    let mut city = String::new();
    let mut lat: Option<f64> = None;
    let mut lon: Option<f64> = None;
    let mut reporter_name = String::new();
    let mut image_bytes: Option<Vec<u8>> = None;

    while let Some(field) = multipart.next_field().await? {
        let field_name = field.name().map(str::to_string).unwrap_or_default();
        match field_name.as_str() {
            "name" => name = field_text(field).await?,
            "description" => description = field_text(field).await?,
            "city" => city = field_text(field).await?,
            "lat" => {
                let t = field_text(field).await?;
                lat = t.parse().ok();
            }
            "lon" => {
                let t = field_text(field).await?;
                lon = t.parse().ok();
            }
            "reporterName" => reporter_name = field_text(field).await?,
            "image" => {
                let bytes = field.bytes().await?;
                if !bytes.is_empty() {
                    image_bytes = Some(bytes.to_vec());
                }
            }
            _ => {
                // Drain unknown fields so the stream keeps moving.
                let _ = field.bytes().await;
            }
        }
    }

    if name.trim().is_empty() {
        return Err(AppError::BadRequest("Lost person name is required".into()));
    }
    if description.trim().is_empty() {
        return Err(AppError::BadRequest("Description is required".into()));
    }
    if city.trim().is_empty() {
        return Err(AppError::BadRequest("City is required".into()));
    }
    let lat = lat.ok_or_else(|| AppError::BadRequest("Latitude is required".into()))?;
    let lon = lon.ok_or_else(|| AppError::BadRequest("Longitude is required".into()))?;
    if !(-90.0..=90.0).contains(&lat) || !(-180.0..=180.0).contains(&lon) {
        return Err(AppError::BadRequest("latitude/longitude out of range".into()));
    }

    // Image → Supabase Storage (public URL), with a base64 fallback that
    // reproduces the legacy embedding when Storage is not configured.
    let mut image_url = String::new();
    if let Some(bytes) = image_bytes {
        let content_type = storage::sniff_image_type(&bytes).ok_or_else(|| {
            AppError::BadRequest("Only JPEG and PNG images are accepted.".into())
        })?;
        let report_id = uuid::Uuid::new_v4();
        if storage::storage_configured(&state.cfg) {
            image_url = storage::upload_image(
                &state.http,
                &state.cfg,
                &report_id.to_string(),
                &bytes,
                content_type,
            )
            .await?;
        } else {
            tracing::warn!("Supabase Storage not configured — embedding report image as base64");
            image_url = storage::to_data_uri(&bytes, content_type);
        }
        // Recreate the id used for the row so it matches the storage path
        // when Storage was used; otherwise generate a fresh one below.
        // (We keep this id for the row either way.)
        return insert_report(
            state,
            user,
            report_id,
            name,
            description,
            reporter_name,
            image_url,
            lat,
            lon,
            city,
        )
        .await;
    }

    let report_id = uuid::Uuid::new_v4();
    insert_report(
        state,
        user,
        report_id,
        name,
        description,
        reporter_name,
        image_url,
        lat,
        lon,
        city,
    )
    .await
}

async fn insert_report(
    state: AppState,
    user: AuthUser,
    report_id: uuid::Uuid,
    name: String,
    description: String,
    reporter_name: String,
    image_url: String,
    lat: f64,
    lon: f64,
    city: String,
) -> AppResult<Json<LostPersonDto>> {
    let db = state.require_db()?;
    let now = Utc::now();
    sqlx::query(
        "INSERT INTO lost_person_reports (report_id, reporter_user_id, reporter_name, name, \
         description, image_url, lat, lon, city, status, created_at) \
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, 'PENDING', $10)",
    )
    .bind(report_id)
    .bind(&user.uid)
    .bind(&reporter_name)
    .bind(&name)
    .bind(&description)
    .bind(&image_url)
    .bind(lat)
    .bind(lon)
    .bind(&city)
    .bind(now)
    .execute(db)
    .await?;

    tracing::info!("lost person report created: id={report_id}, name={name}, city={city}");

    Ok(Json(LostPersonDto {
        report_id: report_id.to_string(),
        reporter_user_id: user.uid,
        reporter_name: Some(reporter_name),
        name,
        description,
        image_url,
        lat,
        lon,
        city,
        status: "PENDING".to_string(),
        approved_at: None,
        created_at: now.to_rfc3339(),
    }))
}

/// Drain a text field's bytes into a UTF-8 string.
async fn field_text(field: axum::extract::multipart::Field<'_>) -> AppResult<String> {
    let bytes = field.bytes().await?;
    Ok(String::from_utf8_lossy(&bytes).to_string())
}

/// GET /api/lost-persons?status=&city= — all reports (the "All" tab).
pub async fn list_reports(
    State(state): State<AppState>,
    Query(query): Query<LostPersonListQuery>,
) -> AppResult<Json<Vec<LostPersonDto>>> {
    let db = state.require_db()?;
    let rows: Vec<LostRow> = sqlx::query_as(&format!(
        "SELECT {LOST_COLUMNS} FROM lost_person_reports \
         WHERE ($1::text IS NULL OR status = $1) \
           AND ($2::text IS NULL OR city = $2) \
         ORDER BY created_at DESC LIMIT 2000"
    ))
    .bind(query.status)
    .bind(query.city)
    .fetch_all(db)
    .await?;
    Ok(Json(rows.into_iter().map(row_to_dto).collect()))
}

/// GET /api/lost-person/list?city= — approved reports only (legacy contract).
pub async fn list_approved(
    State(state): State<AppState>,
    Query(query): Query<LostPersonListQuery>,
) -> AppResult<Json<Vec<LostPersonDto>>> {
    let db = state.require_db()?;
    let rows: Vec<LostRow> = sqlx::query_as(&format!(
        "SELECT {LOST_COLUMNS} FROM lost_person_reports \
         WHERE status = 'APPROVED' AND ($1::text IS NULL OR city = $1) \
         ORDER BY created_at DESC LIMIT 2000"
    ))
    .bind(query.city)
    .fetch_all(db)
    .await?;
    Ok(Json(rows.into_iter().map(row_to_dto).collect()))
}

/// GET /api/lost-person/{id}.
pub async fn get_report(
    State(state): State<AppState>,
    Path(report_id): Path<String>,
) -> AppResult<Json<LostPersonDto>> {
    let db = state.require_db()?;
    let id = parse_uuid(&report_id)?;
    let row: Option<LostRow> =
        sqlx::query_as(&format!("SELECT {LOST_COLUMNS} FROM lost_person_reports WHERE report_id = $1"))
            .bind(id)
            .fetch_optional(db)
            .await?;
    row.map(row_to_dto)
        .map(Json)
        .ok_or_else(|| AppError::NotFound("Report not found".into()))
}

/// GET /api/lost-persons/pending (+ legacy /api/admin/lost-person/pending).
pub async fn list_pending(
    State(state): State<AppState>,
    Extension(user): Extension<AuthUser>,
) -> AppResult<Json<Vec<LostPersonDto>>> {
    state.require_admin(&user).await?;
    let db = state.require_db()?;
    let rows: Vec<LostRow> = sqlx::query_as(&format!(
        "SELECT {LOST_COLUMNS} FROM lost_person_reports \
         WHERE status = 'PENDING' ORDER BY created_at DESC LIMIT 2000"
    ))
    .fetch_all(db)
    .await?;
    Ok(Json(rows.into_iter().map(row_to_dto).collect()))
}

/// PUT /api/lost-persons/{id}/approve — admin only; broadcasts the alert to
/// the reporter's city (FCM) and notifies the reporter directly.
pub async fn approve_report(
    State(state): State<AppState>,
    Extension(user): Extension<AuthUser>,
    Path(report_id): Path<String>,
) -> AppResult<Json<LostPersonDto>> {
    approve_inner(state, user, &report_id).await
}

/// Legacy alias: POST /api/admin/lost-person/approve?reportId=…
pub async fn approve_report_by_query(
    State(state): State<AppState>,
    Extension(user): Extension<AuthUser>,
    Query(query): Query<ReportIdQuery>,
) -> AppResult<Json<LostPersonDto>> {
    approve_inner(state, user, &query.report_id).await
}

async fn approve_inner(
    state: AppState,
    user: AuthUser,
    report_id: &str,
) -> AppResult<Json<LostPersonDto>> {
    state.require_admin(&user).await?;
    let db = state.require_db()?;
    let id = parse_uuid(report_id)?;

    let row: Option<LostRow> =
        sqlx::query_as(&format!("SELECT {LOST_COLUMNS} FROM lost_person_reports WHERE report_id = $1"))
            .bind(id)
            .fetch_optional(db)
            .await?;
    let row = row.ok_or_else(|| AppError::NotFound("Report not found".into()))?;

    let now = Utc::now();
    sqlx::query(
        "UPDATE lost_person_reports SET status = 'APPROVED', approved_at = $1 \
         WHERE report_id = $2",
    )
    .bind(now)
    .bind(id)
    .execute(db)
    .await?;

    // City-wide broadcast (same wording as the Java NotificationService).
    let city = row.8.clone();
    let name = row.3.clone();
    let description = row.4.clone();
    state
        .firebase
        .send_to_topic(
            &city_topic(&city),
            "Lost Person Alert",
            &format!(
                "Missing: {name} - {description}. If found, please report via the app."
            ),
            &[],
        )
        .await;
    // Notify the reporter on their device.
    let reporter = row.1.clone();
    state
        .firebase
        .send_to_user(
            &reporter,
            "Report Approved",
            &format!("Your lost person report for {name} has been approved and broadcast."),
        )
        .await;

    tracing::info!("lost person report approved: id={id}, name={name}");

    let updated: LostRow =
        sqlx::query_as(&format!("SELECT {LOST_COLUMNS} FROM lost_person_reports WHERE report_id = $1"))
            .bind(id)
            .fetch_one(db)
            .await?;
    Ok(Json(row_to_dto(updated)))
}

/// PUT /api/lost-persons/{id}/reject — admin only; notifies the reporter.
pub async fn reject_report(
    State(state): State<AppState>,
    Extension(user): Extension<AuthUser>,
    Path(report_id): Path<String>,
) -> AppResult<Json<LostPersonDto>> {
    reject_inner(state, user, &report_id).await
}

/// Legacy alias: POST /api/admin/lost-person/reject?reportId=…
pub async fn reject_report_by_query(
    State(state): State<AppState>,
    Extension(user): Extension<AuthUser>,
    Query(query): Query<ReportIdQuery>,
) -> AppResult<Json<LostPersonDto>> {
    reject_inner(state, user, &query.report_id).await
}

async fn reject_inner(
    state: AppState,
    user: AuthUser,
    report_id: &str,
) -> AppResult<Json<LostPersonDto>> {
    state.require_admin(&user).await?;
    let db = state.require_db()?;
    let id = parse_uuid(report_id)?;

    let row: Option<LostRow> =
        sqlx::query_as(&format!("SELECT {LOST_COLUMNS} FROM lost_person_reports WHERE report_id = $1"))
            .bind(id)
            .fetch_optional(db)
            .await?;
    let row = row.ok_or_else(|| AppError::NotFound("Report not found".into()))?;

    sqlx::query("UPDATE lost_person_reports SET status = 'REJECTED' WHERE report_id = $1")
        .bind(id)
        .execute(db)
        .await?;

    let reporter = row.1.clone();
    let name = row.3.clone();
    state
        .firebase
        .send_to_user(
            &reporter,
            "Report Rejected",
            &format!(
                "Your lost person report for {name} was not approved. Please contact support for details."
            ),
        )
        .await;

    tracing::info!("lost person report rejected: id={id}");

    let updated: LostRow =
        sqlx::query_as(&format!("SELECT {LOST_COLUMNS} FROM lost_person_reports WHERE report_id = $1"))
            .bind(id)
            .fetch_one(db)
            .await?;
    Ok(Json(row_to_dto(updated)))
}

/// DELETE /api/lost-persons/{id} — admin or the original reporter
/// (ownership enforced server-side; the UI offers both roles this action).
pub async fn delete_report(
    State(state): State<AppState>,
    Extension(user): Extension<AuthUser>,
    Path(report_id): Path<String>,
) -> AppResult<Json<serde_json::Value>> {
    let db = state.require_db()?;
    let id = parse_uuid(&report_id)?;

    let reporter: Option<String> =
        sqlx::query_scalar("SELECT reporter_user_id FROM lost_person_reports WHERE report_id = $1")
            .bind(id)
            .fetch_optional(db)
            .await?
            .flatten();

    let reporter = reporter.ok_or_else(|| AppError::NotFound("Report not found".into()))?;
    let profile_role = state.firebase.user_role(&user.uid).await?.unwrap_or_default();
    if profile_role != "admin" && reporter != user.uid {
        return Err(AppError::Forbidden("Not allowed to delete this report".into()));
    }

    sqlx::query("DELETE FROM lost_person_reports WHERE report_id = $1")
        .bind(id)
        .execute(db)
        .await?;

    tracing::info!("lost person report deleted: id={id} by {}", user.uid);
    Ok(Json(json!({ "deleted": true })))
}
