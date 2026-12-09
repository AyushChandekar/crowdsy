# Crowdsy — migration status and local development

> **Migration status: incomplete / not production-ready.** The existing Flutter client is preserved. The previous Java API and Python service have been removed and a Rust backend, setup scripts, and a Supabase schema foundation are present, but this checkout does **not** yet contain a feature-equivalent, integrated Rust replacement. In particular, the Rust API currently uses process-local state and does not yet use the Supabase schema, Firebase token verification, FCM, or the PET/ONNX model. Do not use it for real users or operational emergency response. The remaining work and source-code audit are listed below; this status is intentional rather than hiding blockers.

## Architecture target

- **Flutter** (`dashboard/`): preserve the existing Android and Web screens, navigation, Firebase Authentication, and OpenStreetMap Flutter map. iOS Firebase options exist, but there is no checked-in iOS runner in this repository, so iOS support has not been verified.
- **Rust API** (`backend/`): the only backend implementation/runtime language. It listens on port 8080 and contains the former API/ML route surface. Do not add Java, Python, or a second service.
- **Firebase**: Authentication and Firestore for user profile/preferences and per-user data only. FCM is retained as a delivery channel; server-side notification decisions belong in Rust. Firebase should not be the operational crowd database.
- **Supabase/Postgres/PostGIS**: target for shared crowd tiles, anonymized current-location aggregates, SOS, lost-person reports, observations, alerts, and predictions. The initial DDL is in `backend/migrations/001_operational_schema.sql`; it has not yet been wired to the current Rust handlers or exercised against a Supabase project.
- **Supabase Storage**: private `lost-person-images` bucket declared in that migration. Rust should issue privileged uploads/download links after checking Firebase identity and report permissions. Do not make pending reports public.
- **Maps/routing**: Flutter's current map uses OpenStreetMap tiles. Its route service currently calls the public OSRM foot endpoint directly and adds a single avoidance waypoint for nearby dangerous tiles. That behavior is not yet moved into Rust.

No services are deployed by this repository workflow. There is no Render configuration or deployment action.

## Repository audit (source of truth)

There is **no project report** in the checkout, and no model/checkpoint files (`.onnx`, `.pth`, `.pt`, `.h5`) were found. `firebase/firebase.json` points at a `firebase/functions` directory that is absent. The checked-in Firebase files are rules/configuration, not Cloud Functions source.

What the code actually did before the Rust migration:

| Feature | Existing implementation found | Migration state / destination |
|---|---|---|
| Identity and roles | Flutter uses Firebase Auth; profile/role/city/service verification data is in Firestore `users`. The Java API validated Firebase ID tokens. Roles are read from a Firestore profile by Flutter, not guaranteed to be Firebase custom claims. | Keep Auth and personal profiles in Firebase. Rust JWT verification and server-side role/profile authorization still need implementing. A role header or client-provided role is not trusted. |
| Crowd/location | `dashboard/lib/services/location_service.dart` writes raw current coordinates to Firestore `user_locations/{uid}` and tracks users in `crowd_tiles`. It currently samples every **30 seconds**, not 10. Its `lat*100`/`lon*100` rounding is about 1.1 km at the equator, not a 100 m square. Java also maintained crowd tiles. | Target PostGIS aggregate is described in the migration SQL, including short-lived pseudonymous presence. Flutter is not yet switched to this API. Do not assume the SQL is active. The requirement's 10-second interval and true 100 m grid need an explicit product decision/migration. |
| Density | UI understands `GREEN/LOW`, `YELLOW/MEDIUM`, and `RED/HIGH`. Java/Python configuration instead used density values 0.5 and 2 persons/m². No source code implementing user-count bands 0–30, 31–70, >70 was found. | The migration SQL currently models those requested count bands. This is a deliberate schema baseline, not verified parity with historic production data. |
| PET / image crowd count | No PET model code or weights are present. The old Python service had LSTM/ARIMA prediction, an OpenCV detector, and a separate routing engine; no trainable model artifacts were checked in. | **Blocked:** PET cannot be converted faithfully without its source architecture, checkpoint/weights, preprocessing, label/output semantics, and license. Do not substitute the rolling-average predictor or an unrelated detector. ONNX Runtime inference is not implemented. |
| Prediction cadence | The repository had history-based ML endpoints; no scheduler enforcing a 5-minute cadence was found. | Rust scheduler and model-backed prediction persistence are not implemented. |
| Routes | Flutter `RouteService` uses OSRM road/foot routes, falls back to a straight line, and adds one via point in safest mode. Java also exposed a safe-route API; Python had a grid/A* engine. | UI routing remains unchanged; the Rust endpoint does not yet reproduce OSRM/Flutter or A* behavior. |
| SOS | Flutter screens primarily use Firestore `sos_requests`; Java API also had SOS CRUD, SMS/WhatsApp integration hooks, and stats. | Supabase table exists only as DDL. Rust persistence, ownership/city authorization, FCM, and delivery providers are not wired. |
| Lost persons | Flutter uses Firestore reports and Firebase Storage; Java had report CRUD/admin review. Storage rules permit authenticated image uploads. | Supabase table/private bucket are declared; image upload, signed URLs, radius-based broadcasting, Rust review workflow, and UI integration are not implemented. No evidence of the stated 5 km behavior was found in the checked-in workflow. |
| Environment | Flutter `WeatherService` fetches Open-Meteo weather and AQI directly. Java also had a weather service. | Flutter remains as-is. Rust aggregation/cache/alerts and parity endpoint are not implemented. |
| Push / realtime | Flutter registers FCM tokens in Firestore and subscribes to client-selected topics. Screens use Firestore snapshots for operational updates. | FCM is a client-side delivery setup today; server-side event workflows and replacing operational Firestore streams with Supabase realtime/API are unfinished. |
| Storage/security | Firestore and Firebase Storage rules are in `firebase/`. Existing rules explicitly include operational collections. | Rules have not yet been migrated/reviewed to the target split. Supabase operational tables enable RLS with no client policies; access must go through an authenticated Rust API. |

