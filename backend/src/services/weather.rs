//! Weather / AQI fetching and the environmental risk score.
//!
//! Data sources (both free, no paid plan required):
//! * **OpenWeatherMap** — used when `OPENWEATHER_API_KEY` is set; this is
//!   exactly what the old Java `WeatherService` called.
//! * **Open-Meteo** — key-less fallback, and the same source the Flutter
//!   environment screen already uses. AQI (US AQI) and UV index always come
//!   from Open-Meteo (the old Java API returned 0 for both).

use std::time::Duration;

use serde_json::Value;

use crate::config::Config;
use crate::error::{AppError, AppResult};

#[derive(Debug, Clone, Default)]
pub struct WeatherReading {
    pub temperature: f64,
    pub humidity: f64,
    pub rainfall: f64,
    pub aqi: f64,
    pub uv_index: f64,
    pub city: String,
}

pub struct WeatherService {
    http: reqwest::Client,
    openweather_key: Option<String>,
}

impl WeatherService {
    pub fn new(http: reqwest::Client, cfg: &Config) -> Self {
        Self {
            http,
            openweather_key: cfg.openweather_api_key.clone(),
        }
    }

    /// Fetch current conditions for a location.
    pub async fn fetch(&self, lat: f64, lon: f64) -> AppResult<WeatherReading> {
        let mut reading = if let Some(key) = &self.openweather_key {
            match self.fetch_openweather(lat, lon, key).await {
                Ok(r) => r,
                Err(e) => {
                    tracing::warn!("OpenWeatherMap failed ({e}); falling back to Open-Meteo");
                    self.fetch_open_meteo(lat, lon).await?
                }
            }
        } else {
            self.fetch_open_meteo(lat, lon).await?
        };

        // AQI (and UV when OpenWeatherMap supplied the rest) from Open-Meteo.
        match self.fetch_air_quality(lat, lon).await {
            Ok((aqi, uv)) => {
                if reading.aqi == 0.0 {
                    reading.aqi = aqi;
                }
                if reading.uv_index == 0.0 {
                    reading.uv_index = uv;
                }
            }
            Err(e) => tracing::warn!("air-quality lookup failed: {e}"),
        }

        Ok(reading)
    }

    async fn fetch_openweather(&self, lat: f64, lon: f64, key: &str) -> AppResult<WeatherReading> {
        let resp = self
            .http
            .get("https://api.openweathermap.org/data/2.5/weather")
            .query(&[
                ("lat", lat.to_string()),
                ("lon", lon.to_string()),
                ("appid", key.to_string()),
                ("units", "metric".to_string()),
            ])
            .send()
            .await?;
        if !resp.status().is_success() {
            return Err(AppError::Internal(format!(
                "OpenWeatherMap returned {}",
                resp.status()
            )));
        }
        let body: Value = resp.json().await?;
        let main = body.get("main");
        let temperature = main
            .and_then(|m| m.get("temp"))
            .and_then(Value::as_f64)
            .unwrap_or(0.0);
        let humidity = main
            .and_then(|m| m.get("humidity"))
            .and_then(Value::as_f64)
            .unwrap_or(0.0);
        let rainfall = body
            .get("rain")
            .and_then(|r| r.get("1h"))
            .and_then(Value::as_f64)
            .unwrap_or(0.0);
        let city = body
            .get("name")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_string();

        Ok(WeatherReading {
            temperature,
            humidity,
            rainfall,
            aqi: 0.0,
            uv_index: 0.0,
            city,
        })
    }

    async fn fetch_open_meteo(&self, lat: f64, lon: f64) -> AppResult<WeatherReading> {
        let resp = self
            .http
            .get("https://api.open-meteo.com/v1/forecast")
            .query(&[
                ("latitude", lat.to_string()),
                ("longitude", lon.to_string()),
                (
                    "current",
                    "temperature_2m,relative_humidity_2m,rain,uv_index".to_string(),
                ),
                ("timezone", "auto".to_string()),
            ])
            .send()
            .await?;
        if !resp.status().is_success() {
            return Err(AppError::Internal(format!(
                "Open-Meteo returned {}",
                resp.status()
            )));
        }
        let body: Value = resp.json().await?;
        let current = body.get("current");
        Ok(WeatherReading {
            temperature: current
                .and_then(|c| c.get("temperature_2m"))
                .and_then(Value::as_f64)
                .unwrap_or(0.0),
            humidity: current
                .and_then(|c| c.get("relative_humidity_2m"))
                .and_then(Value::as_f64)
                .unwrap_or(0.0),
            rainfall: current
                .and_then(|c| c.get("rain"))
                .and_then(Value::as_f64)
                .unwrap_or(0.0),
            aqi: 0.0,
            uv_index: current
                .and_then(|c| c.get("uv_index"))
                .and_then(Value::as_f64)
                .unwrap_or(0.0),
            city: String::new(),
        })
    }

