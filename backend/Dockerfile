# Multi-stage build for the Crowdsy Rust backend (axum + sqlx + Candle PET).
# Self-contained image so it can run on Leapcell (or any Docker host: Render,
# Fly.io, Cloud Run, a VPS).
#
# Build:  docker build -t crowdsy-backend ./backend
# Run:    docker run --rm -p 8080:8080 --env-file backend/.env crowdsy-backend

# ─────────────────────────────────────────────────────────────────────────────
# Stage 1 — build
# ─────────────────────────────────────────────────────────────────────────────
# Full (non-slim) image: Candle/ring need a C toolchain (gcc, cc).
FROM rust:1-bookworm AS builder

WORKDIR /build

COPY Cargo.toml Cargo.lock ./

# src + migrations. NOTE: sqlx::migrate!("./migrations") embeds the SQL at
# COMPILE time, so the migrations folder must be present here — not at runtime.
COPY src ./src
COPY migrations ./migrations

# --locked keeps the build reproducible with the committed Cargo.lock.
RUN cargo build --release --locked

# ─────────────────────────────────────────────────────────────────────────────
# Stage 2 — runtime
# ─────────────────────────────────────────────────────────────────────────────
FROM debian:bookworm-slim AS runtime

# CA roots for every outbound HTTPS call (Firebase/Google, Supabase,
# OpenWeather, Twilio) + curl for the optional model/secret bootstrap.
# rustls is used, so no OpenSSL package is required.
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY --from=builder /build/target/release/crowdsy-backend /app/crowdsy-backend

# PET checkpoint. The 214 MB .safetensors file is gitignored, so when Leapcell
# builds from Git this folder only carries .gitkeep — the entrypoint then pulls
# it from PET_MODEL_URL at boot. When the file IS present in the build context
# (local build / committed via LFS) it gets baked in and no download happens.
COPY countModel ./countModel

ENV BIND_ADDR=0.0.0.0:8080 \
    PET_MODEL_PATH=/app/countModel/PET_Finetuned.safetensors \
    RUST_LOG=info,sqlx=warn,tower_http=info

# Bootstrap script:
#  1. Config reads FIREBASE_SERVICE_ACCOUNT_KEY as a FILE PATH, but hosts like
#     Leapcell only hand you env vars. If the value looks like raw JSON, persist
#     it to /tmp and repoint the app at that file.
#  2. If the PET checkpoint is absent and PET_MODEL_URL is set, download it to
#     /tmp (Leapcell's only writable dir) and point PET_MODEL_PATH at it.
RUN { \
        echo '#!/bin/sh'; \
        echo 'set -e'; \
        echo 'if [ -n "$FIREBASE_SERVICE_ACCOUNT_KEY" ] && [ ! -f "$FIREBASE_SERVICE_ACCOUNT_KEY" ]; then'; \
        echo '  printf "%s" "$FIREBASE_SERVICE_ACCOUNT_KEY" > /tmp/serviceAccountKey.json'; \
        echo '  export FIREBASE_SERVICE_ACCOUNT_KEY=/tmp/serviceAccountKey.json'; \
        echo 'fi'; \
        echo 'if [ ! -f "$PET_MODEL_PATH" ] && [ -n "$PET_MODEL_URL" ]; then'; \
        echo '  echo "Downloading PET checkpoint from PET_MODEL_URL...";'; \
        echo '  curl -fSL "$PET_MODEL_URL" -o /tmp/PET_Finetuned.safetensors'; \
        echo '  export PET_MODEL_PATH=/tmp/PET_Finetuned.safetensors'; \
        echo 'fi'; \
        echo 'exec /app/crowdsy-backend'; \
    } > /app/docker-entrypoint.sh \
    && chmod +x /app/docker-entrypoint.sh

EXPOSE 8080

# In the Leapcell dashboard set BIND_ADDR=0.0.0.0:$PORT if it assigns a port.
ENTRYPOINT ["/app/docker-entrypoint.sh"]
