//! Environmental monitoring — weather + AQI + risk score, with every reading
//! persisted to Supabase (`environmental_observations`).

use axum::extract::{Query, State};
use axum::Json;

use crate::error::AppResult;
use crate::models::{EnvironmentStatusDto, LatLngQuery, WeatherDto};
use crate::services::weather::{risk_level, weather_risk_score, WeatherReading, WeatherService};
use crate::state::AppState;

/// GET /api/environment/status?lat=&lon=
pub async fn get_environment_status(
    State(state): State<AppState>,
    Query(query): Query<LatLngQuery>,
) -> AppResult<Json<EnvironmentStatusDto>> {
    if !(-90.0..=90.0).contains(&query.lat) || !(-180.0..=180.0).contains(&query.lon) {
        return Err(crate::error::AppError::BadRequest(
            "latitude/longitude out of range".into(),
        ));
    }

    let service = WeatherService::new(state.http.clone(), &state.cfg);
    // Degrade to an all-zero reading when every source fails — the old Java
    // service returned the same defaults instead of erroring out.
    let reading: WeatherReading = match service.fetch(query.lat, query.lon).await {
        Ok(r) => r,
        Err(e) => {
            tracing::warn!("weather fetch failed for ({}, {}): {e}", query.lat, query.lon);
            WeatherReading::default()
        }
    };

    let score = weather_risk_score(&reading);
    let level = risk_level(score);
    let now = chrono::Utc::now();

    // Persist the observation (best-effort — never fails the request).
    if let Some(db) = &state.db {
        let insert = sqlx::query(
            "INSERT INTO environmental_observations (lat, lon, temperature, humidity, rainfall, \
             aqi, uv_index, city, risk_score, observed_at) \
             VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)",
        )
        .bind(query.lat)
        .bind(query.lon)
        .bind(reading.temperature)
        .bind(reading.humidity)
        .bind(reading.rainfall)
        .bind(reading.aqi)
        .bind(reading.uv_index)
        .bind(&reading.city)
        .bind(score)
        .bind(now)
        .execute(db)
        .await;
        if let Err(e) = insert {
            tracing::warn!("could not persist environmental observation: {e}");
        }
    }

    Ok(Json(EnvironmentStatusDto {
        weather: WeatherDto {
            aqi: reading.aqi,
            temperature: reading.temperature,
            humidity: reading.humidity,
            rainfall: reading.rainfall,
            uv_index: reading.uv_index,
            city: reading.city,
            timestamp: now.to_rfc3339(),
        },
        risk_score: (score * 10_000.0).round() / 10_000.0,
        risk_level: level.to_string(),
    }))
}