The Flutter UI directory has not been edited in this migration turn. That preserves its appearance but means screens still use Firestore directly for operational data; the target Firebase/Supabase split is not complete.

## Prerequisites (Windows 11)

- Git for Windows.
- Rust stable via [rustup](https://rustup.rs/) with the MSVC toolchain and Visual Studio Build Tools C++ workload.
- Flutter SDK matching `dashboard/pubspec.yaml` (`Dart ^3.10.7`), Android Studio/Android SDK for Android, and Chrome for Web.
- A Firebase project with Authentication enabled and the appropriate Flutter platform config. The checked-in Android Firebase file and web options are project configuration, not a substitute for setting up/verifying every platform. Never commit service-account JSON.
- A Supabase project with PostGIS enabled and database access configured. Use a server-only database URL/key for Rust; never place a Supabase service-role key in Flutter.
- `psql` or the Supabase SQL Editor for the initial schema. No database setup is automated or run by the scripts.

## Environment configuration

From PowerShell at the repository root:

```powershell
Copy-Item backend/.env.example backend/.env
notepad backend/.env
```

Populate `SUPABASE_URL`, `SUPABASE_DB_URL`, and `SUPABASE_SERVICE_ROLE_KEY` only in the ignored local `.env` when needed. `FIREBASE_PROJECT_ID` is the Firebase project identifier. `FIREBASE_SERVICE_ACCOUNT_FILE` is reserved for server-side FCM; the referenced key file must stay outside Git. `PET_ONNX_PATH` is a future model path and does not activate inference in the current Rust code. Configure CORS to only the local frontend origins during development and trusted origins in production.

The `.env` file is not currently consumed for Supabase/Firebase integration; these variables document the intended integration contract until the incomplete Rust wiring is finished. Never commit `.env`, service-account JSON, database passwords, access tokens, API secrets, or model weights.

## Database and Storage setup

1. In Supabase, enable the PostGIS extension.
2. Review and apply `backend/migrations/001_operational_schema.sql` using the Supabase SQL Editor or a trusted `psql` session. This creates operational tables, spatial indexes, a 100 m projected-grid presence RPC, RLS with no direct client grants, and a private image bucket.
3. Verify table/RLS/bucket setup in Supabase before connecting an API. The current API does **not** connect to these objects yet. No users, operational data, or images are copied automatically.
4. Do not issue the service-role key to Flutter or enable broad Storage/SQL policies. After the Rust API is implemented, add narrow server-side checks and decide whether users should upload through a Rust multipart endpoint or receive short-lived signed URLs.
5. The migration is intended to be rerunnable, but always test it on a disposable Supabase project first. PostGIS availability and the `storage.buckets` system table depend on Supabase project setup.

## Model placement and conversion blocker

Place model files under `backend/models/` only after supplying the original PET architecture, trained checkpoint/weights, normalization and resize/crop pipeline, expected input/output tensor names/shapes, and redistribution rights. Keep those files out of Git; `backend/models/` is ignored.

- **If you have a PET `.safetensors` checkpoint:** put it at `backend/models/pet.safetensors` (or similar). This location is gitignored and is the expected local drop-in path (`PET_MODEL_PATH` in `backend/.env.example`). **This does not enable crowd counting by itself.** The Rust backend currently has no PET inference runtime/wiring, and there is no Flutter image-count screen calling it. A `.safetensors` file is a weights format (typically PyTorch/Hugging Face), not a runnable inference bundle.
- **To actually use it for the crowd/image count feature:** you still need (1) the matching PET model architecture/code, (2) the exact preprocessing and output-decoding contract used during training, (3) a verified export to ONNX (or another runtime the Rust backend actually loads), and (4) backend inference code plus a Flutter/UI or API flow that submits an image and displays the count. Until then, `/api/crowd/estimate` and `/ml/predict` intentionally return `501 Not Implemented`.

Export the *same trained weights and preprocessing* to ONNX, validate outputs against a reference dataset, and record the SHA-256 and opset. The current repo contains no PET weights to convert, and this code does not provide an ONNX exporter or runtime adapter. No dummy model/predictions are enabled.

CPU-only inference should be the baseline on the i5/32 GB system; the RTX 3050 is optional and must not become a runtime requirement. The 200 MB model, if supplied, should be loaded once, use bounded intra-op threads, and process bounded batches. ONNX operator support/provider compatibility cannot be assessed until the actual model is available.

## Local run commands

The scripts are convenience launchers and do not deploy anything. They create `backend/.env` from the example if it is missing. Since Rust integration is incomplete, a healthy process does not imply that Supabase/Firebase/model features are ready.

**Combined one-command workflow** (opens separate PowerShell windows):

```powershell
.\scripts\dev.ps1
```

**Backend only:**

```powershell
.\scripts\run-backend.ps1
# or: cd backend; cargo run
```

**Flutter Web only:**

```powershell
.\scripts\run-web.ps1
# or: cd dashboard; flutter pub get; flutter run -d chrome --web-port=5000
```

**Android/mobile:**

```powershell
.\scripts\run-mobile.ps1
# or: cd dashboard; flutter pub get; flutter devices; flutter run -d <device-id>
```

The Android emulator may require its usual network mapping to reach a host service; do not hardcode `localhost` from a physical mobile device. The current UI's API service defaults to `http://localhost:8080`, and the broader direct-Firestore screens have not been migrated to use the Rust URL yet.

## Tests and verification

```powershell
cd backend
cargo fmt --check
cargo test
cargo clippy --all-targets -- -D warnings
cd ..\dashboard
flutter analyze
flutter test
```

The Rust source includes small geohash/density unit tests, but no integration, PostGIS migration, auth, FCM, ONNX, storage, or end-to-end critical-workflow tests exist yet. This environment did not have `cargo` installed, so Rust compilation/tests were not run during this change. Test migrations on a disposable Supabase project and never describe the application as feature-complete until the missing integration and workflow tests pass.

## Troubleshooting

- **`cargo` not found:** install Rust with rustup, restart PowerShell, then run `rustup toolchain install stable` and `rustup default stable`.
- **Flutter/Chrome unavailable:** run `flutter doctor -v`; install Chrome and the platform-specific SDKs.
- **Firebase login/profile works but API fails:** the Rust service's Firebase ID-token verifier and role/profile checks have not yet been wired. Do not work around this by trusting a client role header.
- **Supabase connection fails:** verify project URL, database password/connection string, SSL mode, network access, PostGIS extension, and migration status. Never paste secrets into issue trackers or logs.
- **No image estimates:** expected until original PET weights and a verified Rust ONNX Runtime adapter are supplied.
- **No heatmap/realtime on the Rust API:** migration from Firestore snapshots is not complete; current Flutter screens still read Firestore.
- **CORS:** set the exact local origins in backend configuration once the Rust CORS wiring is connected.

## GitHub workflow

Use the current Arena branch, review `git diff` and run all available tests before pushing. Do not commit `.env`, Firebase service-account credentials, Supabase keys/passwords, model weights, or generated build outputs. Keep changes on the current branch and open a pull request from that branch when requested. This repository includes no CI guarantee for Rust/Flutter; add CI checks before relying on them.

## Future Render deployment (documentation only; do not deploy now)

When local migration and tests are complete, use a Render **private** service or another trusted backend host; set `HOST=0.0.0.0`, a platform-provided port, `SUPABASE_DB_URL`, `SUPABASE_URL`, server-only Firebase/FCM credentials, and restrictive CORS through the host's secret manager. Build the Rust binary with `cargo build --release`; do not package Flutter secrets, service-account files, or PET weights in a public image. Add health/readiness checks, migrations as a controlled pre-deploy step, rate limits, retention/cleanup jobs, audit logs, backups, and alert delivery tests before production. Keep the Supabase database private where possible, use least-privilege service access, and verify Firebase roles on every protected API request. No Render service has been created or deployed by this repository change.