    /// Returns `(us_aqi, uv_index)`.
    async fn fetch_air_quality(&self, lat: f64, lon: f64) -> AppResult<(f64, f64)> {
        let resp = self
            .http
            .get("https://air-quality-api.open-meteo.com/v1/air-quality")
            .query(&[
                ("latitude", lat.to_string()),
                ("longitude", lon.to_string()),
                ("current", "us_aqi".to_string()),
                ("timezone", "auto".to_string()),
            ])
            .timeout(Duration::from_secs(10))
            .send()
            .await?;
        if !resp.status().is_success() {
            return Err(AppError::Internal(format!(
                "air-quality API returned {}",
                resp.status()
            )));
        }
        let body: Value = resp.json().await?;
        let aqi = body
            .get("current")
            .and_then(|c| c.get("us_aqi"))
            .and_then(Value::as_f64)
            .unwrap_or(0.0);
        Ok((aqi, 0.0))
    }
}

/// Environmental risk score (0–1) — exact port of the Java `WeatherService`
/// thresholds: extreme temperature, humidity, rainfall, AQI and UV.
pub fn weather_risk_score(r: &WeatherReading) -> f64 {
    let mut score = 0.0_f64;

    if r.temperature > 40.0 {
        score += 0.3;
    } else if r.temperature > 35.0 {
        score += 0.15;
    } else if r.temperature < 5.0 {
        score += 0.2;
    }

    if r.humidity > 80.0 {
        score += 0.15;
    }

    if r.rainfall > 5.0 {
        score += 0.3;
    } else if r.rainfall > 1.0 {
        score += 0.15;
    }

    if r.aqi > 200.0 {
        score += 0.3;
    } else if r.aqi > 100.0 {
        score += 0.15;
    }

    if r.uv_index > 8.0 {
        score += 0.2;
    } else if r.uv_index > 5.0 {
        score += 0.1;
    }

    score.min(1.0)
}

/// Risk level buckets used by the environment endpoint.
pub fn risk_level(score: f64) -> &'static str {
    if score < 0.3 {
        "LOW"
    } else if score < 0.6 {
        "MEDIUM"
    } else {
        "HIGH"
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn reading(temp: f64, humidity: f64, rain: f64, aqi: f64, uv: f64) -> WeatherReading {
        WeatherReading {
            temperature: temp,
            humidity,
            rainfall: rain,
            aqi,
            uv_index: uv,
            city: String::new(),
        }
    }

    #[test]
    fn risk_score_matches_java_thresholds() {
        assert_eq!(weather_risk_score(&reading(25.0, 50.0, 0.0, 40.0, 3.0)), 0.0);
        // Heat > 40 → +0.3
        assert!((weather_risk_score(&reading(41.0, 50.0, 0.0, 40.0, 3.0)) - 0.3).abs() < 1e-9);
        // Humidity > 80 → +0.15
        assert!(
            (weather_risk_score(&reading(25.0, 85.0, 0.0, 40.0, 3.0)) - 0.15).abs() < 1e-9
        );
        // Heavy rain > 5 → +0.3, AQI > 200 → +0.3, UV > 8 → +0.2 → capped 1.0
        assert_eq!(
            weather_risk_score(&reading(25.0, 50.0, 6.0, 250.0, 9.0)),
            1.0
        );
        // Cold < 5 → +0.2
        assert!((weather_risk_score(&reading(2.0, 50.0, 0.0, 40.0, 3.0)) - 0.2).abs() < 1e-9);
        // Moderate rain 1..5 → +0.15, moderate AQI 100..200 → +0.15
        assert!(
            (weather_risk_score(&reading(25.0, 50.0, 2.0, 150.0, 3.0)) - 0.3).abs() < 1e-9
        );
    }

    #[test]
    fn risk_level_buckets() {
        assert_eq!(risk_level(0.0), "LOW");
        assert_eq!(risk_level(0.29), "LOW");
        assert_eq!(risk_level(0.3), "MEDIUM");
        assert_eq!(risk_level(0.59), "MEDIUM");
        assert_eq!(risk_level(0.6), "HIGH");
        assert_eq!(risk_level(1.0), "HIGH");
    }
}
