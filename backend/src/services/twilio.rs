//! Twilio SMS/WhatsApp integration — optional, exactly like the old Java
//! `TwilioService`: without credentials every send is a logged no-op.

use std::time::Duration;

use crate::config::Config;

pub struct TwilioService {
    http: reqwest::Client,
    account_sid: Option<String>,
    auth_token: Option<String>,
    from_number: Option<String>,
    whatsapp_number: Option<String>,
}

impl TwilioService {
    pub fn new(http: reqwest::Client, cfg: &Config) -> Self {
        Self {
            http,
            account_sid: cfg.twilio_account_sid.clone(),
            auth_token: cfg.twilio_auth_token.clone(),
            from_number: cfg.twilio_phone_number.clone(),
            whatsapp_number: cfg.twilio_whatsapp_number.clone(),
        }
    }

    fn configured(&self) -> bool {
        self.account_sid.is_some()
            && self.auth_token.is_some()
            && self.from_number.is_some()
    }

    /// Send an SMS. Returns the delivery status string used in the API
    /// payloads: `SENT` / `SKIPPED` / `FAILED`.
    pub async fn send_sms(&self, to: &str, body: &str) -> String {
        let (sid, token, from) = match (
            &self.account_sid,
            &self.auth_token,
            &self.from_number,
        ) {
            (Some(s), Some(t), Some(f)) => (s, t, f),
            _ => {
                tracing::warn!("Twilio not configured — skipping SMS to {to}");
                return "SKIPPED".to_string();
            }
        };

        let url = format!("https://api.twilio.com/2010-04-01/Accounts/{sid}/Messages.json");
        let result = self
            .http
            .post(&url)
            .basic_auth(sid, Some(token))
            .form(&[("To", to), ("From", from), ("Body", body)])
            .timeout(Duration::from_secs(15))
            .send()
            .await;

        match result {
            Ok(resp) if resp.status().is_success() => {
                tracing::info!("SMS sent to {to}");
                "SENT".to_string()
            }
            Ok(resp) => {
                tracing::error!("Twilio SMS to {to} failed: HTTP {}", resp.status());
                "FAILED".to_string()
            }
            Err(e) => {
                tracing::error!("Twilio SMS to {to} error: {e}");
                "FAILED".to_string()
            }
        }
    }

    /// Send a WhatsApp message (same status strings as [`send_sms`]).
    pub async fn send_whatsapp(&self, to: &str, body: &str) -> String {
        let (sid, token) = match (&self.account_sid, &self.auth_token) {
            (Some(s), Some(t)) => (s, t),
            _ => {
                tracing::warn!("Twilio not configured — skipping WhatsApp to {to}");
                return "SKIPPED".to_string();
            }
        };
        let from = match &self.whatsapp_number {
            Some(f) => f,
            None => {
                tracing::warn!("Twilio WhatsApp number missing — skipping WhatsApp to {to}");
                return "SKIPPED".to_string();
            }
        };

        let url = format!("https://api.twilio.com/2010-04-01/Accounts/{sid}/Messages.json");
        let to_field = format!("whatsapp:{to}");
        let from_field = format!("whatsapp:{from}");
        let result = self
            .http
            .post(&url)
            .basic_auth(sid, Some(token))
            .form(&[
                ("To", to_field.as_str()),
                ("From", from_field.as_str()),
                ("Body", body),
            ])
            .timeout(Duration::from_secs(15))
            .send()
            .await;

        match result {
            Ok(resp) if resp.status().is_success() => {
                tracing::info!("WhatsApp sent to {to}");
                "SENT".to_string()
            }
            Ok(resp) => {
                tracing::error!("Twilio WhatsApp to {to} failed: HTTP {}", resp.status());
                "FAILED".to_string()
            }
            Err(e) => {
                tracing::error!("Twilio WhatsApp to {to} error: {e}");
                "FAILED".to_string()
            }
        }
    }

    /// Broadcast an SOS alert to every emergency contact over SMS and
    /// WhatsApp, including a Google Maps link — same wording as the Java
    /// `TwilioService.sendSOSAlerts`.
    pub async fn send_sos_alerts(
        &self,
        emergency_type: &str,
        lat: f64,
        lon: f64,
        user_name: &str,
        contacts: &[String],
    ) {
        if !self.configured() {
            tracing::warn!("Twilio not configured — SOS contact alerts skipped");
            return;
        }
        let maps_link = format!("https://maps.google.com/?q={lat:.6},{lon:.6}");
        let message = format!(
            "EMERGENCY SOS from {user_name}!\nType: {emergency_type}\nLocation: {maps_link}\n\
             Please respond immediately or call emergency services."
        );
        for contact in contacts {
            self.send_sms(contact, &message).await;
            self.send_whatsapp(contact, &message).await;
        }
        tracing::info!(
            "SOS alerts sent to {} contacts for {emergency_type} at ({lat}, {lon})",
            contacts.len()
        );
    }
}

/// Convenience wrapper kept for API-parity tests.
pub fn sos_message(user_name: &str, emergency_type: &str, lat: f64, lon: f64) -> String {
    let maps_link = format!("https://maps.google.com/?q={lat:.6},{lon:.6}");
    format!(
        "EMERGENCY SOS from {user_name}!\nType: {emergency_type}\nLocation: {maps_link}\n\
         Please respond immediately or call emergency services."
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sos_message_contains_location_link() {
        let msg = sos_message("Ayush", "POLICE", 18.5204, 73.8567);
        assert!(msg.contains("EMERGENCY SOS from Ayush!"));
        assert!(msg.contains("Type: POLICE"));
        assert!(msg.contains("https://maps.google.com/?q=18.520400,73.856700"));
    }
}
