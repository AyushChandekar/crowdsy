//! Firebase integration — the *identity* side of the migration.
//!
//! * Verifies Firebase ID tokens (RS256 against Google's securetoken certs).
//! * Reads user profile/role documents from Firestore over the REST API
//!   (service account OAuth2) — Firestore holds identity/personal data only.
//! * Sends push notifications through the FCM HTTP v1 API (FCM remains the
//!   only push-delivery service).

use std::collections::HashMap;
use std::sync::RwLock;
use std::time::{Duration, Instant};

use jsonwebtoken::algorithm::Algorithm;
use jsonwebtoken::{decode, decode_header, DecodingKey, Validation};
use serde_json::Value;

use crate::auth::AuthUser;
use crate::config::Config;
use crate::error::{AppError, AppResult};

const GOOGLE_CERTS_URL: &str =
    "https://www.googleapis.com/robot/v1/metadata/x509/securetoken@system.gserviceaccount.com";
const OAUTH_TOKEN_URL: &str = "https://oauth2.googleapis.com/token";
const DATASTORE_SCOPE: &str = "https://www.googleapis.com/auth/datastore";
const FCM_SCOPE: &str = "https://www.googleapis.com/auth/firebase.messaging";
const CERT_TTL: Duration = Duration::from_secs(6 * 60 * 60);
const ROLE_CACHE_TTL: Duration = Duration::from_secs(60);

/// Parsed service-account JSON (only the fields we need).
#[derive(Debug, Clone)]
struct ServiceAccount {
    client_email: String,
    private_key: String,
}

#[derive(Debug)]
struct TokenEntry {
    access_token: String,
    expires_at: Instant,
}

#[derive(Debug, Default)]
struct CertCache {
    fetched_at: Option<Instant>,
    keys: HashMap<String, DecodingKey>,
}

/// Firebase + Firestore + FCM client held in `AppState`.
pub struct FirebaseClient {
    http: reqwest::Client,
    project_id: String,
    service_account: Option<ServiceAccount>,
    certs: RwLock<CertCache>,
    /// One cached OAuth access token per scope.
    tokens: std::sync::Mutex<HashMap<String, TokenEntry>>,
    /// Short-lived cache of `users/{uid}` role lookups.
    role_cache: std::sync::Mutex<HashMap<String, (Option<String>, Instant)>>,
}

/// The subset of a Firestore `users/{uid}` document the backend needs.
#[derive(Debug, Clone, Default)]
pub struct FirestoreUser {
    pub role: String,
    pub name: Option<String>,
    pub verification_status: Option<String>,
    pub service_type: Option<String>,
    pub fcm_token: Option<String>,
    pub emergency_contacts: Vec<String>,
}

impl FirebaseClient {
    /// Used by tests to build a client without a service account file.
    pub fn unconfigured() -> Self {
        Self {
            http: Client::new(),
            project_id: String::new(),
            service_account: None,
            certs: RwLock::new(CertCache::default()),
            tokens: std::sync::Mutex::new(HashMap::new()),
            role_cache: std::sync::Mutex::new(HashMap::new()),
        }
    }

    pub fn new(cfg: &Config) -> AppResult<Self> {
        let service_account = match &cfg.firebase_service_account_path {
            Some(path) => {
                let raw = std::fs::read_to_string(path).map_err(|e| {
                    AppError::Unavailable(format!(
                        "cannot read Firebase service account file {}: {e}",
                        path.display()
                    ))
                })?;
                let json: Value = serde_json::from_str(&raw).map_err(|e| {
                    AppError::Unavailable(format!("invalid service account JSON: {e}"))
                })?;
                let client_email = json
                    .get("client_email")
                    .and_then(Value::as_str)
                    .ok_or_else(|| {
                        AppError::Unavailable("service account missing client_email".into())
                    })?
                    .to_string();
                let private_key = json
                    .get("private_key")
                    .and_then(Value::as_str)
                    .ok_or_else(|| {
                        AppError::Unavailable("service account missing private_key".into())
                    })?
                    .to_string();
                Some(ServiceAccount {
                    client_email,
                    private_key,
                })
            }
            None => None,
        };

        let http = reqwest::Client::builder()
            .timeout(Duration::from_secs(15))
            .build()?;

        Ok(Self {
            http,
            project_id: cfg.firebase_project_id.clone(),
            service_account,
            certs: RwLock::new(CertCache::default()),
            tokens: std::sync::Mutex::new(HashMap::new()),
            role_cache: std::sync::Mutex::new(HashMap::new()),
        })
    }

