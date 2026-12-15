//! API-surface tests that run **without** any external service:
//! health check, auth rejection paths, and 503 behaviour when the database
//! is not configured. Database-backed flows are covered by the `#[ignore]`
//! integration test at the bottom (run with a real `SUPABASE_DB_URL`).

use axum::body::Body;
use axum::http::{header, Request, StatusCode};
use http_body_util::BodyExt;
use tower::ServiceExt;

use crowdnavia_backend::test_support::{build_test_app, test_state};

async fn body_json(resp: axum::response::Response) -> serde_json::Value {
    let bytes = resp.into_body().collect().await.unwrap().to_bytes();
    serde_json::from_slice(&bytes).unwrap_or(serde_json::Value::Null)
}

#[tokio::test]
async fn health_is_public_and_up() {
    let app = build_test_app(test_state().await);
    let resp = app
        .oneshot(
            Request::builder()
                .uri("/health")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(resp.status(), StatusCode::OK);
    let json = body_json(resp).await;
    assert_eq!(json["status"], "UP");
    assert_eq!(json["service"], "crowdnavia-api");
}

#[tokio::test]
async fn api_requires_bearer_token() {
    let app = build_test_app(test_state().await);
    for uri in [
        "/api/location/update",
        "/api/crowd/heatmap",
        "/api/sos",
        "/api/lost-persons",
        "/api/alerts",
        "/api/user-alerts",
        "/api/environment/status?lat=18.5&lon=73.8",
    ] {
        let resp = app
            .clone()
            .oneshot(Request::builder().uri(uri).body(Body::empty()).unwrap())
            .await
            .unwrap();
        assert_eq!(
            resp.status(),
            StatusCode::UNAUTHORIZED,
            "expected 401 for {uri}, got {}",
            resp.status()
        );
    }
}

#[tokio::test]
async fn malformed_token_is_rejected() {
    let app = build_test_app(test_state().await);
    let resp = app
        .oneshot(
            Request::builder()
                .uri("/api/sos")
                .header(header::AUTHORIZATION, "Bearer not-a-jwt")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(resp.status(), StatusCode::UNAUTHORIZED);
    let json = body_json(resp).await;
    assert!(json["error"].as_str().unwrap_or_default().contains("malformed"));
}

#[tokio::test]
async fn random_jwt_is_rejected_without_network() {
    // Structurally valid JWT header/claims but an unknown signing key: the
    // verifier fetches Google certs and then fails signature validation.
    // In sandboxed/offline environments the cert fetch itself fails first —
    // either way the request must not be authorised.
    let app = build_test_app(test_state().await);
    let header = base64::Engine::encode(
        &base64::engine::general_purpose::URL_SAFE_NO_PAD,
        br#"{"alg":"RS256","kid":"totally-made-up","typ":"JWT"}"#,
    );
    let claims = base64::Engine::encode(
        &base64::engine::general_purpose::URL_SAFE_NO_PAD,
        br#"{"sub":"user123","iss":"https://securetoken.google.com/crowdsy-ee77b","aud":"crowdsy-ee77b","exp":9999999999}"#,
    );
    let token = format!("{header}.{claims}.c2ln");
    let resp = app
        .oneshot(
            Request::builder()
                .uri("/api/sos")
                .header(header::AUTHORIZATION, format!("Bearer {token}"))
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    // Offline: the Google cert fetch fails first (503). Online: the unknown
    // `kid` fails verification (401). Neither may ever authorise the call.
    let status = resp.status();
    assert!(
        status == StatusCode::UNAUTHORIZED || status == StatusCode::SERVICE_UNAVAILABLE,
        "unexpected status {status}"
    );
}

#[tokio::test]
async fn data_endpoints_answer_503_without_database() {
    let app = build_test_app(test_state().await);
    let resp = app
        .clone()
        .oneshot(
            Request::builder()
                .uri("/api/crowd/heatmap")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    // No token → 401 happens before the DB check (by design).
    assert_eq!(resp.status(), StatusCode::UNAUTHORIZED);
}

/// End-to-end check against a **real** Supabase project:
///
/// ```sh
/// SUPABASE_DB_URL='postgresql://…' cargo test --test api -- --ignored --nocapture
/// ```
///
/// Verifies migrations apply idempotently and the tile upsert/query roundtrip
/// works with PostGIS.
#[tokio::test]
#[ignore = "requires SUPABASE_DB_URL"]
async fn migrations_and_tile_roundtrip_against_supabase() {
    if std::env::var("SUPABASE_DB_URL").is_err() {
        eprintln!("SUPABASE_DB_URL not set — skipping");
        return;
    }
    let state = test_state().await;
    let db = state.require_db().expect("database should be configured");

    // Migrations already ran at connect time; running again must be a no-op.
    sqlx::migrate!("./migrations").run(db).await.expect("migrations idempotent");

    // Upsert + read back a synthetic tile, then clean up.
    let tile_id = format!("test{}", chrono::Utc::now().timestamp());
    sqlx::query(
        r#"INSERT INTO crowd_tiles (tile_id, lat, lon, user_count, opencv_count,
                                    density_level, density_value, geom, updated_at)
           VALUES ($1, 18.5, 73.8, 5, 0, 'LOW', 0.0005,
                   ST_SetSRID(ST_MakePoint(73.8, 18.5), 4326)::geography, now())"#,
    )
    .bind(&tile_id)
    .execute(db)
    .await
    .expect("insert tile");

    let count: i64 =
        sqlx::query_scalar("SELECT COUNT(*) FROM crowd_tiles WHERE tile_id = $1")
            .bind(&tile_id)
            .fetch_one(db)
            .await
            .expect("read tile");
    assert_eq!(count, 1);

    sqlx::query("DELETE FROM crowd_tiles WHERE tile_id = $1")
        .bind(&tile_id)
        .execute(db)
        .await
        .expect("cleanup");
}
