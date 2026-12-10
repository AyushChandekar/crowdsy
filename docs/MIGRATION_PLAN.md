# Crowdsy Migration Plan — Java/Python/Firebase → Unified Rust Backend

> **Status: implemented.** The Java API, the Python ML service and the
> Firebase Functions reference have been removed; `backend/` is now the
> single Rust service, the Flutter app talks to it over HTTP, and Firestore
> is reduced to identity/social data (see the root `README.md`,
> especially “Known limitations & blockers”). This document is kept as the
> feature-by-feature audit record behind that work.

This document maps every feature found in the repository to its new Rust
implementation and data destination. It was produced by auditing the actual
code in `api/` (Spring Boot), `backend/` (Python FastAPI + PET/PyTorch),
`dashboard/` (Flutter), and `firebase/` (rules) before any edits.

## 1. Audit summary — what actually exists today

| Component | Status in repo |
|---|---|
| `dashboard/` Flutter app | Single client for **all** roles (citizen / admin / publicService). Talks to Firebase Auth + Firestore **directly**, to the Java API (`:8080/api`) for a subset of calls, and to the Python ML service (`:8000/ml`) for image-based crowd estimation. |
| `api/` Spring Boot (Java 21, Maven) | REST endpoints for location updates, heatmap tiles, SOS, lost-person, admin alert broadcast, environment status, safe route. All state in Firestore. Integrates Twilio (SMS/WhatsApp), OpenWeatherMap, FCM. |
| `backend/` Python (FastAPI) | Only two live endpoints: `POST /ml/estimate` (PET crowd counting) and `POST /ml/analyze-movement` (crowd-surge math). |
| Firebase Cloud Functions | **Not present.** `firebase.json` references a `functions/` source directory that does not exist in the repo. All business logic lives in the Java/Python services or in the Flutter client. |
| PET model weights | **Not committed** (git-ignored: `backend/src/crowdsy/ml/pet/*.safetensors`). The model *definition* (VGG16-BN backbone + quadtree point-query transformer) is committed. |
| Project report | No report document is present in the repository; the code was treated as the source of truth. |

### Gaps found in the current system (documented, not invented)

1. `POST /ml/predict` and `POST /ml/route` were called by the Java `MLService`
   but **never implemented** in the Python service (FastAPI returned 404 and the
   Java layer returned `model_used="unavailable"` / a straight-line fallback).
   Crowd-density prediction and server-side routing were therefore non-functional.
2. The Java admin endpoints read the caller role from a Firebase Auth **custom
   claim** (`role`), but no code ever sets that claim — roles are stored in the
   Firestore `users` document. Admin endpoints consequently always rejected.
3. FCM topics sent by the server (`city_pune`, `psu_pune`, `user_<uid>`) did not
   match what the client subscribes to (`city_Pune`, `role_<role>`,
   `all_users`), and the client never called `subscribeDefaults` at all.
4. Density classification in the current code computes persons/m² against
   0.5/2.0 thresholds over a 10 000 m² tile, which classifies every realistic
   crowd as GREEN. The requested low/medium/high thresholds (0–30 / 31–70 / >70
   users) do not appear anywhere in the repository; they are adopted here as the
   classification rules, driven by the counted crowd (GPS + image counts).
5. GPS push interval in code is **5 s** (`location_tracking_service.dart`),
   not 10 s. The repository is the source of truth, so the interval is left
   untouched (server accepts any interval ≥ 1 s).
6. Lost-person images are stored as base64 data URIs inside the Firestore
   document (Firebase Storage rules exist but are unused by the app).
7. A "5 km broadcast radius" for lost-person reports is **not implemented**
   anywhere; approved reports are broadcast to the whole city via FCM topic.

## 2. Target architecture

