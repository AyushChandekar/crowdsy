# Multi-stage build for the CrowdNavia Rust backend (axum + sqlx + Candle PET).
# Self-contained image so it can run on Render (or any Docker host: Fly.io,
# Cloud Run, a VPS).
#
# Build:  docker build -t crowdnavia-backend ./backend
# Free tier (no Candle — fits 512 MB RAM and needs no persistent disk):
#         docker build --build-arg CARGO_FEATURES=none -t crowdnavia-backend ./backend
# Run:    docker run --rm -p 8080:8080 --env-file backend/.env crowdnavia-backend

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

# Cargo features to compile in.
#   native-pet (default) — Candle PET crowd counting. Needs ~1 GB RAM at runtime
#                          plus the 214 MB SafeTensors checkpoint.
#   none                 — no Candle. Use this for RAM-capped free tiers (Render
#                          free = 512 MB); /api/crowd/estimate then returns 503.
ARG CARGO_FEATURES="native-pet"

# --locked keeps the build reproducible with the committed Cargo.lock.
RUN case "$CARGO_FEATURES" in \
        ""|none) cargo build --release --locked --no-default-features ;; \
        *)       cargo build --release --locked --no-default-features --features "$CARGO_FEATURES" ;; \
    esac

# ─────────────────────────────────────────────────────────────────────────────
# Stage 2 — runtime
# ─────────────────────────────────────────────────────────────────────────────
FROM debian:bookworm-slim AS runtime

# CA roots for every outbound HTTPS call (Firebase/Google, Supabase,
# OpenWeather) + curl for the optional model/secret bootstrap.
# rustls is used, so no OpenSSL package is required.
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY --from=builder /build/target/release/crowdnavia-backend /app/crowdnavia-backend

# PET checkpoint. The 214 MB .safetensors file is gitignored, so when the host
# builds from Git this folder only carries .gitkeep — the entrypoint then pulls
# it from PET_MODEL_URL at boot. When the file IS present in the build context
# (local build / committed via LFS) it gets baked in and no download happens.
COPY countModel ./countModel

ENV BIND_ADDR=0.0.0.0:8080 \
    PET_MODEL_PATH=/app/countModel/PET_Finetuned.safetensors \
    RUST_LOG=info,sqlx=warn,tower_http=info

# Bootstrap script:
#  0. PaaS hosts (Render, Cloud Run, Leapcell) publish the port as $PORT, but the
#     app's config reads BIND_ADDR — map one to the other.
#  1. Config reads FIREBASE_SERVICE_ACCOUNT_KEY as a FILE PATH, but such hosts
#     only hand you env vars. If the value looks like raw JSON, persist it to
#     /tmp and repoint the app at that file.
#  2. If the PET checkpoint is absent and PET_MODEL_URL is set, download it to
#     /tmp (the only writable dir on those hosts) and point PET_MODEL_PATH at it.
RUN { \
        echo '#!/bin/sh'; \
        echo 'set -e'; \
        echo 'if [ -n "$PORT" ]; then'; \
        echo '  export BIND_ADDR="0.0.0.0:$PORT"'; \
        echo 'fi'; \
        echo 'if [ -n "$FIREBASE_SERVICE_ACCOUNT_KEY" ] && [ ! -f "$FIREBASE_SERVICE_ACCOUNT_KEY" ]; then'; \
        echo '  printf "%s" "$FIREBASE_SERVICE_ACCOUNT_KEY" > /tmp/serviceAccountKey.json'; \
        echo '  export FIREBASE_SERVICE_ACCOUNT_KEY=/tmp/serviceAccountKey.json'; \
        echo 'fi'; \
        echo 'if [ ! -f "$PET_MODEL_PATH" ] && [ -n "$PET_MODEL_URL" ]; then'; \
        echo '  echo "Downloading PET checkpoint from PET_MODEL_URL...";'; \
        echo '  curl -fSL "$PET_MODEL_URL" -o /tmp/PET_Finetuned.safetensors'; \
        echo '  export PET_MODEL_PATH=/tmp/PET_Finetuned.safetensors'; \
        echo 'fi'; \
        echo 'exec /app/crowdnavia-backend'; \
    } > /app/docker-entrypoint.sh \
    && chmod +x /app/docker-entrypoint.sh

EXPOSE 8080

# BIND_ADDR follows $PORT when the host provides one; otherwise it stays
# 0.0.0.0:8080 (set above). Override BIND_ADDR on hosts that use neither.
ENTRYPOINT ["/app/docker-entrypoint.sh"]