    pub fn has_service_account(&self) -> bool {
        self.service_account.is_some()
    }

    // -----------------------------------------------------------------------
    // ID-token verification
    // -----------------------------------------------------------------------

    /// Verify a Firebase ID token and build an [`AuthUser`].
    pub async fn verify_token(&self, token: &str) -> AppResult<AuthUser> {
        let header = decode_header(token)
            .map_err(|e| AppError::Unauthorized(format!("malformed token: {e}")))?;

        let kid = header.kid.ok_or_else(|| {
            AppError::Unauthorized("token missing key id".into())
        })?;

        // Refresh certs when the key id is unknown or the cache is stale.
        let needs_refresh = {
            let cache = self.certs.read().unwrap();
            cache.keys.is_empty()
                || !cache.keys.contains_key(&kid)
                || cache
                    .fetched_at
                    .map(|t| t.elapsed() > CERT_TTL)
                    .unwrap_or(true)
        };
        if needs_refresh {
            self.refresh_certs().await?;
        }

        let key = {
            let cache = self.certs.read().unwrap();
            cache.keys.get(&kid).cloned()
        }
        .ok_or_else(|| AppError::Unauthorized("signing key not found".into()))?;

        let mut validation = Validation::new(Algorithm::RS256);
        validation.set_audience(&[self.project_id.as_str()]);
        validation.set_issuer(&[format!("https://securetoken.google.com/{}", self.project_id)]);
        validation.set_required_spec_claims(&["exp", "iss", "aud", "sub"]);

        let data = decode::<Value>(token, &key, &validation)
            .map_err(|e| AppError::Unauthorized(format!("token rejected: {e}")))?;

        let claims = data.claims;
        let uid = claims
            .get("sub")
            .and_then(Value::as_str)
            .filter(|s| !s.is_empty())
            .ok_or_else(|| AppError::Unauthorized("token has no subject".into()))?
            .to_string();
        let email = claims
            .get("email")
            .and_then(Value::as_str)
            .map(str::to_string);
        // Optional custom claim (historically read by the Java filter).
        let role_claim = claims
            .get("role")
            .and_then(Value::as_str)
            .map(|r| r.to_uppercase());

        Ok(AuthUser {
            uid,
            email,
            role_claim,
        })
    }

    async fn refresh_certs(&self) -> AppResult<()> {
        let resp = self
            .http
            .get(GOOGLE_CERTS_URL)
            .send()
            .await
            .map_err(|e| AppError::Unavailable(format!("cannot fetch Google certs: {e}")))?;
        if !resp.status().is_success() {
            return Err(AppError::Unavailable(format!(
                "Google certs endpoint returned {}",
                resp.status()
            )));
        }
        let map: HashMap<String, String> = resp.json().await?;
        let mut keys = HashMap::new();
        for (kid, pem) in map {
            if let Ok(key) = DecodingKey::from_rsa_pem(pem.as_bytes()) {
                keys.insert(kid, key);
            }
        }
        if keys.is_empty() {
            return Err(AppError::Unavailable("no usable Google certs".into()));
        }
        let mut cache = self.certs.write().unwrap();
        cache.keys = keys;
        cache.fetched_at = Some(Instant::now());
        Ok(())
    }

    // -----------------------------------------------------------------------
    // Service-account OAuth2
    // -----------------------------------------------------------------------

    async fn access_token(&self, scope: &str) -> AppResult<String> {
        let sa = self
            .service_account
            .as_ref()
            .ok_or_else(|| Self::no_service_account_error())?;

        {
            let cache = self.tokens.lock().unwrap();
            if let Some(entry) = cache.get(scope) {
                if entry.expires_at > Instant::now() {
                    return Ok(entry.access_token.clone());
                }
            }
        }

        let now = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_secs())
            .unwrap_or(0);

        let claims = serde_json::json!({
            "iss": sa.client_email.clone(),
            "scope": scope,
            "aud": OAUTH_TOKEN_URL,
            "iat": now,
            "exp": now + 3600,
        });
        let key = DecodingKey::from_rsa_pem(sa.private_key.as_bytes())
            .map_err(|e| AppError::Unavailable(format!("cannot use service account key: {e}")))?;
        let assertion = jsonwebtoken::encode(
            &jsonwebtoken::Header::new(Algorithm::RS256),
            &claims,
            &key,
        )
        .map_err(|e| AppError::Internal(format!("cannot sign OAuth assertion: {e}")))?;