```
┌───────────────────────────────┐
│  Flutter app (dashboard/)     │  screens / navigation / roles unchanged
│  Android · iOS · Web          │
└───────┬───────────┬───────────┘
        │ Firebase  │ REST (Bearer = Firebase ID token)
        │ SDK       ▼
        │   ┌───────────────────────────────┐
        │   │  Rust backend  (backend/)     │  axum · all business logic
        │   │  :8080  /api/**               │  PET SafeTensors inference (Rust CPU)
        │   └────┬───────────────┬──────────┘
        │        │               │
        ▼        ▼               ▼
 Firebase     Supabase        External
 Auth +       PostgreSQL      FCM (push), Twilio (SMS/WhatsApp),
 Firestore    + PostGIS       OpenWeatherMap / Open-Meteo, OSRM (client)
 (identity,   + Storage       (routing stays client-side as today)
 personal     (operational
  data)        data)
```

* **Firebase** — Authentication (ID tokens verified in Rust), Firestore for
  user accounts/profiles/preferences, chats, call requests (genuinely
  user-specific data), FCM for push delivery.
* **Supabase** — operational & geospatial data (crowd tiles + density history,
  user locations, SOS requests, lost-person reports, alerts, user surge alerts,
  environmental observations, AI predictions) with PostGIS, plus Supabase
  Storage for lost-person images/attachments.
* **Rust** — every API, business rule, geospatial computation, scheduled job,
  notification workflow and ML inference. No Java, no Python at runtime.

## 3. Feature → Rust implementation → data destination

