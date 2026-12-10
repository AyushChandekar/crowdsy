//! Congestion/bottleneck prediction over a tile's density history.
//!
//! The legacy system *declared* an LSTM+ARIMA ensemble in its Python schemas
//! but never exposed the endpoint (the Java API always received a 404 and
//! returned `model_used="unavailable"`). This module implements a real,
//! dependency-free **Holt linear-trend** forecaster over the stored density
//! history — the documented, drop-in replacement for that missing piece.
//! Swap the implementation here to plug in a different model later.

/// Holt's linear (double exponential smoothing) one-step forecast.
///
/// Returns `(current, predicted)`:
/// * `current` — the last observed density,
/// * `predicted` — the forecast for the next point.
///
/// Parameters α = 0.5 (level) and β = 0.3 (trend) are fixed and documented.
pub fn holt_forecast(history: &[f64]) -> (f64, f64) {
    if history.is_empty() {
        return (0.0, 0.0);
    }
    if history.len() == 1 {
        return (history[0], history[0]);
    }

    const ALPHA: f64 = 0.5;
    const BETA: f64 = 0.3;

    let mut level = history[0];
    let mut trend = history[1] - history[0];

    for &obs in &history[1..] {
        let prev_level = level;
        level = ALPHA * obs + (1.0 - ALPHA) * (level + trend);
        trend = BETA * (level - prev_level) + (1.0 - BETA) * trend;
    }

    let current = *history.last().unwrap();
    (current, level + trend)
}

/// Round to 4 decimals — keeps API payloads tidy (matches the old Python
/// `round(x, 4)`).
pub fn round4(v: f64) -> f64 {
    (v * 10_000.0).round() / 10_000.0
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn empty_history() {
        assert_eq!(holt_forecast(&[]), (0.0, 0.0));
    }

    #[test]
    fn single_point_is_persistence() {
        assert_eq!(holt_forecast(&[0.42]), (0.42, 0.42));
    }

    #[test]
    fn constant_series_stays_constant() {
        let (cur, pred) = holt_forecast(&[0.5, 0.5, 0.5, 0.5, 0.5]);
        assert_eq!(cur, 0.5);
        assert!((pred - 0.5).abs() < 1e-9, "pred was {pred}");
    }

    #[test]
    fn rising_series_forecasts_upwards() {
        let (cur, pred) = holt_forecast(&[0.1, 0.2, 0.3, 0.4, 0.5]);
        assert_eq!(cur, 0.5);
        assert!(pred > 0.5, "expected an upward forecast, got {pred}");
    }

    #[test]
    fn falling_series_forecasts_downwards() {
        let (cur, pred) = holt_forecast(&[0.9, 0.7, 0.5, 0.3]);
        assert_eq!(cur, 0.3);
        assert!(pred < 0.3, "expected a downward forecast, got {pred}");
    }

    #[test]
    fn round4_works() {
        assert_eq!(round4(0.123456), 0.1235);
        assert_eq!(round4(1.0), 1.0);
    }
}
