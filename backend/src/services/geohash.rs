//! Geohash-based spatial tiling — a faithful port of the Java
//! `GeohashService` (encode/decode/neighbours) plus the density helpers.
//!
//! Tiles are geohash strings (precision 6 by default ≈ 1.2 km × 0.6 km cells,
//! exactly as the previous backend computed them), and density is
//! `D = (N_gps + C_image) / A` persons per m² over a 100 m × 100 m tile area
//! (configurable). Classification uses the crowd-count thresholds:
//! 0–30 → LOW, 31–70 → MEDIUM, >70 → HIGH.

pub const BASE32: &str = "0123456789bcdefghjkmnpqrstuvwxyz";

/// Encode latitude/longitude into a geohash of `precision` characters.
/// Direct port of the previous Java implementation (bit order: lon, lat, …).
pub fn encode(lat: f64, lon: f64, precision: usize) -> String {
    let mut min_lat = -90.0f64;
    let mut max_lat = 90.0f64;
    let mut min_lon = -180.0f64;
    let mut max_lon = 180.0f64;
    let mut is_lon = true;
    let mut bit = 0usize;
    let mut hash_value = 0u8;
    let mut out = String::with_capacity(precision);

    while out.len() < precision {
        if is_lon {
            let mid = (min_lon + max_lon) / 2.0;
            if lon >= mid {
                hash_value |= 1 << (4 - bit);
                min_lon = mid;
            } else {
                max_lon = mid;
            }
        } else {
            let mid = (min_lat + max_lat) / 2.0;
            if lat >= mid {
                hash_value |= 1 << (4 - bit);
                min_lat = mid;
            } else {
                max_lat = mid;
            }
        }
        is_lon = !is_lon;
        bit += 1;
        if bit == 5 {
            let idx = hash_value as usize;
            out.push(BASE32.chars().nth(idx).unwrap_or('0'));
            bit = 0;
            hash_value = 0;
        }
    }
    out
}

/// Decode a geohash to the centre of its cell → `(lat, lon)`.
pub fn decode(geohash: &str) -> (f64, f64) {
    let mut min_lat = -90.0f64;
    let mut max_lat = 90.0f64;
    let mut min_lon = -180.0f64;
    let mut max_lon = 180.0f64;
    let mut is_lon = true;

    for c in geohash.chars() {
        let char_index = BASE32.find(c).unwrap_or(0) as u8;
        for bit in (0..5).rev() {
            if is_lon {
                let mid = (min_lon + max_lon) / 2.0;
                if (char_index >> bit) & 1 == 1 {
                    min_lon = mid;
                } else {
                    max_lon = mid;
                }
            } else {
                let mid = (min_lat + max_lat) / 2.0;
                if (char_index >> bit) & 1 == 1 {
                    min_lat = mid;
                } else {
                    max_lat = mid;
                }
            }
            is_lon = !is_lon;
        }
    }
    ((min_lat + max_lat) / 2.0, (min_lon + max_lon) / 2.0)
}

/// The 8 surrounding tiles, using the same ±0.01° offset approximation the
/// previous Java service used (order: NW, N, NE, W, E, SW, S, SE).
pub fn neighbors(geohash: &str) -> Vec<String> {
    let (lat, lon) = decode(geohash);
    let precision = geohash.chars().count();
    let lat_offset = 0.01;
    let lon_offset = 0.01;
    let offsets: [(f64, f64); 8] = [
        (-lat_offset, -lon_offset),
        (-lat_offset, 0.0),
        (-lat_offset, lon_offset),
        (0.0, -lon_offset),
        (0.0, lon_offset),
        (lat_offset, -lon_offset),
        (lat_offset, 0.0),
        (lat_offset, lon_offset),
    ];
    offsets
        .iter()
        .map(|(dlat, dlon)| encode(lat + dlat, lon + dlon, precision))
        .collect()
}

/// `D = (N + C) / A` — persons per square metre.
pub fn calculate_density(user_count: i64, opencv_count: i64, area: f64) -> f64 {
    let area = if area > 0.0 { area } else { 10_000.0 };
    (user_count + opencv_count) as f64 / area
}

/// Classify by counted crowd: 0..=low → LOW, ..=medium → MEDIUM, else HIGH.
pub fn classify_density_count(total: i64, low: i64, medium: i64) -> &'static str {
    if total <= low {
        "LOW"
    } else if total <= medium {
        "MEDIUM"
    } else {
        "HIGH"
    }
}

/// Haversine distance in metres.
pub fn haversine_m(lat1: f64, lon1: f64, lat2: f64, lon2: f64) -> f64 {
    const R: f64 = 6_371_000.0;
    let to_rad = std::f64::consts::PI / 180.0;
    let dlat = (lat2 - lat1) * to_rad;
    let dlon = (lon2 - lon1) * to_rad;
    let a = (dlat / 2.0).sin().powi(2)
        + lat1.to_radians().cos() * lat2.to_radians().cos() * (dlon / 2.0).sin().powi(2);
    2.0 * R * a.sqrt().asin()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn encode_known_locations() {
        // Vectors computed from the reference implementation.
        assert_eq!(encode(18.5204, 73.8567, 6), "tek92e");
        assert_eq!(encode(18.5204, 73.8567, 7), "tek92es");
        assert_eq!(encode(28.6139, 77.2090, 6), "ttnfuc");
        assert_eq!(encode(51.5074, -0.1278, 6), "gcpvj0");
        assert_eq!(encode(40.7128, -74.0060, 6), "dr5reg");
    }

    #[test]
    fn decode_returns_cell_centre() {
        let (lat, lon) = decode("tek92e");
        assert!((lat - 18.52020263671875).abs() < 1e-9);
        assert!((lon - 73.8555908203125).abs() < 1e-9);
    }

    #[test]
    fn neighbors_match_reference() {
        let n = neighbors("tek92e");
        assert_eq!(
            n,
            vec![
                "tek923", "tek929", "tek92c", "tek927", "tek92g", "tek92m", "tek92t", "tek92v"
            ]
        );
        // The centre tile itself is not in the neighbour list.
        assert!(!n.iter().any(|t| t == "tek92e"));
    }

    #[test]
    fn density_classification_thresholds() {
        assert_eq!(classify_density_count(0, 30, 70), "LOW");
        assert_eq!(classify_density_count(30, 30, 70), "LOW");
        assert_eq!(classify_density_count(31, 30, 70), "MEDIUM");
        assert_eq!(classify_density_count(70, 30, 70), "MEDIUM");
        assert_eq!(classify_density_count(71, 30, 70), "HIGH");
        assert_eq!(classify_density_count(150, 30, 70), "HIGH");
    }

    #[test]
    fn density_formula() {
        // 45 users + 0 image detections over a 10 000 m² tile.
        assert!((calculate_density(45, 0, 10_000.0) - 0.0045).abs() < 1e-12);
        // Image counts contribute too.
        assert!((calculate_density(10, 10, 10_000.0) - 0.002).abs() < 1e-12);
        // Non-positive area falls back to the default tile area.
        assert!((calculate_density(10, 0, 0.0) - 0.001).abs() < 1e-12);
    }

    #[test]
    fn haversine_sanity() {
        // ~1 112 m per 0.01° of latitude.
        let d = haversine_m(18.52, 73.85, 18.53, 73.85);
        assert!((d - 1111.9).abs() < 5.0, "distance was {d}");
        assert_eq!(haversine_m(1.0, 2.0, 1.0, 2.0), 0.0);
    }
}
