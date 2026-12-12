//! Supabase Storage uploads for lost-person images / report attachments.
//!
//! When `SUPABASE_URL` + `SUPABASE_SERVICE_ROLE_KEY` are configured images go
//! to the `lost-person-images` bucket and the public object URL is stored on
//! the report. When Storage is not configured the caller falls back to the
//! legacy behaviour (base64 data URI embedded in the report row).

use base64::engine::general_purpose::STANDARD;
use base64::Engine;

use crate::config::Config;
use crate::error::{AppError, AppResult};

/// True when Supabase Storage credentials are available.
pub fn storage_configured(cfg: &Config) -> bool {
    cfg.supabase_url.is_some() && cfg.supabase_service_role_key.is_some()
}

/// Upload image bytes to Supabase Storage and return the **public URL**.
pub async fn upload_image(
    http: &reqwest::Client,
    cfg: &Config,
    report_id: &str,
    bytes: &[u8],
    content_type: &str,
) -> AppResult<String> {
    let base = cfg
        .supabase_url
        .as_deref()
        .ok_or_else(not_configured)?;
    let key = cfg
        .supabase_service_role_key
        .as_deref()
        .ok_or_else(not_configured)?;

    let ext = if content_type.contains("png") { "png" } else { "jpg" };
    let path = format!("reports/{report_id}.{ext}");
    let url = format!(
        "{base}/storage/v1/object/{}/{}",
        cfg.supabase_storage_bucket, path
    );

    let resp = http
        .post(&url)
        .header("apikey", key)
        .header("Authorization", format!("Bearer {key}"))
        .header("Content-Type", content_type)
        .header("x-upsert", "true")
        .body(bytes.to_vec())
        .send()
        .await?;

    if !resp.status().is_success() {
        let status = resp.status();
        let text = resp.text().await.unwrap_or_default();
        return Err(AppError::Internal(format!(
            "Supabase Storage upload failed ({status}): {text}"
        )));
    }

    Ok(format!(
        "{base}/storage/v1/object/public/{}/{}",
        cfg.supabase_storage_bucket, path
    ))
}

fn not_configured() -> AppError {
    AppError::Unavailable(
        "Supabase Storage not configured — set SUPABASE_URL and \
         SUPABASE_SERVICE_ROLE_KEY (see backend/.env.example)"
            .into(),
    )
}

/// Encode bytes as a `data:` URI — the legacy embedding used before Storage
/// was introduced (kept as a fallback so report creation never fails).
pub fn to_data_uri(bytes: &[u8], content_type: &str) -> String {
    format!("data:{content_type};base64,{}", STANDARD.encode(bytes))
}

/// Detect `image/jpeg` / `image/png` from magic bytes.
pub fn sniff_image_type(bytes: &[u8]) -> Option<&'static str> {
    if bytes.len() >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF {
        return Some("image/jpeg");
    }
    if bytes.len() >= 8 && bytes[0..8] == [0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A] {
        return Some("image/png");
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn data_uri_encoding() {
        let uri = to_data_uri(b"hello", "image/jpeg");
        assert_eq!(uri, "data:image/jpeg;base64,aGVsbG8=");
    }

    #[test]
    fn magic_byte_sniffing() {
        let jpeg = [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10];
        assert_eq!(sniff_image_type(&jpeg), Some("image/jpeg"));
        let png = [0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A, 0x00];
        assert_eq!(sniff_image_type(&png), Some("image/png"));
        assert_eq!(sniff_image_type(b"not an image"), None);
    }
}
