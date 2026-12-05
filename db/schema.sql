create table businesses (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  timezone text not null default 'Africa/Casablanca',
  owner_phone text not null,
  opening_hours jsonb not null,
  faq text,
  created_at timestamptz not null default now()
);
alter table businesses enable row level security;

create table services (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references businesses(id),
  name text not null,
  duration_minutes integer not null,
  price_mad numeric(8,2) not null,
  active boolean not null default true
);
alter table services enable row level security;

-- Who does the work (stylist, instructor...). Double-booking is per staff member.
create table staff (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references businesses(id),
  name text not null,
  active boolean not null default true
);
alter table staff enable row level security;

-- One row per phone number per business. Minimal data on purpose (privacy).
create table customers (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references businesses(id),
  phone text not null,
  name text,
  preferred_language text,
  created_at timestamptz not null default now(),
  unique (business_id, phone)
);
alter table customers enable row level security;

-- Needed so the exclusion constraint below can combine "=" on staff_id
-- with "overlaps" on a time range. Run once per database.
create extension if not exists btree_gist;

-- The calendar: the source of truth for bookings.
create table appointments (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references businesses(id),
  customer_id uuid not null references customers(id),
  service_id uuid not null references services(id),
  staff_id uuid not null references staff(id),
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  status text not null default 'confirmed'
    check (status in ('confirmed', 'attended', 'no_show', 'cancelled')),
  rescheduled_from_id uuid references appointments(id),
  reminder_sent_at timestamptz,
  created_at timestamptz not null default now(),
  check (ends_at > starts_at),
  -- No double booking: the same staff member cannot have two CONFIRMED
  -- appointments whose time ranges overlap. Postgres enforces this itself,
  -- even if the AI or a retried webhook tries to book twice.
  constraint no_double_booking exclude using gist (
    staff_id with =,
    tstzrange(starts_at, ends_at) with &&
  ) where (status = 'confirmed')
);
alter table appointments enable row level security;

-- One thread per customer. mode = 'human' means the bot stays silent.
create table conversations (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references businesses(id),
  customer_id uuid not null unique references customers(id),
  mode text not null default 'bot' check (mode in ('bot', 'human')),
  handoff_reason text,
  last_customer_message_at timestamptz,
  created_at timestamptz not null default now()
);
alter table conversations enable row level security;

-- Every message in and out. The unique WhatsApp id gives us dedupe:
-- a retried webhook cannot insert the same message twice.
create table messages (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references businesses(id),
  conversation_id uuid not null references conversations(id),
  direction text not null check (direction in ('in', 'out')),
  sender text not null check (sender in ('customer', 'ai', 'owner')),
  body text not null,
  whatsapp_message_id text unique,
  created_at timestamptz not null default now()
);
alter table messages enable row level security;

-- What the AI did (tool calls, guardrails, errors): for debugging and evals.
create table agent_events (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references businesses(id),
  conversation_id uuid not null references conversations(id),
  kind text not null check (kind in ('tool_call', 'tool_result', 'guardrail', 'error')),
  tool_name text,
  data jsonb,
  created_at timestamptz not null default now()
);
alter table agent_events enable row level security;