        let resp = self
            .http
            .post(OAUTH_TOKEN_URL)
            .form(&[
                ("grant_type", "urn:ietf:params:oauth:grant-type:jwt-bearer"),
                ("assertion", assertion.as_str()),
            ])
            .send()
            .await
            .map_err(|e| AppError::Unavailable(format!("token exchange failed: {e}")))?;
        if !resp.status().is_success() {
            let status = resp.status();
            let body = resp.text().await.unwrap_or_default();
            return Err(AppError::Unavailable(format!(
                "token exchange rejected ({status}): {body}"
            )));
        }
        let body: Value = resp.json().await?;
        let token = body
            .get("access_token")
            .and_then(Value::as_str)
            .ok_or_else(|| AppError::Unavailable("token exchange returned no access_token".into()))?
            .to_string();
        let expires_in = body
            .get("expires_in")
            .and_then(Value::as_u64)
            .unwrap_or(3600);

        let mut cache = self.tokens.lock().unwrap();
        cache.insert(
            scope.to_string(),
            TokenEntry {
                access_token: token.clone(),
                expires_at: Instant::now() + Duration::from_secs(expires_in.saturating_sub(60)),
            },
        );
        Ok(token)
    }

    fn no_service_account_error() -> AppError {
        AppError::Unavailable(
            "Firebase service account not configured — set FIREBASE_SERVICE_ACCOUNT_KEY \
             (see backend/.env.example)"
                .into(),
        )
    }

    // -----------------------------------------------------------------------
    // Firestore (identity / personal data reads only)
    // -----------------------------------------------------------------------

    async fn get_document(&self, collection: &str, id: &str) -> AppResult<Option<Value>> {
        let token = self.access_token(DATASTORE_SCOPE).await?;
        let url = format!(
            "https://firestore.googleapis.com/v1/projects/{}/databases/(default)/documents/{}/{}",
            self.project_id, collection, id
        );
        let resp = self
            .http
            .get(&url)
            .bearer_auth(&token)
            .send()
            .await?;
        if resp.status() == reqwest::StatusCode::NOT_FOUND {
            return Ok(None);
        }
        if !resp.status().is_success() {
            let status = resp.status();
            return Err(AppError::Internal(format!(
                "Firestore read failed ({status})"
            )));
        }
        let doc: Value = resp.json().await?;
        Ok(Some(doc))
    }

    /// Fetch the caller's `users/{uid}` profile (role, name, contacts, …).
    pub async fn firestore_user(&self, uid: &str) -> AppResult<Option<FirestoreUser>> {
        let doc = match self.get_document("users", uid).await? {
            Some(d) => d,
            None => return Ok(None),
        };
        let fields = doc.get("fields").cloned().unwrap_or(Value::Null);
        Ok(Some(FirestoreUser {
            role: fs_str(&fields, "role").unwrap_or_default(),
            name: fs_str(&fields, "name"),
            verification_status: fs_str(&fields, "verificationStatus"),
            service_type: fs_str(&fields, "serviceType"),
            fcm_token: fs_str(&fields, "fcmToken"),
            emergency_contacts: fs_str_array(&fields, "emergencyContacts"),
        }))
    }

    /// Cached role lookup used by the server-side authorization checks.
    pub async fn user_role(&self, uid: &str) -> AppResult<Option<String>> {
        {
            let cache = self.role_cache.lock().unwrap();
            if let Some((role, at)) = cache.get(uid) {
                if at.elapsed() < ROLE_CACHE_TTL {
                    return Ok(role.clone());
                }
            }
        }
        let role = self
            .firestore_user(uid)
            .await?
            .map(|u| u.role)
            .filter(|r| !r.is_empty());
        let mut cache = self.role_cache.lock().unwrap();
        cache.insert(uid.to_string(), (role.clone(), Instant::now()));
        Ok(role)
    }

    // -----------------------------------------------------------------------
    // FCM HTTP v1 push notifications
    // -----------------------------------------------------------------------

    async fn fcm_send(&self, body: &Value) -> AppResult<String> {
        let token = self.access_token(FCM_SCOPE).await?;
        let url = format!(
            "https://fcm.googleapis.com/v1/projects/{}/messages:send",
            self.project_id
        );
        let resp = self.http.post(&url).bearer_auth(&token).json(body).send().await?;
        if !resp.status().is_success() {
            let status = resp.status();
            let text = resp.text().await.unwrap_or_default();
            return Err(AppError::Internal(format!("FCM send failed ({status}): {text}")));
        }
        let out: Value = resp.json().await?;
        Ok(out
            .get("name")
            .and_then(Value::as_str)
            .unwrap_or_default()
            .to_string())
    }

    /// Send a notification to an FCM topic. Never panics — failures are logged
    /// (matching the old Java behaviour of best-effort delivery).
    pub async fn send_to_topic(&self, topic: &str, title: &str, body: &str, data: &[(&str, String)]) {
        let data_map: serde_json::Map<String, Value> = data
            .iter()
            .map(|(k, v)| (k.to_string(), Value::String(v.clone())))
            .collect();
        let payload = serde_json::json!({
            "message": {
                "topic": topic,
                "notification": { "title": title, "body": body },
                "data": data_map,
                "android": { "priority": "HIGH" }
            }
        });
        match self.fcm_send(&payload).await {
            Ok(name) => tracing::info!("FCM topic '{topic}' message sent: {name}"),
            Err(e) => tracing::warn!("FCM topic '{topic}' send failed: {e}"),
        }
    }

    /// Send a notification directly to one user's stored FCM registration token.
    pub async fn send_to_user_token(&self, token: &str, title: &str, body: &str) {
        let payload = serde_json::json!({
            "message": {
                "token": token,
                "notification": { "title": title, "body": body },
                "android": { "priority": "HIGH" }
            }
        });
        match self.fcm_send(&payload).await {
            Ok(name) => tracing::info!("FCM user message sent: {name}"),
            Err(e) => tracing::warn!("FCM user send failed: {e}"),
        }
    }

    /// Send to a user's device token if present (falls back to `user_<uid>`
    /// topic otherwise — kept for compatibility with the old Java sender).
    pub async fn send_to_user(&self, uid: &str, title: &str, body: &str) {
        match self.firestore_user(uid).await {
            Ok(Some(user)) => {
                if let Some(token) = user.fcm_token.filter(|t| !t.is_empty()) {
                    self.send_to_user_token(&token, title, body).await;
                } else {
                    self.send_to_topic(&format!("user_{uid}"), title, body, &[]).await;
                }
            }
            Ok(None) => {
                self.send_to_topic(&format!("user_{uid}"), title, body, &[]).await;
            }
            Err(e) => tracing::warn!("cannot load user {uid} for push: {e}"),
        }
    }
}

