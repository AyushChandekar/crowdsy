-- ============================================================================
-- CrowdNavia operational data schema (Supabase PostgreSQL + PostGIS)
-- All crowd-management / geospatial data lives here. User identity and
-- personal data stay in Firebase Firestore (not mirrored here).
-- RLS is enabled with no client-facing policies: only the Rust backend
-- (service role / DB credentials) accesses these tables.
-- ============================================================================

create extension if not exists postgis;
create extension if not exists pgcrypto; -- gen_random_uuid()

-- ---------------------------------------------------------------------------
-- Crowd tiles (100 m-style spatial cells keyed by geohash) + PostGIS point
-- ---------------------------------------------------------------------------
create table if not exists crowd_tiles (
    tile_id       text primary key,
    lat           double precision not null,
    lon           double precision not null,
    user_count    integer          not null default 0,
    opencv_count  integer          not null default 0,
    density_level text             not null default 'LOW',
    density_value double precision not null default 0,
    geom          geography(point, 4326),
    updated_at    timestamptz      not null default now()
);

create index if not exists idx_crowd_tiles_lat     on crowd_tiles (lat);
create index if not exists idx_crowd_tiles_lon     on crowd_tiles (lon);
create index if not exists idx_crowd_tiles_geom    on crowd_tiles using gist (geom);
create index if not exists idx_crowd_tiles_updated on crowd_tiles (updated_at desc);

-- Density history used by the prediction model
create table if not exists crowd_density_history (
    id            bigserial primary key,
    tile_id       text             not null,
    density_value double precision not null,
    user_count    integer          not null default 0,
    created_at    timestamptz      not null default now()
);

create index if not exists idx_density_history_tile
    on crowd_density_history (tile_id, created_at desc);

-- ---------------------------------------------------------------------------
-- Privacy-preserving user locations (GPS pings aggregated per tile)
-- ---------------------------------------------------------------------------
create table if not exists user_locations (
    user_id    text primary key,
    lat        double precision not null,
    lon        double precision not null,
    vx         double precision not null default 0,
    vy         double precision not null default 0,
    city       text,
    tile_id    text,
    geom       geography(point, 4326),
    updated_at timestamptz      not null default now()
);

create index if not exists idx_user_locations_tile on user_locations (tile_id);

-- ---------------------------------------------------------------------------
-- Crowd-surge alerts raised for individual users
-- ---------------------------------------------------------------------------
create table if not exists user_alerts (
    id                  uuid primary key default gen_random_uuid(),
    user_id             text not null,
    message             text not null,
    intensity           double precision not null default 0,
    suggested_direction text,
    created_at          timestamptz not null default now(),
    is_read             boolean not null default false
);

create index if not exists idx_user_alerts_user
    on user_alerts (user_id, is_read, created_at desc);

-- ---------------------------------------------------------------------------
-- SOS emergency requests
-- ---------------------------------------------------------------------------
create table if not exists sos_requests (
    sos_id          uuid primary key default gen_random_uuid(),
    user_id         text not null,
    emergency_type  text not null,
    lat             double precision not null,
    lon             double precision not null,
    city            text not null default '',
    status          text not null default 'ACTIVE',
    sms_status      text,
    whatsapp_status text,
    responder_id    text,
    created_at      timestamptz not null default now(),
    updated_at      timestamptz
);

create index if not exists idx_sos_city_status on sos_requests (city, status);
create index if not exists idx_sos_created     on sos_requests (created_at desc);

-- ---------------------------------------------------------------------------
-- Lost-person reports (images live in Supabase Storage; image_url may also
-- hold a base64 data URI when Storage is not configured)
-- ---------------------------------------------------------------------------
create table if not exists lost_person_reports (
    report_id         uuid primary key default gen_random_uuid(),
    reporter_user_id  text not null,
    reporter_name     text not null default '',
    name              text not null,
    description       text not null default '',
    image_url         text not null default '',
    lat               double precision not null,
    lon               double precision not null,
    city              text not null,
    status            text not null default 'PENDING',
    approved_at       timestamptz,
    created_at        timestamptz not null default now()
);

create index if not exists idx_lost_status_city on lost_person_reports (status, city);
create index if not exists idx_lost_created     on lost_person_reports (created_at desc);

-- ---------------------------------------------------------------------------
-- Admin alert broadcasts
-- ---------------------------------------------------------------------------
create table if not exists alerts (
    alert_id        uuid primary key default gen_random_uuid(),
    title           text not null,
    message         text not null,
    target_city     text not null default '',
    target_zone     text,
    lat             double precision,
    lon             double precision,
    created_by      text not null default '',
    created_by_name text not null default '',
    created_at      timestamptz not null default now()
);

create index if not exists idx_alerts_created on alerts (created_at desc);
create index if not exists idx_alerts_city    on alerts (target_city);

-- ---------------------------------------------------------------------------
-- Environmental observations (weather / AQI snapshots for a location)
-- ---------------------------------------------------------------------------
create table if not exists environmental_observations (
    id          bigserial primary key,
    lat         double precision not null,
    lon         double precision not null,
    temperature double precision,
    humidity    double precision,
    rainfall    double precision,
    aqi         double precision,
    uv_index    double precision,
    city        text,
    risk_score  double precision,
    observed_at timestamptz not null default now()
);

create index if not exists idx_env_observed on environmental_observations (observed_at desc);

-- ---------------------------------------------------------------------------
-- AI congestion / bottleneck predictions (5-minute cadence)
-- ---------------------------------------------------------------------------
create table if not exists crowd_predictions (
    id                bigserial primary key,
    tile_id           text not null,
    current_density   double precision not null,
    predicted_density double precision not null,
    model_used        text not null,
    prediction_time   timestamptz not null default now()
);

create index if not exists idx_predictions_tile on crowd_predictions (tile_id, prediction_time desc);

-- ---------------------------------------------------------------------------
-- Lock everything down: RLS on, no policies (service-role backend only)
-- ---------------------------------------------------------------------------
alter table crowd_tiles                 enable row level security;
alter table crowd_density_history       enable row level security;
alter table user_locations              enable row level security;
alter table user_alerts                 enable row level security;
alter table sos_requests                enable row level security;
alter table lost_person_reports         enable row level security;
alter table alerts                      enable row level security;
alter table environmental_observations  enable row level security;
alter table crowd_predictions           enable row level security;
