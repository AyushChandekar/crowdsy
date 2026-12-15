//! Environment-driven configuration. `.env` is loaded from the working
//! directory (`backend/.env` when started from the repo root) — see
//! `.env.example` for the full list of variables.

use std::path::PathBuf;

/// Which half of the system this process runs.
///
/// The same image serves both roles; `CROWDNAVIA_ROLE` selects the behaviour so a
/// memory-hungry PET replica can run without also paying for a database pool,
/// a Firebase client and the background jobs.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ServiceRole {
    /// The public API. Uses a local PET engine when one is compiled in and
    /// loaded, otherwise forwards crowd estimation to `PET_SERVICE_URLS`.
    Api,
    /// A dedicated PET inference replica: no database, no Firebase, no jobs.
    Pet,
}

#[derive(Debug, Clone)]
pub struct Config {
    pub role: ServiceRole,
    pub bind_addr: String,

    // Firebase / Supabase
    pub firebase_project_id: String,
    pub firebase_service_account_path: Option<PathBuf>,
    pub supabase_db_url: Option<String>,
    pub supabase_url: Option<String>,
    pub supabase_service_role_key: Option<String>,
    pub supabase_storage_bucket: String,

    // Integrations
    pub openweather_api_key: Option<String>,

    // PET model
    pub pet_model_path: PathBuf,
    pub pet_threshold: f32,
    pub pet_canvas_width: u32,
    pub pet_canvas_height: u32,
    /// Remote PET replicas to forward to when no local engine is available.
    pub pet_service_urls: Vec<String>,
    /// Optional shared secret; when set, PET replicas require `X-Pet-Token`.
    pub pet_shared_secret: Option<String>,

    // Crowd density
    pub tile_area: f64,
    pub density_count_low: i64,
    pub density_count_medium: i64,
    pub crowd_alert_threshold: i64,

    // Prediction job
    pub prediction_interval_minutes: u64,
    pub prediction_max_tiles: i64,
}

fn env_str(key: &str, default: &str) -> String {
    std::env::var(key).ok().filter(|v| !v.trim().is_empty()).unwrap_or_else(|| default.to_string())
}

fn env_opt(key: &str) -> Option<String> {
    std::env::var(key).ok().map(|v| v.trim().to_string()).filter(|v| !v.is_empty())
}

fn env_f64(key: &str, default: f64) -> f64 {
    env_opt(key).and_then(|v| v.parse().ok()).unwrap_or(default)
}

fn env_i64(key: &str, default: i64) -> i64 {
    env_opt(key).and_then(|v| v.parse().ok()).unwrap_or(default)
}

fn env_u64(key: &str, default: u64) -> u64 {
    env_opt(key).and_then(|v| v.parse().ok()).unwrap_or(default)
}

fn env_u32(key: &str, default: u32) -> u32 {
    env_opt(key).and_then(|v| v.parse().ok()).unwrap_or(default)
}

/// Comma-separated list, trimmed, with trailing slashes removed and empties
/// dropped (`a, b/ ,` -> `["a", "b"]`).
fn env_list(key: &str) -> Vec<String> {
    env_opt(key)
        .map(|raw| {
            raw.split(',')
                .map(|item| item.trim().trim_end_matches('/').to_string())
                .filter(|item| !item.is_empty())
                .collect()
        })
        .unwrap_or_default()
}

impl Config {
    /// Load configuration from the process environment (after attempting to
    /// read a `.env` file from the current directory, then `backend/.env`).
    /// Safe to call multiple times.
    pub fn from_env() -> Self {
        // dotenvy is best-effort: running without a .env file is fine.
        if dotenvy::from_filename(".env").is_err() {
            let _ = dotenvy::from_filename("backend/.env");
        }

        let service_account_path = env_opt("FIREBASE_SERVICE_ACCOUNT_KEY")
            .map(PathBuf::from)
            .or_else(|| {
                // Fall back to the historical default if the file exists.
                let default = PathBuf::from("serviceAccountKey.json");
                default.exists().then_some(default)
            })
            .filter(|p| p.exists());

        Self {
            role: match env_str("CROWDNAVIA_ROLE", "api").to_ascii_lowercase().as_str() {
                "pet" | "pet-only" | "pet_only" => ServiceRole::Pet,
                _ => ServiceRole::Api,
            },
            bind_addr: env_str("BIND_ADDR", "0.0.0.0:8080"),
            firebase_project_id: env_str("FIREBASE_PROJECT_ID", "crowdsy-ee77b"),
            firebase_service_account_path: service_account_path,
            supabase_db_url: env_opt("SUPABASE_DB_URL"),
            supabase_url: env_opt("SUPABASE_URL"),
            supabase_service_role_key: env_opt("SUPABASE_SERVICE_ROLE_KEY"),
            supabase_storage_bucket: env_str("SUPABASE_STORAGE_BUCKET", "lost-person-images"),
            openweather_api_key: env_opt("OPENWEATHER_API_KEY"),
            pet_model_path: PathBuf::from(env_str(
                "PET_MODEL_PATH",
                "countModel/PET_Finetuned.safetensors",
            )),
            pet_threshold: env_opt("PET_THRESHOLD")
                .and_then(|v| v.parse().ok())
                .unwrap_or(0.25),
            pet_canvas_width: env_u32("PET_CANVAS_WIDTH", 1024),
            pet_canvas_height: env_u32("PET_CANVAS_HEIGHT", 768),
            pet_service_urls: env_list("PET_SERVICE_URLS"),
            pet_shared_secret: env_opt("PET_SHARED_SECRET"),
            tile_area: env_f64("TILE_AREA", 10_000.0),
            density_count_low: env_i64("DENSITY_COUNT_LOW", 30),
            density_count_medium: env_i64("DENSITY_COUNT_MEDIUM", 70),
            crowd_alert_threshold: env_i64("CROWD_ALERT_THRESHOLD", 5),
            prediction_interval_minutes: env_u64("PREDICTION_INTERVAL_MINUTES", 5),
            prediction_max_tiles: env_i64("PREDICTION_MAX_TILES", 200),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn defaults_are_sane() {
        // Ensure the fallback values match the documented behaviour even when
        // no environment variables are set for this test process.
        let low = env_i64("DEFINITELY_NOT_SET_XYZ", 30);
        assert_eq!(low, 30);
        let area = env_f64("DEFINITELY_NOT_SET_XYZ", 10_000.0);
        assert_eq!(area, 10_000.0);
    }

    #[test]
    fn config_builds_from_env() {
        // Invariants only — concrete values may be overridden by backend/.env.
        let cfg = Config::from_env();
        assert!(cfg.density_count_low > 0);
        assert!(cfg.density_count_medium >= cfg.density_count_low);
        assert!(cfg.crowd_alert_threshold > 0);
        assert!(cfg.tile_area > 0.0);
        assert!(cfg.prediction_interval_minutes >= 1);
    }
}
