export const migrations: { name: string; sql: string }[] = [
  {
    name: "001_init",
    sql: `
create table flights (
  id bigserial primary key,
  ident text not null,
  flight_date date not null,
  fa_flight_id text unique,
  inbound_fa_flight_id text,
  state text not null default 'scheduled',
  next_poll_at timestamptz,
  archived boolean not null default false,
  replay boolean not null default false,
  alerted_delay_minutes integer not null default 0,
  predicted_delay_minutes integer,
  live_activity_start_sent_at timestamptz,
  created_at timestamptz not null default now()
);

create index flights_due_idx on flights (next_poll_at) where not archived;

create table flight_snapshots (
  id bigserial primary key,
  flight_id bigint not null references flights (id) on delete cascade,
  kind text not null check (kind in ('flight', 'inbound')),
  fetched_at timestamptz not null default now(),
  payload jsonb not null,
  normalized jsonb not null
);

create index flight_snapshots_latest_idx on flight_snapshots (flight_id, kind, fetched_at desc);

create table flight_events (
  id bigserial primary key,
  flight_id bigint not null references flights (id) on delete cascade,
  type text not null,
  old_value jsonb,
  new_value jsonb,
  alert boolean not null default false,
  pushed boolean not null default false,
  created_at timestamptz not null default now()
);

create index flight_events_flight_idx on flight_events (flight_id, created_at desc);

create table devices (
  id integer primary key default 1 check (id = 1),
  push_to_start_token text,
  device_token text,
  updated_at timestamptz not null default now()
);

create table live_activities (
  id bigserial primary key,
  flight_id bigint not null references flights (id) on delete cascade,
  activity_id text not null unique,
  push_token text,
  last_content_state jsonb,
  last_push_timestamp bigint not null default 0,
  started_at timestamptz not null default now(),
  ended_at timestamptz
);

create table api_usage (
  id bigserial primary key,
  endpoint text not null,
  status integer,
  cost_usd numeric(10, 4) not null default 0,
  called_at timestamptz not null default now()
);

create index api_usage_called_at_idx on api_usage (called_at);

create table notifications_sent (
  key text primary key,
  sent_at timestamptz not null default now()
);
`,
  },
  {
    name: "002_scheduler_lock",
    sql: `
create table scheduler_lock (
  id integer primary key default 1 check (id = 1),
  locked_until timestamptz not null default 'epoch'
);

insert into scheduler_lock (id) values (1);
`,
  },
  {
    name: "003_lookup_cache",
    sql: `
create table lookup_cache (
  fa_flight_id text primary key,
  payload jsonb not null,
  cached_at timestamptz not null default now()
);
`,
  },
  {
    name: "004_arrival_live_activity",
    sql: `
alter table flights add column live_activity_arrival_start_sent_at timestamptz;
`,
  },
  {
    name: "005_seats",
    sql: `
alter table flights add column seats text[] not null default '{}';
alter table flights add column boarding_group text;
`,
  },
  {
    name: "006_gate_status",
    sql: `
alter table flights add column airport_flight_id text;
alter table flights add column gate_status text;
alter table flights add column gate_status_at timestamptz;
`,
  },
  {
    name: "007_airport_gate",
    sql: `
alter table flights add column airport_gate text;
`,
  },
  {
    name: "008_arrival_data",
    sql: `
alter table flights add column checked_bags boolean;
alter table flights add column arrival_airport_flight_id text;
alter table flights add column arrival_belt text;
alter table flights add column arrival_exit text;
alter table flights add column baggage_delivering boolean not null default false;
alter table flights add column arrival_data_at timestamptz;
`,
  },
  {
    name: "009_schedule",
    sql: `
alter table flights add column schedule jsonb;
`,
  },
  {
    name: "010_stays",
    sql: `
create table stays (
  id bigserial primary key,
  name text not null,
  url text,
  provider text,
  address text,
  city text,
  country_code text,
  latitude double precision,
  longitude double precision,
  check_in date not null,
  check_out date not null,
  image bytea,
  image_type text,
  created_at timestamptz not null default now()
);
`,
  },
  {
    name: "011_stay_times",
    sql: `
alter table stays add column check_in_time text;
alter table stays add column check_out_time text;
`,
  },
  {
    name: "012_stay_notes",
    sql: `
alter table stays add column directions text;
alter table stays add column check_in_notes text;
`,
  },
  {
    name: "013_trips",
    sql: `
create table trips (
  id bigserial primary key,
  name text,
  start_date date not null,
  end_date date not null,
  auto boolean not null default false,
  deleted_at timestamptz,
  created_at timestamptz not null default now()
);

create table activities (
  id bigserial primary key,
  trip_id bigint not null references trips (id) on delete cascade,
  name text not null,
  url text,
  address text,
  city text,
  country_code text,
  latitude double precision,
  longitude double precision,
  time_zone text,
  activity_date date,
  start_time text,
  duration_minutes integer not null default 60,
  opening_hours jsonb not null default '[]',
  notes text,
  image bytea,
  image_type text,
  created_at timestamptz not null default now()
);

create index activities_trip_idx on activities (trip_id);
`,
  },
  {
    name: "014_trip_exclusions",
    sql: `
alter table trips add column excluded_flight_ids integer[] not null default '{}';
alter table trips add column excluded_stay_ids integer[] not null default '{}';
`,
  },
  {
    name: "015_trip_cover",
    sql: `
alter table trips add column emoji text;
alter table trips add column image bytea;
alter table trips add column image_type text;
`,
  },
  {
    name: "016_trip_shares",
    sql: `
create table trip_shares (
  id bigserial primary key,
  trip_id bigint not null references trips (id) on delete cascade,
  label text,
  token_hash text not null unique,
  device_token text,
  created_at timestamptz not null default now(),
  last_seen_at timestamptz,
  revoked_at timestamptz
);
`,
  },
  {
    name: "017_users",
    sql: `
create table users (
  id bigserial primary key,
  name text not null,
  token_hash text unique,
  created_at timestamptz not null default now()
);

insert into users (id, name) values (1, 'owner');
select setval('users_id_seq', 1);

alter table flights add column user_id bigint references users (id) on delete cascade;
alter table stays add column user_id bigint references users (id) on delete cascade;
alter table trips add column user_id bigint references users (id) on delete cascade;
update flights set user_id = 1;
update stays set user_id = 1;
update trips set user_id = 1;
alter table flights alter column user_id set not null;
alter table stays alter column user_id set not null;
alter table trips alter column user_id set not null;

alter table flights drop constraint flights_fa_flight_id_key;
create unique index flights_user_fa_flight_idx on flights (user_id, fa_flight_id);

alter table devices drop constraint devices_id_check;
alter table devices alter column id drop default;
alter table devices rename column id to user_id;
alter table devices add foreign key (user_id) references users (id) on delete cascade;
`,
  },
  {
    name: "018_resolution_cache",
    sql: `
create table resolution_cache (
  ident text not null,
  flight_date date not null,
  flights jsonb not null,
  cached_at timestamptz not null default now(),
  primary key (ident, flight_date)
);
`,
  },
  {
    name: "019_live_activity_start_retry",
    sql: `
alter table flights add column live_activity_start_retried boolean not null default false;
alter table flights add column live_activity_arrival_start_retried boolean not null default false;
`,
  },
  {
    name: "020_airport_terminal",
    sql: `
alter table flights add column airport_terminal text;
`,
  },
  {
    name: "021_trip_members",
    sql: `
alter table trip_shares add column member_user_id bigint references users (id) on delete cascade;
create unique index trip_shares_member_idx on trip_shares (trip_id, member_user_id) where revoked_at is null;
insert into users (name, token_hash)
  select coalesce(s.label, 'Invited'), s.token_hash from trip_shares s join trips t on t.id = s.trip_id
  where s.last_seen_at is not null and s.revoked_at is null and t.deleted_at is null;
update trip_shares s set member_user_id = u.id from users u where u.token_hash = s.token_hash;
insert into devices (user_id, device_token) select member_user_id, device_token from trip_shares where member_user_id is not null and device_token is not null;
alter table trip_shares drop column device_token;

create table flight_travelers (
  flight_id bigint not null references flights (id) on delete cascade,
  user_id bigint not null references users (id) on delete cascade,
  seats text[] not null default '{}',
  boarding_group text,
  checked_bags boolean,
  primary key (flight_id, user_id)
);
insert into flight_travelers (flight_id, user_id, seats, boarding_group, checked_bags)
  select id, user_id, seats, boarding_group, checked_bags from flights where seats <> '{}' or boarding_group is not null or checked_bags is not null;
alter table flights drop column seats;
alter table flights drop column boarding_group;
alter table flights drop column checked_bags;

alter table live_activities add column user_id bigint references users (id) on delete cascade;
update live_activities a set user_id = f.user_id from flights f where f.id = a.flight_id;
alter table live_activities alter column user_id set not null;

create table live_activity_starts (
  flight_id bigint not null references flights (id) on delete cascade,
  user_id bigint not null references users (id) on delete cascade,
  phase text not null,
  sent_at timestamptz not null default now(),
  retried boolean not null default false,
  primary key (flight_id, user_id, phase)
);
insert into live_activity_starts (flight_id, user_id, phase, sent_at, retried)
  select id, user_id, 'departure', live_activity_start_sent_at, live_activity_start_retried from flights where live_activity_start_sent_at is not null
  union all
  select id, user_id, 'arrival', live_activity_arrival_start_sent_at, live_activity_arrival_start_retried from flights where live_activity_arrival_start_sent_at is not null;
alter table flights drop column live_activity_start_sent_at;
alter table flights drop column live_activity_start_retried;
alter table flights drop column live_activity_arrival_start_sent_at;
alter table flights drop column live_activity_arrival_start_retried;
`,
  },
  {
    name: "022_poll_failures",
    sql: `
alter table flights add column poll_failures integer not null default 0;
`,
  },
  {
    name: "023_manual_gate",
    sql: `
alter table flights add column manual_gate text;
alter table flights add column manual_gate_over text;
`,
  },
  {
    name: "024_failed_calls_are_free",
    sql: `
update api_usage set cost_usd = 0 where status >= 400;
delete from notifications_sent where key = 'budget_exhausted:2026-12';
`,
  },
  {
    name: "025_retry_starts_until_shown",
    sql: `
alter table live_activity_starts rename column retried to settled;
update live_activity_starts s set settled = exists (
  select 1 from live_activities a where a.flight_id = s.flight_id and a.user_id = s.user_id and a.started_at >= s.sent_at - interval '1 minute'
);
`,
  },
  {
    name: "026_expected_delays",
    sql: `
alter table flights add column airport_delayed boolean not null default false;
alter table flights add column delay_expected boolean not null default false;
`,
  },
  {
    name: "027_manual_boarding",
    sql: `
alter table flights add column manual_boarding_at timestamptz;
alter table flights add column boarding_alerted boolean not null default false;
`,
  },
  {
    name: "028_airlabs_estimates",
    sql: `
alter table flights add column airlabs_out timestamptz;
alter table flights add column airlabs_in timestamptz;
alter table flights add column airlabs_at timestamptz;
`,
  },
  {
    name: "029_followed_flights",
    sql: `
alter table flights add column followed boolean not null default false;
alter table flights add column traveler_name text;
alter table flights add column pickup boolean not null default false;
`,
  },
];