| # | Feature (as it exists today) | Old home | New home |
|---|---|---|---|
| 1 | GPS location updates (velocity, tile recomputation) — `POST /api/location/update` | Java `LocationService` → Firestore | Rust `routes/location.rs` → Supabase `user_locations` + `crowd_tiles` |
| 2 | 100 m×100 m style spatial tiling via geohash precision 6, neighbour lookup | Java `GeohashService` (port) | Rust `services/geohash.rs` (identical algorithm, unit-tested) |
| 3 | Crowd density aggregation `D=(N_gps+C_image)/A`, tile upsert, density history | Java `LocationService` + Firestore `crowd_tiles/density_history` | Rust → Supabase `crowd_tiles` + `crowd_density_history` (PostGIS `geography` column) |
| 4 | Low/medium/high classification (0–30 / 31–70 / >70 users) | *(stated thresholds; repo used unusable persons/m² thresholds)* | Rust `classify_density_count()`; `densityLevel` ∈ `LOW|MEDIUM|HIGH` (UI already maps these to green/yellow/red) |
| 5 | Heatmap / tiles in bounds — `GET /api/crowd/heatmap`, `GET /api/location/tiles` | Java → Firestore | Rust → Supabase, PostGIS `ST_Intersects` envelope query |
| 6 | PET image-based crowd counting — `POST /ml/estimate` | Python + PyTorch + OpenCV | Rust `services/pet.rs` + `services/pet_native.rs` — Candle CPU inference loads the Awiros SafeTensors state dict directly; preprocessing and PET architecture are native Rust. Response shape unchanged (`personCount`, `densityValue`, `densityLevel`, `points`) |
| 7 | Crowd-surge movement analysis + user alerts — `POST /ml/analyze-movement`, `user_alerts` | Python math + Java write to Firestore | Rust `services/movement.rs` (same dot-product algorithm/threshold=5) → Supabase `user_alerts`; read/dismiss via `/api/user-alerts` |
| 8 | Congestion/bottleneck prediction (5-minute interval) — `GET /api/crowd/predict/{tileId}` | Java → Python (**endpoint never existed**) | Rust `services/prediction.rs` — Holt linear-trend forecast over stored density history; background task every `PREDICTION_INTERVAL_MINUTES` (default 5); results in Supabase `crowd_predictions`. Honest label `model_used="holt-linear"` (the old LSTM/ARIMA path was never implemented) |
| 9 | Route recommendations Nearest/Safest (distance, density, environment) | Flutter `RouteService` (OSRM public API + density-avoiding via-points) | **Unchanged** — client-side OSRM algorithm preserved. Server keeps compatible `GET /api/routes/safe` (same response shape; port of the Flutter safest-route via-point logic for API users) |
| 10 | One-tap SOS create (SMS/WhatsApp to emergency contacts via Twilio, FCM to responders) | Flutter wrote Firestore directly; Java `SOSService` (unused by app) | Rust `routes/sos.rs` → Supabase `sos_requests`; Twilio (optional, env-configured) + FCM to `role_publicService` topic |
| 11 | SOS list / status updates (admin + verified PSU service-type match) | Firestore + client-side filtering | Rust `GET /api/sos`, `PUT /api/sos/{id}/status` with server-side role/ownership checks mirroring the old Firestore rules |
| 12 | SOS statistics | Java `AdminController` (broken role check) | Rust `GET /api/sos/stats` (role-gated; counts `NEW`+`ACTIVE` as active — see §5) |
| 13 | Lost-person report create + image | Flutter → Firestore (base64) | Rust `POST /api/lost-person/create` (multipart) → Supabase `lost_person_reports` + **Supabase Storage** `lost-person-images` bucket (base64 fallback if storage not configured) |
| 14 | Lost-person list / single fetch | Java + Flutter (Firestore) | Rust `GET /api/lost-person/list`, `GET /api/lost-persons`, `GET /api/lost-person/{id}` → Supabase |
| 15 | Admin pending/approve/reject + broadcast to city | Java `LostPersonService` (broken role check) | Rust (admin-only) → Supabase + FCM `city_<city>` topic + direct-token notice to reporter |
| 16 | Alert broadcast create/edit/delete + city push | Flutter → Firestore (no push); Java broadcast (unused) | Rust `POST/PUT/DELETE /api/alerts` (admin or owner) → Supabase `alerts` + FCM `city_<city>` topic |
| 17 | Environmental monitoring (weather + AQI + risk score) | Java OpenWeatherMap (unused by app) + Flutter Open-Meteo (used) | Rust `GET /api/environment/status` → OpenWeatherMap when `OPENWEATHER_API_KEY` set, otherwise the app's existing free Open-Meteo source; AQI/UV via Open-Meteo; observation persisted to Supabase `environmental_observations` |
| 18 | Real-time updates | Firestore snapshots | Polling streams over the REST API (5 s default) — same widgets/StreamBuilder UI, data source swapped |
| 19 | Push notifications (FCM) | Java FCM (topic mismatch, never delivered) | Rust `services/notification.rs` (FCM HTTP v1). Client now subscribes to `all_users` / `city_<city>` / `role_<role>` as originally designed; reporter notices go to the user's stored FCM token |
| 20 | Roles/permissions (citizen, admin, publicService) | Firestore rules + broken Java claim check | Rust verifies Firebase ID tokens (RS256, Google certs, project aud/iss) and enforces roles read from Firestore `users/{uid}` server-side |
| 21 | User profiles, preferences, chats, call requests | Firestore | **Unchanged** — stays in Firestore (personal data), rules kept |
| 22 | Seed admin script | `seed_admin.js` (hard-coded path into removed `api/`) | Kept; path now env-driven (`FIREBASE_SERVICE_ACCOUNT_KEY`) |
| 23 | Firebase Hosting of Flutter web build | `firebase/firebase.json` | Unchanged |

### Data-destination matrix

| Firestore (unchanged) | Supabase Postgres/PostGIS (new) | Supabase Storage (new) |
|---|---|---|
| `users` (profiles, roles, FCM tokens, contacts) | `crowd_tiles`, `crowd_density_history` | `lost-person-images` (report photos) |
| `chats` + `messages` | `user_locations` | |
| `call_requests` | `user_alerts` | |
| | `sos_requests` | |
| | `lost_person_reports` | |
| | `alerts` (broadcasts) | |
| | `environmental_observations` | |
| | `crowd_predictions` | |

## 4. API contract (Rust, `:8080`)

All `/api/**` routes require `Authorization: Bearer <Firebase ID token>`.
`GET /health` is public. JSON uses the same camelCase field names the Flutter
models already parse (`CrowdTile.fromJson`, `SOSRequest.fromJson`, …).

