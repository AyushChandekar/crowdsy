# CrowdNavia — Unified Crowd-Safety Platform

CrowdNavia is a crowd-management system: live crowd density on a 100 m grid,
SOS emergency requests, lost-person reports, alert broadcasts, weather/AQI,
safe routing, and PET-based crowd counting from a photo.

The repository runs on **one Rust backend** (`backend/`) plus the
**Flutter app** (`dashboard/`). The old Spring Boot API, the Python ML
microservice and the Firebase Cloud Functions business logic have been
removed — there is no Java, Python or Node code at runtime.

```
┌──────────────────────────┐        ┌──────────────────────────────────────┐
│  Flutter app (dashboard) │  HTTP  │  Rust backend (backend/)  :8080      │
│  Web / Android / iOS     │───────▶│  axum · PostGIS · Candle (native PET)│
│  Firebase Auth (login)   │ Bearer │  FCM v1 · OpenWeatherMap             │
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
11. [Deployment: Hugging Face + Render free tier](#11-deployment-hugging-face--render-free-tier)
12. [Known limitations & blockers](#12-known-limitations--blockers)

---

## 1. Repository layout

| Path | What it is |
|---|---|
| `backend/` | **The Rust backend** (axum + sqlx + native Candle PET inference). One service for the HTTP API, business rules, background jobs and inference. |
| `backend/migrations/` | SQL migrations (PostGIS schema) — applied automatically at startup. |
| `backend/countModel/` | Holds `PET_Finetuned.safetensors` (git-ignored; loaded directly by Rust). |
| `dashboard/` | The Flutter app (Web + Android + iOS) — UI unchanged; API integration targets the Rust backend. |
| `firebase/` | Firestore security rules. |
| `firebase.json` / `.firebaserc` | Firebase Hosting + rules deploy configuration (kept at the repository root). |
| `render.yaml` | Render Blueprint for the free-tier deployment — see §11. |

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
# 1. Backend environment file
cd backend
copy .env.example .env        # then edit it — see §3.1
cargo fetch                   # warm the crate cache

# 2. Flutter dependencies
cd ..\dashboard
flutter pub get
```

### 3.1 Fill in `backend\.env`

