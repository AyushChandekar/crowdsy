//! Shared request/response DTOs. Field names are camelCase — identical to
//! the JSON the Flutter models (`CrowdTile.fromJson`, `SOSRequest.fromJson`,
//! `LostPersonReport.fromJson`, `AlertBroadcast.fromJson`) already parse.

use serde::{Deserialize, Serialize};

// ---------------------------------------------------------------------------
// Responses
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CrowdTileDto {
    pub tile_id: String,
    pub lat: f64,
    pub lon: f64,
    pub user_count: i64,
    pub opencv_count: i64,
    pub density_level: String,
    pub density_value: f64,
    pub updated_at: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct UserLocationDto {
    pub user_id: String,
    pub lat: f64,
    pub lon: f64,
    pub vx: f64,
    pub vy: f64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub city: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub tile_id: Option<String>,
    pub updated_at: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct UserAlertDto {
    pub id: String,
    pub user_id: String,
    pub message: String,
    pub intensity: f64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub suggested_direction: Option<String>,
    pub timestamp: String,
    pub read: bool,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SosDto {
    pub sos_id: String,
    pub user_id: String,
    pub emergency_type: String,
    pub lat: f64,
    pub lon: f64,
    pub city: String,
    pub status: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub sms_status: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub whatsapp_status: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub responder_id: Option<String>,
    pub created_at: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub updated_at: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LostPersonDto {
    pub report_id: String,
    pub reporter_user_id: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub reporter_name: Option<String>,
    pub name: String,
    pub description: String,
    pub image_url: String,
    pub lat: f64,
    pub lon: f64,
    pub city: String,
    pub status: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub approved_at: Option<String>,
    pub created_at: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct AlertDto {
    pub alert_id: String,
    pub title: String,
    pub message: String,
    pub target_city: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub target_zone: Option<String>,
    pub lat: Option<f64>,
    pub lon: Option<f64>,
    pub created_by: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub created_by_name: Option<String>,
    pub created_at: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PredictionDto {
    pub tile_id: String,
    pub current_density: f64,
    pub predicted_density: f64,
    pub prediction_time: String,
    pub model_used: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct WeatherDto {
    pub aqi: f64,
    pub temperature: f64,
    pub humidity: f64,
    pub rainfall: f64,
    pub uv_index: f64,
    pub city: String,
    pub timestamp: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct EnvironmentStatusDto {
    pub weather: WeatherDto,
    pub risk_score: f64,
    pub risk_level: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RoutePointDto {
    pub lat: f64,
    pub lon: f64,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RouteResponseDto {
    pub route: Vec<RoutePointDto>,
    pub total_distance: f64,
    pub total_cost: f64,
    pub preference: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EstimateResponseDto {
    pub person_count: usize,
    pub density_value: f64,
    pub density_level: String,
    pub points: Vec<[f64; 2]>,
}

// ---------------------------------------------------------------------------
// Requests
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LocationUpdateDto {
    pub lat: f64,
    pub lon: f64,
    pub user_id: String,
    #[serde(default)]
    pub city: String,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SosCreateDto {
    pub emergency_type: String,
    pub lat: f64,
    pub lon: f64,
    #[serde(default)]
    pub user_id: Option<String>,
    #[serde(default)]
    pub city: String,
    #[serde(default)]
    pub status: Option<String>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SosStatusUpdateDto {
    pub status: String,
    #[serde(default)]
    pub responder_id: Option<String>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AlertCreateDto {
    pub title: String,
    pub message: String,
    #[serde(default)]
    pub target_city: String,
    #[serde(default)]
    pub target_zone: Option<String>,
    #[serde(default)]
    pub lat: Option<f64>,
    #[serde(default)]
    pub lon: Option<f64>,
    #[serde(default)]
    pub created_by_name: Option<String>,
}

#[derive(Debug, Clone, Default, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AlertUpdateDto {
    #[serde(default)]
    pub title: Option<String>,
    #[serde(default)]
    pub message: Option<String>,
    #[serde(default)]
    pub target_city: Option<String>,
    #[serde(default)]
    pub target_zone: Option<String>,
    #[serde(default)]
    pub lat: Option<f64>,
    #[serde(default)]
    pub lon: Option<f64>,
}

/// Query filters for tile lookups; all optional — with no bbox the endpoint
/// returns every tile (matching what the crowd monitor screen consumes).
#[derive(Debug, Clone, Default, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TileBoundsQuery {
    #[serde(alias = "min_lat")]
    pub min_lat: Option<f64>,
    #[serde(alias = "min_lon")]
    pub min_lon: Option<f64>,
    #[serde(alias = "max_lat")]
    pub max_lat: Option<f64>,
    #[serde(alias = "max_lon")]
    pub max_lon: Option<f64>,
}

#[derive(Debug, Clone, Default, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SosListQuery {
    #[serde(default)]
    pub city: Option<String>,
    #[serde(default)]
    pub status: Option<String>,
}

#[derive(Debug, Clone, Default, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LostPersonListQuery {
    #[serde(default)]
    pub status: Option<String>,
    #[serde(default)]
    pub city: Option<String>,
}

#[derive(Debug, Clone, Default, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AlertListQuery {
    #[serde(default)]
    pub city: Option<String>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ReportIdQuery {
    pub report_id: String,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LatLngQuery {
    pub lat: f64,
    pub lon: f64,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SafeRouteQuery {
    pub origin_lat: f64,
    pub origin_lon: f64,
    pub dest_lat: f64,
    pub dest_lon: f64,
    #[serde(default = "default_preference")]
    pub preference: String,
}

fn default_preference() -> String {
    "safest".to_string()
}