```
GET    /health
POST   /api/location/update              GET  /api/location/tiles
GET    /api/location/users
GET    /api/crowd/heatmap                GET  /api/crowd/predict/{tileId}
POST   /api/crowd/estimate               (multipart file; native PET SafeTensors)
GET    /api/routes/safe
POST   /api/sos/create                   GET  /api/sos?city=&status=
GET    /api/sos/stats                    PUT  /api/sos/{id}/status
POST   /api/lost-person/create           (multipart; optional image)
GET    /api/lost-person/list?city=       GET  /api/lost-person/{id}
GET    /api/lost-persons?status=&city=   GET    /api/lost-persons/pending
PUT    /api/lost-persons/{id}/approve    PUT    /api/lost-persons/{id}/reject
DELETE /api/lost-persons/{id}
GET    /api/alerts                       POST   /api/alerts
PUT    /api/alerts/{id}                  DELETE /api/alerts/{id}
GET    /api/user-alerts                  PUT    /api/user-alerts/{id}/dismiss
GET    /api/environment/status?lat=&lon=
── legacy aliases kept for compatibility with the old Java client ──
POST   /api/admin/lost-person/approve?reportId=
POST   /api/admin/lost-person/reject?reportId=
GET    /api/admin/lost-person/pending
POST   /api/admin/alerts/broadcast
GET    /api/admin/sos/stats
```

## 5. Security model

* **ID tokens**: RS256 verified against Google's securetoken certificates
  (cached, refreshed on unknown `kid`), `iss`/`aud` bound to
  `FIREBASE_PROJECT_ID`.
* **Roles** are read server-side from Firestore `users/{uid}`
  (`admin`, `publicService` + `verificationStatus=APPROVED`, `citizen`) —
  fixing the broken custom-claim check.
* **Ownership**: `userId`/`reporterUserId`/`createdBy` are taken from the
  token, never trusted from the request body.
* **Supabase**: RLS enabled on every table with *no* client-facing policies —
  only the backend connects (service role / DB credentials kept in `.env`).
  Storage bucket is written only by the backend (service role).
* **Firestore rules** were tightened: the collections that moved to Supabase
  are now denied to clients; `users`, `chats`, `call_requests` keep their
  previous rules.
* Credentials are never committed: `.env.example` files carry placeholders only.

## 6. Known deltas & deliberate decisions

| Topic | Decision |
|---|---|
| Density labels | Server emits `LOW/MEDIUM/HIGH` (0–30/31–70/>70 users). The UI already renders both label sets; `route_service.dart`'s dangerous-tile check was extended to include `MEDIUM` so behaviour matches the old `YELLOW`. |
| Prediction model | Holt linear trend (pure Rust, real computation) replaces an endpoint that never worked. Clearly labelled; swap-in point is `services/prediction.rs`. |
| Notification topics | Server now publishes to the topics the client actually subscribes to, and the client subscribes on login (`AuthProvider`) — the original design intent. |
| SOS stats "active" | Counts `NEW` and `ACTIVE` (the app creates `NEW`; the old Java code only counted `ACTIVE`). |
| GPS interval | Left at the repository's 5 s. |
| PET inference | Fixed input canvas (default 1024×768, letterboxed) to match PET's query-grid layout. SafeTensors weights are loaded directly by the native Rust Candle implementation; there is no ONNX export step. Threshold stays a runtime input. |
| OSRM / Open-Meteo | Remain client-side exactly as today (free, no key). |
| Twilio | Optional — same as Java (disabled without credentials). |

## 7. Removal checklist (after migration is verified)

- [x] `api/` — Java sources, `pom.xml`, resources (functionality ported).
- [x] `backend/` Python service — replaced by the Rust crate in the same
      directory; PET inference is implemented in Rust and loads SafeTensors
      weights directly, with no Python export or runtime dependency. The
      Python reference under `tools/pet_export/` is retained for comparison.
- [x] `firebase/storage.rules` + storage section of `firebase.json`
      (file storage now lives in Supabase Storage).
- [x] Dangling `functions` section of `firebase.json` (no functions exist).
- [x] Duplicate `README.md` files (`backend/README.md`, `dashboard/README.md`)
      — consolidated into the single root `README.md`.
- [x] `firebase/firestore.rules` — operational collections removed.
