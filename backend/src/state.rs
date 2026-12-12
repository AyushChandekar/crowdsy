//! Application state shared by all routes.

use std::sync::Arc;
use std::time::Duration;

use sqlx::postgres::PgPoolOptions;
use sqlx::PgPool;

use crate::config::Config;
use crate::error::{AppError, AppResult};
use crate::firebase::{FirebaseClient, FirestoreUser};
use crate::auth::AuthUser;
use crate::services::pet::PetEngine;
use crate::services::pet_remote::RemotePetPool;

#[derive(Clone)]
pub struct AppState {
    pub cfg: Arc<Config>,
    /// `None` when `SUPABASE_DB_URL` is not configured — data endpoints then
    /// answer 503 instead of crashing, so the API surface stays testable.
    pub db: Option<PgPool>,
    pub firebase: Arc<FirebaseClient>,
    pub http: reqwest::Client,
    /// Native PET engine (`None` when the checkpoint is absent / feature off).
    pub pet: Arc<Option<PetEngine>>,
    /// Dedicated PET replicas (`None` when `PET_SERVICE_URLS` is unset).
    pub pet_remote: Option<Arc<RemotePetPool>>,
}

impl AppState {
    pub fn require_db(&self) -> AppResult<&PgPool> {
        self.db
            .as_ref()
            .ok_or_else(|| AppError::Unavailable(
                "Supabase database not configured — set SUPABASE_DB_URL \
                 (see backend/.env.example)"
                    .into(),
            ))
    }

    /// Server-side role check: `admin`.
    pub async fn require_admin(&self, user: &AuthUser) -> AppResult<()> {
        let role = self.firebase.user_role(&user.uid).await?;
        if role.as_deref() == Some("admin") {
            Ok(())
        } else {
            Err(AppError::Forbidden("Admin access required".into()))
        }
    }

    /// Server-side role check: `admin` **or** a verified public-service
    /// account (mirrors the old Firestore rules / Java `isAdmin` gate).
    pub async fn require_admin_or_psu(&self, user: &AuthUser) -> AppResult<()> {
        let profile = self
            .firebase
            .firestore_user(&user.uid)
            .await?
            .unwrap_or_default();
        let is_admin = profile.role == "admin";
        let is_verified_psu = profile.role == "publicService"
            && profile.verification_status.as_deref() == Some("APPROVED");
        if is_admin || is_verified_psu {
            Ok(())
        } else {
            Err(AppError::Forbidden("Admin access required".into()))
        }
    }

    /// The caller's Firestore profile (role, service type, contacts, …).
    pub async fn caller_profile(&self, user: &AuthUser) -> AppResult<FirestoreUser> {
        Ok(self
            .firebase
            .firestore_user(&user.uid)
            .await?
            .unwrap_or_default())
    }
}

/// Connect to Supabase Postgres (when configured) and run embedded migrations.
pub async fn connect_db(cfg: &Config) -> AppResult<Option<PgPool>> {
    let url = match &cfg.supabase_db_url {
        Some(url) if !url.is_empty() => url.clone(),
        _ => {
            tracing::warn!(
                "SUPABASE_DB_URL is not set — crowd/SOS/lost-person endpoints \
                 will return 503 until it is configured"
            );
            return Ok(None);
        }
    };

    let pool = PgPoolOptions::new()
        .max_connections(10)
        .acquire_timeout(Duration::from_secs(10))
        .connect(&url)
        .await
        .map_err(|e| AppError::Unavailable(format!("cannot connect to Supabase Postgres: {e}")))?;

    sqlx::migrate!("./migrations")
        .run(&pool)
        .await
        .map_err(|e| AppError::Internal(format!("migration failed: {e}")))?;
    tracing::info!("Supabase Postgres connected, schema migrations applied");

    Ok(Some(pool))
}
