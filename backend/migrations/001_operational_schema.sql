-- Crowdsy operational data belongs in Supabase/Postgres + PostGIS.
-- User profile/preferences and FCM device tokens stay in Firebase/Firestore.
create extension if not exists postgis;
create extension if not exists pgcrypto;

create table if not exists public.crowd_tiles (
    tile_id text primary key,
    geom geometry(Point, 4326) not null,
    center_lat double precision not null,
    center_lon double precision not null,
    user_count integer not null default 0 check (user_count >= 0),
    opencv_count integer not null default 0 check (opencv_count >= 0),
    density_level text not null default 'GREEN' check (density_level in ('GREEN','YELLOW','RED')),
    density_value double precision not null default 0 check (density_value >= 0),
    updated_at timestamptz not null default now()
);
create index if not exists crowd_tiles_geom_gix on public.crowd_tiles using gist (geom);

-- Only HMAC fingerprints (never Firebase UIDs or coordinates) are kept in this table.
-- Rows expire after the configured short presence window via the Rust cleanup task.
create table if not exists public.crowd_presence (
    subject_hash text primary key,
    tile_id text not null references public.crowd_tiles(tile_id) on delete cascade,
    seen_at timestamptz not null default now()
);
create index if not exists crowd_presence_seen_idx on public.crowd_presence(seen_at);

-- Update/pseudonymize one current location transactionally. A projected EPSG:3857
-- 100 m grid is used; only its center and aggregate survive this RPC.
create or replace function public.upsert_crowd_presence(p_subject_hash text, p_lat double precision, p_lon double precision)
returns public.crowd_tiles
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  projected geometry;
  ix bigint;
  iy bigint;
  new_tile text;
  old_tile text;
  center_point geometry;
  result public.crowd_tiles;
begin
  if p_lat < -85.05112878 or p_lat > 85.05112878 or p_lon < -180 or p_lon > 180 then
    raise exception 'coordinates out of supported range';
  end if;
  projected := st_transform(st_setsrid(st_makepoint(p_lon, p_lat), 4326), 3857);
  ix := floor(st_x(projected) / 100.0)::bigint;
  iy := floor(st_y(projected) / 100.0)::bigint;
  new_tile := ix::text || ':' || iy::text;
  center_point := st_transform(st_setsrid(st_makepoint((ix + 0.5) * 100.0, (iy + 0.5) * 100.0), 3857), 4326);

  select tile_id into old_tile from public.crowd_presence where subject_hash = p_subject_hash for update;
  if old_tile is null then
    insert into public.crowd_tiles(tile_id, geom, center_lat, center_lon, user_count)
    values (new_tile, center_point, st_y(center_point), st_x(center_point), 1)
    on conflict (tile_id) do update set user_count = public.crowd_tiles.user_count + 1, updated_at = now();
    insert into public.crowd_presence(subject_hash, tile_id) values (p_subject_hash, new_tile);
  elsif old_tile <> new_tile then
    update public.crowd_tiles
    set user_count = greatest(user_count - 1, 0),
        density_level = case when greatest(user_count - 1, 0) <= 30 then 'GREEN' when greatest(user_count - 1, 0) <= 70 then 'YELLOW' else 'RED' end,
        density_value = greatest(user_count - 1, 0) / 10000.0,
        updated_at = now()
    where tile_id = old_tile;
    insert into public.crowd_tiles(tile_id, geom, center_lat, center_lon, user_count)
    values (new_tile, center_point, st_y(center_point), st_x(center_point), 1)
    on conflict (tile_id) do update set user_count = public.crowd_tiles.user_count + 1, updated_at = now();
    update public.crowd_presence set tile_id = new_tile, seen_at = now() where subject_hash = p_subject_hash;
  else
    update public.crowd_presence set seen_at = now() where subject_hash = p_subject_hash;
  end if;

  update public.crowd_tiles
  set density_level = case when user_count <= 30 then 'GREEN' when user_count <= 70 then 'YELLOW' else 'RED' end,
      density_value = user_count / 10000.0,
      updated_at = now()
  where tile_id = new_tile
  returning * into result;

  insert into public.density_history(tile_id, user_count, density_value)
  values (new_tile, result.user_count, result.density_value);
  return result;
end;
$$;
revoke all on function public.upsert_crowd_presence(text, double precision, double precision) from public, anon, authenticated;
grant execute on function public.upsert_crowd_presence(text, double precision, double precision) to service_role;

create table if not exists public.density_history (
    id bigint generated always as identity primary key,
    tile_id text not null references public.crowd_tiles(tile_id) on delete cascade,
    user_count integer not null,
    density_value double precision not null,
    recorded_at timestamptz not null default now()
);
create index if not exists density_history_tile_time_idx on public.density_history(tile_id, recorded_at desc);

