# Crowdsy — Unified Crowdsy Platform

Crowdsy is a crowd-management system: live crowd density on a 100 m grid,
SOS emergency requests, lost-person reports, alert broadcasts, weather/AQI,
safe routing, and PET-based crowd counting from a photo.

This repository now runs on **one Rust backend** (`backend/`) plus the
existing **Flutter app** (`dashboard/`). The old Spring Boot API (`api/`),
the Python ML microservice, and the Firebase Cloud Functions business logic
have been removed — no Java, no Python, no Node functions at runtime.

```
┌──────────────────────────┐        ┌──────────────────────────────────────┐
│  Flutter app (dashboard) │  HTTP  │  Rust backend (backend/)  :8080     │
│  Web / Android / iOS     │───────▶│  axum · PostGIS · Candle (native PET)│
│  Firebase Auth (login)   │ Bearer │  FCM v1 · Twilio · OpenWeatherMap   │
└───────────┬──────────────┘ ID token└──────────┬───────────────────────────┘
            │                                    │
            ▼                                    ▼
   Firebase (identity +                Supabase (operational data)
   personal/social data)               ├─ PostgreSQL + PostGIS  (tiles, SOS,
   ├─ Auth                              │   lost-person, alerts, predictions,
   ├─ Firestore: users,                │   environment, user locations)
   │   chats/messages,                 └─ Storage               (report images)
   │   call_requests
   └─ FCM (push only — topics
       subscribed at login)
```

Design docs: [`docs/MIGRATION_PLAN.md`](docs/MIGRATION_PLAN.md) records the
full feature-by-feature migration audit.

---

## Table of contents