| Variable | Required for | Where to get it |
|---|---|---|
| `SUPABASE_DB_URL` | all data endpoints | Supabase → Connect → Postgres (use the **session/pooler** URL on free tier if the direct IPv6 URL fails) |
| `SUPABASE_URL` | report image uploads | Supabase → Settings → API → Project URL |
| `SUPABASE_SERVICE_ROLE_KEY` | report image uploads | Supabase → Settings → API → service_role key |
| `FIREBASE_SERVICE_ACCOUNT_KEY` | role checks, FCM push | Firebase → Project settings → Service accounts → generate JSON; save as `backend\serviceAccountKey.json` (git-ignored) and keep the default path, or set an absolute path |
| `OPENWEATHER_API_KEY` | *(optional)* Java-parity weather | openweathermap.org — without it the backend uses free key-less Open-Meteo |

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
`dashboard/lib/config/firebase_options.dart` (web **and** Android keys are
configured; only the iOS entry is a placeholder — see
[limitations](#12-known-limitations--blockers)).

### 3.3 Install the PET checkpoint

Download `PET_Finetuned.safetensors` from the Awiros crowd-counting model and
place it at `backend\countModel\PET_Finetuned.safetensors`. The Rust backend
loads the checkpoint directly; no Python environment or model conversion is
needed. Until the file exists, everything else still runs — only
`/api/crowd/estimate` answers 503.

---

## 4. Run

### Backend + Flutter Web (two terminals)

```powershell
# Terminal 1 — backend on http://localhost:8080  (health: /health)
cd backend ; cargo run                 # or: cargo run --release

# Terminal 2 — Flutter Web on http://localhost:3000
cd dashboard ; flutter run -d web-server --web-port=3000
```

Then open **http://localhost:3000**.

### Mobile (Android emulator/device)

```powershell
# The app calls http://localhost:8080, so expose that port to the device:
adb reverse tcp:8080 tcp:8080
cd dashboard ; flutter run
```

The backend binds `0.0.0.0:8080` (override with `BIND_ADDR`). The app's
base URL defaults to `http://localhost:8080/api` and can be overridden at
build time:

```powershell
flutter run -d web-server --dart-define=CROWDNAVIA_API_BASE_URL=http://192.168.1.20:8080/api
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

1. Start the backend and Flutter Web (§4).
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
| `POST /api/sos/create` · `GET /api/sos?city,status` · `PUT /api/sos/{id}/status` · `GET /api/sos/stats` | SOS lifecycle (FCM side effects) |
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
`backend/` working directory.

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
* **SOS** — creation stores the request and pushes FCM to
  `role_publicService` so responders are notified; the reporter tracks it
  under “My requests”. Contact alerting over SMS/WhatsApp is not performed by
  the backend.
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
| App: *Backend unreachable at http://localhost:8080* | Backend not running; or on mobile run `adb reverse tcp:8080 tcp:8080`; or build with `--dart-define=CROWDNAVIA_API_BASE_URL=…`. |
| 401 on every API call | Token expired → re-login. Clock skew on the machine can also invalidate JWTs (check system time). |
| 503 on data endpoints | `SUPABASE_DB_URL` missing/typo — see the startup log warning. |
| 503 on `/api/crowd/estimate` | Either (a) an all-in-one build with no engine: ensure `backend/countModel/PET_Finetuned.safetensors` exists and `PET_MODEL_PATH` points to it, and that the build did *not* use `--no-default-features`; or (b) the role-split deploy: confirm `PET_SERVICE_URLS` lists reachable replicas and every replica is `CROWDNAVIA_ROLE=pet` with the checkpoint loaded. The API logs each replica it tries and why it failed over. |
| PET checkpoint fails to load | Confirm it is the Awiros `PET_Finetuned.safetensors` state-dict checkpoint (not a partial/sharded download) and that it is readable. The backend loads the tensors directly; it does not accept ONNX files. |
| Crowd counts look off | Compare with the Awiros reference implementation using the same image, 1024×768 canvas, letterboxing and `PET_THRESHOLD`; a non-matching checkpoint or preprocessing can change counts. |
| FCM topics never receive pushes | Put `serviceAccountKey.json` in place (`FIREBASE_SERVICE_ACCOUNT_KEY`), restart the backend, and confirm the app logged in *after* the subscription code ran. |
| Admin endpoints return 403/503 | The `users/{uid}.role` document must say `admin`; 503 means the service account is missing. |
| Port already in use | `BIND_ADDR=127.0.0.1:8081` in `backend\.env`, and `--dart-define=CROWDNAVIA_API_BASE_URL=http://localhost:8081/api`. |
| `flutter run` web CORS errors | The backend allows all origins by default (`CorsLayer`) — if you changed it, allow `http://localhost:3000`. |

---

## 10. GitHub workflow

```powershell
# branch → work → commit
git checkout -b feature/my-change main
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

## 11. Deployment: Hugging Face + Render free tier

> The Blueprint in `render.yaml` encodes this topology already; the steps below
> explain each service and the secrets it needs.

The zero-cost split: **model weights on Hugging Face**, a **public API on
Render's free instance**, **two dedicated PET replicas** (also Render free), and
**Flutter Web as a static site**.

**Why the model lives in separate services.** Render's free instance gives
512 MB RAM and no persistent disk, and the Candle checkpoint alone is 214 MB —
close to half the budget. Rather than run the model inside the public API (where
a database pool, a Firebase client and the background jobs compete for the same
512 MB), the API ships **without** Candle: it is built with
`--build-arg CARGO_FEATURES=none` (`cargo build --release --no-default-features`),
a ~10 MB binary that peaks far below the RAM cap, and it **forwards** every
`/api/crowd/estimate` upload to a replica. Each replica is the *same image* built
with `CARGO_FEATURES=native-pet`, runs with `CROWDNAVIA_ROLE=pet`, and therefore
spends its entire 512 MB on the model. Hugging Face cannot host the Rust service
itself: since September 2026 Gradio and Docker Spaces require a paid plan, and
only Static Spaces stay free.

**One image, two roles.** `CROWDNAVIA_ROLE` selects behaviour at runtime:

| Role | Database / Firebase / jobs | PET model | Exposes |
| --- | --- | --- | --- |
| `api` (default) | yes | only if compiled in *and* loaded — otherwise forwards | the full `/api/**` surface |
| `pet` | no | always (the checkpoint is required to boot) | `POST /pet/estimate`, `GET /health` |

The API dispatches to the replicas in **round-robin order with failover**: a
sleeping, cold or OOM-ing replica is skipped and the next one is tried, so one
user's request never fails just because a replica is unavailable. `PET_SHARED_SECRET`
optionally guards the replicas with an `X-Pet-Token` header.

### 11.1 Put the checkpoint on Hugging Face (free)

Public model repos cost nothing and hold the 214 MB SafeTensors file, which is
gitignored and therefore absent from Render's Git-based build.

```bash
pip install -U "huggingface_hub[cli]"
huggingface-cli login
huggingface-cli repo create crowdnavia-pet --repo-type model
cd backend/countModel
huggingface-cli upload <your-username>/crowdnavia-pet PET_Finetuned.safetensors
```

That yields a permanent URL, used as `PET_MODEL_URL` by any host running the
Candle build (the image entrypoint downloads it at boot when the file is
missing):

```
PET_MODEL_URL=https://huggingface.co/<your-username>/crowdnavia-pet/resolve/main/PET_Finetuned.safetensors
```

### 11.2 Backend on Render free

`render.yaml` at the repository root declares the whole topology. In the Render
dashboard: **New +** → **Blueprint** → select the repository. Render builds
`backend/Dockerfile` **three times** — once per service — then prompts for every
variable marked `sync: false`:

| Service | Role | Cargo build | Purpose |
| --- | --- | --- | --- |
| `crowdnavia-backend` | `api` | `CARGO_FEATURES=none` | the public API; forwards crowd estimation |
| `crowdnavia-pet-1` | `pet` | `CARGO_FEATURES=native-pet` | PET inference replica #1 |
| `crowdnavia-pet-2` | `pet` | `CARGO_FEATURES=native-pet` | PET inference replica #2 |

Note on the build: Render's Blueprint has no `dockerBuildArgs` field. Instead it
translates a service's **environment variables into Docker build args**, so
`render.yaml` declares `CARGO_FEATURES` under each service's `envVars`; that value
reaches the Dockerfile's `ARG CARGO_FEATURES` and selects which build to compile.
(Manual/local builds instead pass `--build-arg CARGO_FEATURES=native-pet`.)

The 214 MB checkpoint is **not** baked into the image (it is gitignored). Each
replica sets `PET_MODEL_URL` to the public Hugging Face model repo, so its
entrypoint downloads the weights to `/tmp` on each boot before starting the
server. The API service does **not** set `PET_MODEL_URL` — it never loads a model.

**Wiring the API to the replicas.** The API needs to know where the replicas
live, so `render.yaml` sets:

```
CROWDNAVIA_ROLE=api
PET_SERVICE_URLS=https://crowdnavia-pet-1.onrender.com,https://crowdnavia-pet-2.onrender.com
```

Render's default domain is `https://<service-name>.onrender.com`, so these URLs
match the replica names in the Blueprint. If you rename a replica or attach a
custom domain, update `PET_SERVICE_URLS` and redeploy the API (this is an env-var
change — no image rebuild).

`PET_SHARED_SECRET` is optional but recommended: set the **same** value on the
API and on both replicas. When set, the replicas reject any request without a
matching `X-Pet-Token` header, so random internet traffic cannot consume your
inference budget.

Environment for the **API** service (dashboard → Environment, never in git):

| Variable | Notes |
| --- | --- |
| `SUPABASE_DB_URL` | Supabase dashboard → Connect → Postgres. URL-encode `@` as `%40`. |
| `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY` | Storage uploads for lost-person images. |
| `FIREBASE_SERVICE_ACCOUNT_KEY` | Set it to the **path** `/etc/secrets/serviceAccountKey.json` — see the Secret File note below. Do **not** paste the raw JSON into an env var. |
| `FIREBASE_PROJECT_ID` | `crowdsy-v1` |
| `OPENWEATHER_API_KEY` | Optional. |
| `PET_SERVICE_URLS`, `PET_SHARED_SECRET` | Point at the replicas (see above). |

The **replicas** need only `CARGO_FEATURES=native-pet`, `CROWDNAVIA_ROLE=pet`,
`PET_MODEL_URL` and `PET_SHARED_SECRET` — no database or Firebase credentials at
all. Keeping those secrets off the replicas also limits blast radius: a replica
has nothing to leak but the model.

`BIND_ADDR` needs no configuration: Render publishes the port as `$PORT` and the
image entrypoint maps it to `BIND_ADDR` at startup.

**Firebase key: use a Secret File, not an env var.** The service-account key is a
multi-line JSON document; pasting it into a Render environment variable is
fragile (quotes/newlines get mangled, and the app then fails at startup with
`invalid service account JSON: trailing characters ...`). Instead:

1. Render dashboard → service → **Environment** → **Secret Files** → **Add file**.
2. File name: `serviceAccountKey.json` (contents: paste the JSON from
   `backend/serviceAccountKey.json`).
3. Set the env var `FIREBASE_SERVICE_ACCOUNT_KEY=/etc/secrets/serviceAccountKey.json`.

Render mounts secret files at `/etc/secrets/<filename>` at runtime. The
entrypoint sees that the path exists and reads it directly; it only falls back to
writing a `/tmp` file when the value is raw JSON. `backend/.dockerignore`
already excludes `serviceAccountKey.json`, so it never lands in the image.

### 11.3 Flutter Web as a static site

```bash
cd dashboard
flutter build web --release \
  --dart-define=CROWDNAVIA_API_BASE_URL=https://crowdnavia-backend.onrender.com/api
```

Publish `dashboard/build/web` to Firebase Hosting or to Render's own static site.
The API base URL is baked in at compile time, so changing the backend URL means
rebuilding the web app.

The Firebase config lives at the **repository root** (`firebase.json` +
`.firebaserc`), because the CLI refuses a `hosting.public` path outside the
config's directory. Deploy from the root:

```powershell
cd <repository root>
firebase use --add          # once: pick crowdsy-v1
firebase deploy --only hosting,firestore:rules
```

The Flutter web app runs at `https://crowdsy-v1.web.app` (auto-authorized in
Firebase Auth).

### 11.4 Free-tier caveats and the upgrade path

* Render free instances sleep after 15 minutes idle; the first request
  cold-starts them. This applies to the replicas too, so the first crowd
  estimation after a quiet spell can take ~30–60 s while a replica reloads its
  214 MB checkpoint. The API's failover masks this when only one replica is cold
  — but both being cold means the request waits for whichever wakes first. The
  5-minute prediction job (API only) pauses while asleep and resumes on wake.
* The free plan grants roughly **750 instance-hours per workspace per month**.
  Three free services that ran around the clock would blow past that; this
  topology assumes a personal app where the two replicas are idle most of the
  time and get suspended (not billed) when they sleep.
* Each replica has 512 MB, which is below the ~1 GB native PET wants. Inference
  is serialized behind a mutex, so a replica handles one estimation at a time —
  fine for one or two concurrent users. Under a sustained burst expect slow
  responses and possible OOM restarts; raise the replicas' `plan` to standard
  (2 GB) if so. Adding a third replica spreads the load further without raising
  the per-request ceiling.
* The 214 MB checkpoint downloads from `PET_MODEL_URL` on every boot, so a
  replica cold start is noticeably slower than a warm one.
* To drop the free-tier limits entirely, run the all-in-one image (both roles in
  one process, `CARGO_FEATURES=native-pet`) on an always-on host with ≥1 GB RAM —
  Oracle Cloud Always Free (2 Arm cores / 12 GB) or Northflank's sandbox — using
  `--build-arg CARGO_FEATURES=native-pet` plus `PET_MODEL_URL`. In that mode the
  API finds a local engine at startup and never calls the replicas.
* **Never** commit service-account keys or Supabase service-role keys — they
  belong in the host's environment variables only.

---

## 12. Known limitations & blockers

Honest status of this project — please read:

1. **Native PET inference needs the actual weights for end-to-end validation.**
   The Awiros SafeTensors checkpoint is not stored in Git; add it at
   `backend/countModel/PET_Finetuned.safetensors` and run the ignored native
   inference test described in §5. The Rust port loads the tensors directly
   and needs no Python/ONNX conversion.
2. **Count fidelity is not yet benchmarked against Awiros' reference.** The
   native Rust implementation uses the configurable letterboxed canvas
   (default 1024×768) and `PET_THRESHOLD`; compare counts on representative
   images before using it for operational decisions. This is a CPU implementation
   and model latency/memory use should also be measured on the deployment host.
3. **No automatic data migration.** Historical Firestore documents
   (`sos_requests`, `lost_person_reports`, `alerts`, `crowd_tiles`, …) are
   *not* copied into Supabase — the app now reads/writes only the new
   stores, so old records are invisible (and Firestore writes are denied by
   the new rules). If you need history, export it once with a small script
   and `INSERT` it; the schemas are in `backend/migrations/0001_init.sql`.
4. **Realtime became polling.** Firestore `snapshots()` streams were
   replaced by HTTP polls (5–10 s) via `pollStream`. Slightly higher
   latency and load than true push; no WebSockets in this version.
5. **iOS is not buildable from Windows.** The iOS Firebase entry in
   `dashboard/lib/config/firebase_options.dart` is still a placeholder
   (`YOUR_IOS_*`) and the `ios/` platform folder is absent. Web and Android are
   fully configured (real Firebase keys, `google-services.json` present); an iOS
   build needs a Mac (or cloud CI) plus real iOS keys from the Firebase console.
6. **PSU read filtering is client-side.** The old Firestore rules hid
   non-matching SOS types from PSU accounts; the backend list endpoint
   returns all SOS records to any authenticated caller (same as the old
   Java API) and the UI filters. Write paths are enforced server-side.
7. **`/api/routes/safe` is compatibility-only** — the Flutter app computes
   routes itself (OSRM + local tile avoidance). The endpoint preserves the
   old Java behaviour but is not used by the UI.
8. **Free-tier dependencies**: Supabase free tier, Open-Meteo (no key),
   FCM free quota. OpenWeatherMap is optional; every external integration
   degrades gracefully when unconfigured.