-- Called by the Rust retention job. Raw/pseudonymous presence and GPS samples are
-- deliberately short-lived; aggregate tile counts remain after expiration.
create or replace function public.purge_expired_crowd_presence(p_before timestamptz)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  changed integer;
begin
  with expired as (
    delete from public.crowd_presence where seen_at < p_before returning tile_id
  ), counts as (
    select tile_id, count(*)::integer as n from expired group by tile_id
  )
  update public.crowd_tiles t
  set user_count = greatest(t.user_count - counts.n, 0),
      density_level = case when greatest(t.user_count - counts.n, 0) <= 30 then 'GREEN' when greatest(t.user_count - counts.n, 0) <= 70 then 'YELLOW' else 'RED' end,
      density_value = greatest(t.user_count - counts.n, 0) / 10000.0,
      updated_at = now()
  from counts where t.tile_id = counts.tile_id;
  get diagnostics changed = row_count;
  return changed;
end;
$$;
revoke all on function public.purge_expired_crowd_presence(timestamptz) from public, anon, authenticated;
grant execute on function public.purge_expired_crowd_presence(timestamptz) to service_role;

create table if not exists public.sos_requests (
    id uuid primary key default gen_random_uuid(),
    user_id text not null,
    emergency_type text not null,
    geom geometry(Point, 4326) not null,
    lat double precision not null,
    lon double precision not null,
    city text not null default '',
    status text not null default 'NEW' check (status in ('NEW','ACKNOWLEDGED','IN_PROGRESS','RESOLVED','CANCELLED')),
    responder_id text,
    sms_status text not null default 'NOT_CONFIGURED',
    fcm_status text not null default 'PENDING',
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);
create index if not exists sos_requests_geom_gix on public.sos_requests using gist (geom);
create index if not exists sos_requests_city_status_idx on public.sos_requests(city, status, created_at desc);
create index if not exists sos_requests_owner_idx on public.sos_requests(user_id, created_at desc);

create table if not exists public.lost_person_reports (
    id uuid primary key default gen_random_uuid(),
    reporter_user_id text not null,
    name text not null,
    description text not null default '',
    image_path text,
    geom geometry(Point, 4326) not null,
    lat double precision not null,
    lon double precision not null,
    city text not null default '',
    status text not null default 'PENDING' check (status in ('PENDING','APPROVED','REJECTED','RESOLVED')),
    approved_by text,
    approved_at timestamptz,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);
create index if not exists lost_reports_geom_gix on public.lost_person_reports using gist (geom);
create index if not exists lost_reports_status_city_idx on public.lost_person_reports(status, city, created_at desc);

create table if not exists public.environment_observations (
    id bigint generated always as identity primary key,
    geom geometry(Point, 4326) not null,
    lat double precision not null,
    lon double precision not null,
    temperature double precision,
    humidity double precision,
    rainfall double precision,
    wind_speed double precision,
    weather_code integer,
    aqi integer,
    pm25 double precision,
    pm10 double precision,
    risk_level text not null,
    observed_at timestamptz not null default now()
);
create index if not exists environment_geom_gix on public.environment_observations using gist (geom);

create table if not exists public.ai_predictions (
    id bigint generated always as identity primary key,
    tile_id text not null references public.crowd_tiles(tile_id) on delete cascade,
    predicted_count double precision not null,
    model_name text not null,
    model_version text not null,
    prediction_for timestamptz not null,
    created_at timestamptz not null default now()
);

create table if not exists public.alert_broadcasts (
    id uuid primary key default gen_random_uuid(),
    title text not null,
    message text not null,
    target_city text not null,
    target_zone text,
    geom geometry(Point, 4326),
    radius_m integer not null default 5000 check (radius_m > 0),
    created_by text not null,
    created_at timestamptz not null default now()
);
create index if not exists alert_broadcasts_geom_gix on public.alert_broadcasts using gist (geom);

-- Project-private operational data: no direct client-role access. The Rust API
-- uses its server-only DB connection after verifying Firebase ID tokens/roles.
alter table public.crowd_tiles enable row level security;
alter table public.crowd_presence enable row level security;
alter table public.density_history enable row level security;
alter table public.sos_requests enable row level security;
alter table public.lost_person_reports enable row level security;
alter table public.environment_observations enable row level security;
alter table public.ai_predictions enable row level security;
alter table public.alert_broadcasts enable row level security;

-- Reports/images use service-side authenticated Storage access only. This avoids
-- making private/pending report images readable to arbitrary authenticated users.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('lost-person-images', 'lost-person-images', false, 5242880, array['image/jpeg','image/png','image/webp'])
on conflict (id) do update set public = false, file_size_limit = 5242880,
  allowed_mime_types = array['image/jpeg','image/png','image/webp'];