1. [Repository layout](#1-repository-layout)
2. [Prerequisites](#2-prerequisites)
3. [Setup](#3-setup)
4. [Run](#4-run)
5. [Testing](#5-testing)
6. [API surface](#6-api-surface)
7. [Model setup (native PET SafeTensors)](#7-model-setup-native-pet-safetensors)
8. [Architecture details](#8-architecture-details)
9. [Troubleshooting](#9-troubleshooting)
10. [GitHub workflow](#10-github-workflow)
11. [Future deployment on Render (guide only — not deployed)](#11-future-deployment-on-render-guide-only--not-deployed)
12. [Known limitations & blockers](#12-known-limitations--blockers)

---

## 1. Repository layout

| Path | What it is |
|---|---|
| `backend/` | **The Rust backend** (axum + sqlx + native Candle PET inference). Single service for APIs, business rules, jobs and inference. |
| `backend/migrations/` | SQL migrations (PostGIS schema) — applied automatically at startup. |
| `backend/countModel/` | Put `PET_Finetuned.safetensors` here (git-ignored; loaded directly by Rust). |
| `dashboard/` | The Flutter app (Web + Android + iOS) — UI unchanged; API integration now targets the Rust backend. |
| `tools/pet_export/` | Original Python PET reference code, retained for comparison; not used by the Rust build or runtime. |
| `firebase/` | Firestore rules + Firebase Hosting config (identity data only). |
| `scripts/` | Windows PowerShell setup/run scripts. |
| `docs/MIGRATION_PLAN.md` | Migration audit and design record. |

---

## 2. Prerequisites

| Tool | Needed for | Notes |
|---|---|---|
| [Rust (rustup)](https://rustup.rs) | backend | `winget install Rustlang.Rustup` |
| [Flutter SDK](https://docs.flutter.dev/get-started/install/windows) ≥ 3.16 | app | `winget install Google.Flutter` |
| Git | everything | |
| Android platform-tools (optional) | mobile runs | `winget install Google.PlatformTools` |

**No Java. No Python or ONNX conversion is required for PET inference. No paid services required.**

---

## 3. Setup

```powershell
# from the repository root
powershell -ExecutionPolicy Bypass -File scripts\setup.ps1
```

Re-running is always safe. The script:

* checks cargo / flutter / git,
* creates `backend\.env` from `backend\.env.example` (if missing),
* runs `cargo fetch` and `flutter pub get`,
* prints the checklist below.

### 3.1 Fill in `backend\.env`

| Variable | Required for | Where to get it |
|---|---|---|
| `SUPABASE_DB_URL` | all data endpoints | Supabase → Connect → Postgres (use the **session/pooler** URL on free tier if the direct IPv6 URL fails) |
| `SUPABASE_URL` | report image uploads | Supabase → Settings → API → Project URL |
| `SUPABASE_SERVICE_ROLE_KEY` | report image uploads | Supabase → Settings → API → service_role key |
| `FIREBASE_SERVICE_ACCOUNT_KEY` | role checks, FCM push | Firebase → Project settings → Service accounts → generate JSON; save as `backend\serviceAccountKey.json` (git-ignored) and keep the default path, or set an absolute path |
| `OPENWEATHER_API_KEY` | *(optional)* Java-parity weather | openweathermap.org — without it the backend uses free key-less Open-Meteo |
| `TWILIO_*` | *(optional)* SOS SMS/WhatsApp | twilio.com — without them SOS records are still created, contact alerts are skipped |

Supabase free tier is enough. Create the schema by simply starting the
backend once — `sqlx` runs `backend/migrations/0001_init.sql` automatically
(requires the PostGIS extension, which Supabase enables by default:
Dashboard → Database → Extensions → `postgis`).

### 3.2 Firebase (once)

Accounts are created directly in the
[Firebase console](https://console.firebase.google.com) — no Node/npm step.
For each user:

1. **Authentication → Users → Add user**: enter the email + password.
2. Copy the generated **UID**, then in **Firestore → `users`** create a
   document with that UID as the document ID and the fields the app expects:
   `name`, `email`, `city`, `role` (`citizen` | `publicService` | `admin`),
   and — for `publicService` — `serviceType` (`Fire` | `Police` | `Ambulance`)
   plus `verificationStatus` (`APPROVED` so they can act on SOS).

The Flutter app's Firebase config lives in
`dashboard/lib/config/firebase_options.dart` (web key is set; **Android/iOS
keys are placeholders** — see [limitations](#12-known-limitations--blockers)).

### 3.3 Install the PET checkpoint

Download `PET_Finetuned.safetensors` from the Awiros crowd-counting model and
place it at `backend\countModel\PET_Finetuned.safetensors`. The Rust backend
loads the checkpoint directly; no Python environment or model conversion is
needed. Until the file exists, everything else still runs — only
`/api/crowd/estimate` answers 503.

---

## 4. Run

### One command (backend + Flutter Web)

```powershell
powershell -ExecutionPolicy Bypass -File scripts\start-all.ps1
```

This opens **two windows** (backend `cargo run`, Flutter `flutter run
-d web-server`), waits for health, then opens
**http://localhost:3000**. Close the windows to stop.

### Separate commands

```powershell
# Backend only — http://localhost:8080  (health: /health)
powershell -ExecutionPolicy Bypass -File scripts\start-backend.ps1

# Flutter Web only — http://localhost:3000
powershell -ExecutionPolicy Bypass -File scripts\start-flutter-web.ps1

# Mobile (Android emulator/device): sets adb reverse, then flutter run
powershell -ExecutionPolicy Bypass -File scripts\start-mobile.ps1
```

Equivalent plain commands, if you prefer not to use the scripts:

```powershell
# backend
cd backend ; cargo run                 # or: cargo run --release

# flutter web
cd dashboard ; flutter run -d web-server --web-port=3000

# mobile — the app calls http://localhost:8080, so expose that port:
adb reverse tcp:8080 tcp:8080
cd dashboard ; flutter run
```

The backend binds `0.0.0.0:8080` (override with `BIND_ADDR`). The app's
base URL defaults to `http://localhost:8080/api` and can be overridden at
build time:

```powershell
flutter run -d web-server --dart-define=CROWDSY_API_BASE_URL=http://192.168.1.20:8080/api
```

---

## 5. Testing

### Backend (Rust)

```powershell
cd backend
cargo test                    # unit + API-surface tests (no external services)
cargo test migrations_and_tile_roundtrip_against_supabase -- --ignored
                              # optional: uses SUPABASE_DB_URL
cargo test inference_on_native_checkpoint -- --ignored --nocapture
                              # optional: requires PET_Finetuned.safetensors; runs CPU inference
```

What the default suite covers:

* geohash encode/decode/neighbors vectors (Pune/Delhi/London/NYC),
* density classification thresholds (LOW ≤ 30, MEDIUM ≤ 70, HIGH > 70),
* movement-surge algorithm + Holt linear prediction + weather risk score,
* storage image-sniffing, safest-route via-point logic, FCM topic sanitising,
* HTTP: `/health` is public, `/api/**` returns 401 without a token,
  malformed/random JWTs are rejected.

### App (Flutter)

```powershell
cd dashboard
flutter analyze                # must be clean before you trust a change
flutter test                   # API base URL + polling helper tests
```

### End-to-end smoke test

1. `scripts\start-all.ps1`
2. `curl http://localhost:8080/health` → `{"status":"UP",…}`
3. Log in on http://localhost:3000 with an account created in the Firebase console (§3.2).
4. Crowd monitor: live tiles appear within ~5 s (empty until users' GPS pings arrive).
5. `POST /api/location/update` with a Bearer token (e.g. from the browser
   devtools network tab) → the tile row appears in `/api/crowd/heatmap`.
6. SOS → creates a row; status transitions work for admin; the reporter sees
   it under “My requests”.

---

## 6. API surface

All `/api/**` routes require `Authorization: Bearer <Firebase ID token>`;
`/health` is public. Errors are `{"error": "…"}` with a proper HTTP status.

| Method & path | Purpose |
|---|---|
| `GET /health` | liveness |
| `POST /api/location/update` | 10 s GPS ping → tile + velocity + surge alerts |
| `GET /api/location/tiles` · `GET /api/crowd/heatmap` | density tiles (100 m cells, geohash precision 6) |
| `GET /api/location/users` | anonymised live user dots |
| `GET /api/crowd/predict/{tileId}` | congestion forecast (Holt linear, 5-min job) |
| `POST /api/crowd/estimate` | multipart `file` → native Rust PET crowd count + points |
| `GET /api/routes/safe?originLat,…&preference=nearest\|safest` | legacy server-side route (the app routes via OSRM itself) |
| `POST /api/sos/create` · `GET /api/sos?city,status` · `PUT /api/sos/{id}/status` · `GET /api/sos/stats` | SOS lifecycle (Twilio + FCM side effects) |
| `POST /api/lost-person/create` · `GET /api/lost-person/list` · `GET /api/lost-person/{id}` | lost-person reports (image → Supabase Storage) |
| `GET /api/lost-persons?status,city` · `GET /api/lost-persons/pending` · `PUT …/approve\|reject` · `DELETE /api/lost-persons/{id}` | management + approval flow (city-wide FCM broadcast) |
| `GET/POST /api/alerts` · `PUT/DELETE /api/alerts/{id}` | broadcast history + admin/owner CRUD + FCM |
| `GET /api/user-alerts` · `PUT /api/user-alerts/{id}/dismiss` | per-user crowd-surge alerts |
| `GET /api/environment/status?lat,lon` | weather + AQI + risk score (persisted) |

Legacy aliases from the old Java API are kept:
`/api/admin/lost-person/{pending,approve,reject}`,
`/api/admin/alerts/broadcast`, `/api/admin/sos/stats`.

**Firestore now holds only** `users`, `chats`/`messages`, `call_requests`
(`firebase/firestore.rules` denies everything else). Operational data lives
in Supabase; FCM is push-only.

---

## 7. Model setup (native PET SafeTensors)

The Awiros PET (Point quEry Transformer) checkpoint is used directly by the
Rust backend. Download the repository's `PET_Finetuned.safetensors` file and
put it at:

```text
backend/countModel/PET_Finetuned.safetensors
```

Or set an absolute/relative path in `backend/.env`:

```dotenv
PET_MODEL_PATH=countModel/PET_Finetuned.safetensors
PET_THRESHOLD=0.25
PET_CANVAS_WIDTH=1024
PET_CANVAS_HEIGHT=768
```

No Python service, Python export, ONNX file, or libtorch installation is
involved. The backend uses Candle's pure-Rust CPU runtime and loads the
SafeTensors checkpoint at startup. The Rust implementation mirrors the
checkpoint's VGG16-BN/FPN backbone, four progressive-window encoder layers,
quadtree split map, sparse/dense query decoders, and point-coordinate heads.

The fixed letterbox canvas defaults to 1024×768. Both dimensions must be
positive multiples of 256. `PET_THRESHOLD` (default `0.25`) is applied in
Rust at inference time. Relative `PET_MODEL_PATH` values resolve from the
`backend/` working directory used by `scripts/start-backend.ps1`.

---

## 8. Architecture details

* **Auth** — Firebase ID tokens verified server-side (Google x509 cert
  cache, audience/issuer checks). Roles are read from Firestore
  `users/{uid}` (60 s cache): `admin`, `publicService`, everyone else
  citizen. Admin-only: alert CRUD, lost-person approve/reject/delete,
  SOS stats. SOS status updates: admin **or** verified PSU whose
  `serviceType` matches the SOS `emergencyType` (Fire↔FIRE, …).
* **Density** — each ping upserts a privacy-preserving row; the tile count
  (GPS + image estimates) is classified `LOW ≤ 30 < MEDIUM ≤ 70 < HIGH`
  (env-tunable), `density = count / 10 000 m²`.
* **Surge alerts** — dot-product movement analysis (threshold 5) →
  `user_alerts` row → shown by the crowd monitor → dismissed via API.
* **Prediction** — background job every `PREDICTION_INTERVAL_MINUTES` (5)
  runs Holt linear trend (α=0.5, β=0.3) over the last 24 density points per
  active tile; also available on demand at `/api/crowd/predict/{tileId}`.
* **SOS** — creation sends Twilio SMS/WhatsApp to the profile's emergency
  contacts (if configured) and pushes FCM to `role_publicService`.
* **Notifications** — the app subscribes to `all_users`, `city_<City>`,
  `role_<role>` at login (and unsubscribes at logout); the backend publishes
  to those topics plus direct `fcmToken` messages for reporter notices.
* **Weather** — OpenWeatherMap when a key is set (Java parity), key-less
  Open-Meteo otherwise; AQI always Open-Meteo; every reading persisted to
  `environmental_observations`.
* **Routing** — the Flutter app still computes routes itself (OSRM +
  local dangerous-tile avoidance — `MEDIUM` now counts as dangerous);
  `/api/routes/safe` preserves the old server-side algorithm for API
  compatibility.

---

## 9. Troubleshooting

| Symptom | Fix |
|---|---|
| `cargo run` fails to connect to Supabase | Check `SUPABASE_DB_URL`. On free tier the direct URL is IPv6 — use the **Session pooler** URL (port 6543) if your network has no IPv6. |
| `postgis` extension missing | Supabase → Database → Extensions → enable `postgis`, restart the backend (migrations re-run automatically). |
| App: *Backend unreachable at http://localhost:8080* | Backend not running; or on mobile run `adb reverse tcp:8080 tcp:8080`; or build with `--dart-define=CROWDSY_API_BASE_URL=…`. |
| 401 on every API call | Token expired → re-login. Clock skew on the machine can also invalidate JWTs (check system time). |
| 503 on data endpoints | `SUPABASE_DB_URL` missing/typo — see the startup log warning. |
| 503 on `/api/crowd/estimate` | Check that `backend/countModel/PET_Finetuned.safetensors` exists and `PET_MODEL_PATH` points to it; also ensure the backend was not built with `--no-default-features`. |
| PET checkpoint fails to load | Confirm it is the Awiros `PET_Finetuned.safetensors` state-dict checkpoint (not a partial/sharded download) and that it is readable. The backend loads the tensors directly; it does not accept ONNX files. |
| Crowd counts look off | Compare with the Awiros reference implementation using the same image, 1024×768 canvas, letterboxing and `PET_THRESHOLD`; a non-matching checkpoint or preprocessing can change counts. |
| FCM topics never receive pushes | Put `serviceAccountKey.json` in place (`FIREBASE_SERVICE_ACCOUNT_KEY`), restart the backend, and confirm the app logged in *after* the subscription code ran. |
| Admin endpoints return 403/503 | The `users/{uid}.role` document must say `admin`; 503 means the service account is missing. |
| Port already in use | `BIND_ADDR=127.0.0.1:8081` in `backend\.env`, and `--dart-define=CROWDSY_API_BASE_URL=http://localhost:8081/api`. |
| `flutter run` web CORS errors | The backend allows all origins by default (`CorsLayer`) — if you changed it, allow `http://localhost:3000`. |
| Twilio not sending | `TWILIO_*` empty → logged as *skipped*; invalid credentials → logged as *failed*; SOS creation still succeeds. |

---

## 10. GitHub workflow

```powershell
# branch → work → commit
git checkout -m main          # create a feature branch from main
git add -A
git commit -m "describe the change"

# push and open a PR
git push -u origin HEAD
gh pr create --title "…" --body "…"

# after review
gh pr merge <number> --squash     # or --merge / --rebase
```

Rules of the road:

* **Never commit** `backend/.env`, `serviceAccountKey.json`, `*.pem`,
  `*.onnx`, `*.safetensors` — all are git-ignored; only `.env.example`
  placeholders belong in the repo.
* Keep `flutter analyze` and `cargo test` green on your branch.
* One PR per logical change; describe the feature impact in the body.

---

## 11. Future deployment on Render (guide only — not deployed)

> This section is documentation only. Nothing in this migration was
> deployed; local development runs entirely on your machine.

When you choose to deploy later (Render's free tier works for a trial):

1. **Backend as a Web Service**
   * Root directory: `backend`
   * Build: `cargo build --release`
   * Start: `./target/release/crowdsy-backend`
   * Health check path: `/health`
   * Environment (all via Render dashboard → Environment, never in git):
     `SUPABASE_DB_URL`, `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`,
     `FIREBASE_PROJECT_ID`, `FIREBASE_SERVICE_ACCOUNT_KEY` (paste the JSON
     content — write it to a file at startup or use a secret file),
     `OPENWEATHER_API_KEY`, `TWILIO_*`, `PET_*`, `BIND_ADDR=0.0.0.0:10000`
     (Render assigns the port via `PORT` — wire `BIND_ADDR` accordingly).
   * **Disk**: attach a persistent disk and put
     `PET_Finetuned.safetensors` on it (`PET_MODEL_PATH=/opt/crowdsy/countModel/PET_Finetuned.safetensors`) —
     free instances have ephemeral filesystems.
2. **Flutter Web as a Static Site**
   * Build: `cd dashboard && flutter build web --release`
   * Publish directory: `dashboard/build/web`
   * `--dart-define=CROWDSY_API_BASE_URL=https://your-backend.onrender.com/api`
   * Or keep Firebase Hosting for the web app (the existing
     `firebase/firebase.json` hosting block already points at
     `dashboard/build/web`).
3. **Free-tier caveats**: instances sleep after inactivity (first request
   wakes them — fine for demos); Supabase pooler limits concurrent
   connections (the backend pools at 10); Render's free Postgres is not
   used — you keep your Supabase project.
4. **Never** put service-account keys or Supabase service-role keys in the
   repo or in client builds — they belong in Render environment variables.

---

## 12. Known limitations & blockers

Honest status of this migration — please read:

1. **Not yet compiled in this environment.** Cargo/Rust, Flutter and Dart are
   not installed in this sandbox, so the source changes could not be compiled
   or tested here. The Cargo lockfile was not regenerated; run `cargo fetch`
   (or `cargo check`) to resolve Candle and refresh it, then run `cargo test`
   in `backend/`, followed by `flutter analyze` and `flutter test` in
   `dashboard/` on the Windows machine.
2. **Native PET inference needs the actual weights for end-to-end validation.**
   The Awiros SafeTensors checkpoint is not stored in Git; add it at
   `backend/countModel/PET_Finetuned.safetensors` and run the ignored native
   inference test described in §5. The Rust port loads the tensors directly
   and needs no Python/ONNX conversion.
3. **Count fidelity is not yet benchmarked against Awiros' reference.** The
   native Rust implementation uses the configurable letterboxed canvas
   (default 1024×768) and `PET_THRESHOLD`; compare counts on representative
   images before using it for operational decisions. This is a CPU implementation
   and model latency/memory use should also be measured on the deployment host.
4. **No automatic data migration.** Historical Firestore documents
   (`sos_requests`, `lost_person_reports`, `alerts`, `crowd_tiles`, …) are
   *not* copied into Supabase — the app now reads/writes only the new
   stores, so old records are invisible (and Firestore writes are denied by
   the new rules). If you need history, export it once with a small script
   and `INSERT` it; the schemas are in `backend/migrations/0001_init.sql`.
5. **Realtime became polling.** Firestore `snapshots()` streams were
   replaced by HTTP polls (5–10 s) via `pollStream`. Slightly higher
   latency and load than true push; no WebSockets in this version.
6. **Android/iOS Firebase keys are placeholders** in
   `dashboard/lib/config/firebase_options.dart`
   (`YOUR_ANDROID_API_KEY` / `YOUR_IOS_API_KEY`) — they were already
   placeholders before this migration. Mobile builds need real keys from
   the Firebase console (web is configured). Login on mobile will not work
   until those are filled in.
7. **PSU read filtering is client-side.** The old Firestore rules hid
   non-matching SOS types from PSU accounts; the backend list endpoint
   returns all SOS records to any authenticated caller (same as the old
   Java API) and the UI filters. Write paths are enforced server-side.
8. **`/api/routes/safe` is compatibility-only** — the Flutter app computes
   routes itself (OSRM + local tile avoidance). The endpoint preserves the
   old Java behaviour but is not used by the UI.
9. **Free-tier dependencies**: Supabase free tier, Open-Meteo (no key),
   FCM free quota. Twilio/OpenWeatherMap are optional paid-if-used; every
   paid integration degrades gracefully when unconfigured.