/// Sanitize an FCM topic segment exactly like the Flutter client does.
pub fn sanitize_topic(input: &str) -> String {
    input
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | '.' | '~' | '%') {
                c
            } else {
                '_'
            }
        })
        .collect()
}

/// `city_<City>` topic — mirrors `NotificationService.subscribeDefaults`.
pub fn city_topic(city: &str) -> String {
    format!("city_{}", sanitize_topic(city))
}

/// `role_<role>` topic — mirrors the client's role subscription.
pub fn role_topic(role: &str) -> String {
    format!("role_{}", sanitize_topic(role))
}

// ---------------------------------------------------------------------------
// Firestore REST value helpers
// ---------------------------------------------------------------------------

fn fs_str(fields: &Value, key: &str) -> Option<String> {
    fields
        .get(key)
        .and_then(|v| v.get("stringValue"))
        .and_then(Value::as_str)
        .map(str::to_string)
}

fn fs_str_array(fields: &Value, key: &str) -> Vec<String> {
    let mut out = Vec::new();
    if let Some(values) = fields
        .get(key)
        .and_then(|v| v.get("arrayValue"))
        .and_then(|v| v.get("values"))
        .and_then(Value::as_array)
    {
        for v in values {
            if let Some(s) = v.get("stringValue").and_then(Value::as_str) {
                out.push(s.to_string());
            }
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn topic_sanitization_matches_client() {
        assert_eq!(city_topic("Pune"), "city_Pune");
        assert_eq!(city_topic("New Delhi"), "city_New_Delhi");
        assert_eq!(role_topic("publicService"), "role_publicService");
        // FCM allowed charset: [a-zA-Z0-9-_.~%]
        assert_eq!(sanitize_topic("a b/c"), "a_b_c");
    }

    #[test]
    fn firestore_string_extraction() {
        let fields = serde_json::json!({
            "role": { "stringValue": "admin" },
            "name": { "stringValue": "Ayush" },
            "emergencyContacts": { "arrayValue": { "values": [
                { "stringValue": "+911234567890" },
                { "stringValue": "+919876543210" }
            ]}}
        });
        assert_eq!(fs_str(&fields, "role").as_deref(), Some("admin"));
        assert_eq!(fs_str(&fields, "missing"), None);
        assert_eq!(fs_str_array(&fields, "emergencyContacts").len(), 2);
    }
}
