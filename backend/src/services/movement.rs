//! Crowd-surge movement analysis — a faithful port of the Python
//! `POST /ml/analyze-movement` handler (dot product between each nearby
//! user's velocity and the direction towards the target user).

#[derive(Debug, Clone)]
pub struct UserVector {
    pub user_id: String,
    pub lat: f64,
    pub lon: f64,
    /// Velocity in X (longitude) direction, degrees/second.
    pub vx: f64,
    /// Velocity in Y (latitude) direction, degrees/second.
    pub vy: f64,
}

#[derive(Debug, Clone, PartialEq)]
pub struct MovementAnalysis {
    pub is_alert: bool,
    pub surge_intensity: f64,
    pub suggested_direction: Option<String>,
    pub message: Option<String>,
}

/// Detect whether the target user is in the path of a crowd surge.
///
/// * `threshold` — number of nearby users heading towards the target that
///   triggers an alert (default 5, from `CROWD_ALERT_THRESHOLD`).
pub fn analyze_movement(
    target_lat: f64,
    target_lon: f64,
    nearby_users: &[UserVector],
    threshold: i64,
) -> MovementAnalysis {
    if nearby_users.is_empty() {
        return MovementAnalysis {
            is_alert: false,
            surge_intensity: 0.0,
            suggested_direction: None,
            message: None,
        };
    }

    let mut heading_towards_count: i64 = 0;
    let mut avg_surge_vx = 0.0f64;
    let mut avg_surge_vy = 0.0f64;

    for user in nearby_users {
        // Vector from nearby user to target user.
        let dx = target_lon - user.lon;
        let dy = target_lat - user.lat;
        let mag = (dx * dx + dy * dy).sqrt();
        if mag < 1e-9 {
            continue;
        }
        let (ux, uy) = (dx / mag, dy / mag);

        // Positive dot product ⇒ moving towards the target.
        let dot = user.vx * ux + user.vy * uy;
        if dot > 1e-7 {
            heading_towards_count += 1;
            avg_surge_vx += user.vx;
            avg_surge_vy += user.vy;
        }
    }

    let is_alert = heading_towards_count >= threshold;
    let intensity = if threshold > 0 {
        (heading_towards_count as f64 / (threshold as f64 * 2.0)).min(1.0)
    } else {
        0.0
    };

    let mut suggested_direction = None;
    if is_alert {
        // Suggest moving opposite to the dominant surge direction.
        if avg_surge_vx.abs() > avg_surge_vy.abs() {
            suggested_direction = Some(if avg_surge_vx > 0.0 { "West" } else { "East" }.to_string());
        } else {
            suggested_direction =
                Some(if avg_surge_vy > 0.0 { "South" } else { "North" }.to_string());
        }
    }

    let message = if is_alert {
        Some(format!(
            "Potential crowd surge! {} people heading your way. Suggested direction: {}.",
            heading_towards_count,
            suggested_direction.as_deref().unwrap_or("unknown")
        ))
    } else {
        None
    };

    MovementAnalysis {
        is_alert,
        surge_intensity: (intensity * 100.0).round() / 100.0,
        suggested_direction,
        message,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn user(id: &str, lat: f64, lon: f64, vx: f64, vy: f64) -> UserVector {
        UserVector {
            user_id: id.to_string(),
            lat,
            lon,
            vx,
            vy,
        }
    }

    #[test]
    fn no_nearby_users_no_alert() {
        let res = analyze_movement(18.5, 73.8, &[], 5);
        assert!(!res.is_alert);
        assert_eq!(res.surge_intensity, 0.0);
        assert!(res.suggested_direction.is_none());
        assert!(res.message.is_none());
    }

    #[test]
    fn users_heading_towards_target_trigger_alert() {
        // Target at (18.50, 73.80). Users south-west of it moving north-east
        // (positive vx/vy) are heading towards the target.
        let mut nearby = Vec::new();
        for i in 0..5 {
            nearby.push(user(
                &format!("u{i}"),
                18.50 - 0.01 - i as f64 * 0.001,
                73.80 - 0.01,
                0.0001,
                0.0001,
            ));
        }
        let res = analyze_movement(18.50, 73.80, &nearby, 5);
        assert!(res.is_alert);
        // 5 heading towards a threshold of 5 → intensity = 5/10 = 0.5
        assert!((res.surge_intensity - 0.5).abs() < 1e-9);
        // Dominant motion is vx == vy → |vx| not > |vy| → South/North branch.
        assert!(res.suggested_direction.is_some());
        assert!(res.message.unwrap().contains("5 people heading your way"));
    }

    #[test]
    fn users_moving_away_do_not_trigger() {
        // Same positions but velocities pointing away from the target.
        let mut nearby = Vec::new();
        for i in 0..8 {
            nearby.push(user(
                &format!("u{i}"),
                18.50 - 0.01,
                73.80 - 0.01 - i as f64 * 0.001,
                -0.0001,
                -0.0001,
            ));
        }
        let res = analyze_movement(18.50, 73.80, &nearby, 5);
        assert!(!res.is_alert);
        assert!(res.message.is_none());
    }

    #[test]
    fn intensity_capped_at_one() {
        let mut nearby = Vec::new();
        for i in 0..30 {
            nearby.push(user(
                &format!("u{i}"),
                18.49,
                73.79 + i as f64 * 0.0001,
                0.0002,
                0.0002,
            ));
        }
        let res = analyze_movement(18.50, 73.80, &nearby, 5);
        assert!(res.is_alert);
        assert_eq!(res.surge_intensity, 1.0);
    }

    #[test]
    fn coincident_points_are_skipped() {
        let nearby = vec![user("u0", 18.5, 73.8, 0.001, 0.001)];
        let res = analyze_movement(18.5, 73.8, &nearby, 1);
        // mag == 0 → skipped → count 0 < threshold
        assert!(!res.is_alert);
    }
}
