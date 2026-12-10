//! Background jobs — congestion prediction on the app's 5-minute cadence.

use std::time::Duration;

use crate::error::AppResult;
use crate::services::prediction::holt_forecast;
use crate::state::AppState;

/// Runs `prediction_cycle` every `PREDICTION_INTERVAL_MINUTES`.
pub async fn prediction_loop(state: AppState) {
    let minutes = state.cfg.prediction_interval_minutes.max(1) as u64;
    tracing::info!("prediction job scheduled every {minutes} minute(s)");
    let mut ticker = tokio::time::interval(Duration::from_secs(minutes * 60));
    loop {
        ticker.tick().await;
        if let Err(e) = prediction_cycle(&state).await {
            tracing::warn!("prediction cycle failed: {e}");
        }
    }
}

/// One prediction pass over recently active tiles. Public so integration
/// tests can invoke it directly against a real database.
pub async fn prediction_cycle(state: &AppState) -> AppResult<()> {
    let db = match &state.db {
        Some(db) => db,
        None => return Ok(()),
    };

    let tiles: Vec<String> = sqlx::query_scalar(
        "SELECT tile_id FROM crowd_tiles \
         WHERE updated_at > now() - interval '24 hours' \
         ORDER BY updated_at DESC LIMIT $1",
    )
    .bind(state.cfg.prediction_max_tiles)
    .fetch_all(db)
    .await?;

    if tiles.is_empty() {
        return Ok(());
    }

    let tiles_scanned = tiles.len();
    let mut written = 0usize;
    for tile_id in &tiles {
        let mut history: Vec<f64> = sqlx::query_scalar(
            "SELECT density_value FROM crowd_density_history WHERE tile_id = $1 \
             ORDER BY created_at DESC LIMIT 24",
        )
        .bind(tile_id.as_str())
        .fetch_all(db)
        .await?;
        history.reverse();
        if history.is_empty() {
            continue;
        }

        let (current, predicted) = holt_forecast(&history);
        sqlx::query(
            "INSERT INTO crowd_predictions (tile_id, current_density, predicted_density, \
             model_used, prediction_time) VALUES ($1, $2, $3, $4, now())",
        )
        .bind(tile_id.as_str())
        .bind(current)
        .bind(predicted)
        .bind("holt-linear")
        .execute(db)
        .await?;
        written += 1;
    }

    tracing::info!(
        "prediction cycle wrote {written} prediction(s) ({} tiles scanned)",
        tiles_scanned
    );
    Ok(())
}
