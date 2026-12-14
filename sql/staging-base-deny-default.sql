-- Isolated staging bootstrap: structural foundation only, deny-by-default RLS.
-- No users, customers, jobs or production records are imported.
begin;
create table if not exists public.owner_accounts (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);
create table if not exists public.contractors (
  id uuid primary key default gen_random_uuid(),
  user_id uuid unique references auth.users(id) on delete set null,
  name text not null,
  phone text,
  email text,
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create table if not exists public.customers (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  phone text,
  email text,
  notes text,
  created_at timestamptz not null default now()
);
create table if not exists public.properties (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.customers(id),
  property_name text,
  address text,
  city text,
  state text default 'FL',
  zip_code text,
  notes text,
  created_at timestamptz not null default now()
);
create table if not exists public.jobs (
  id uuid primary key default gen_random_uuid(),
  property_id uuid not null references public.properties(id),
  service_type text not null,
  description text,
  status text not null default 'pending',
  scheduled_date date,
  window_start date,
  window_end date,
  started_at timestamptz,
  finished_at timestamptz,
  created_at timestamptz not null default now(),
  notes text,
  route_stop_order integer
);
create table if not exists public.job_assignments (
  id uuid primary key default gen_random_uuid(),
  job_id uuid not null references public.jobs(id),
  contractor_id uuid not null references public.contractors(id),
  status text not null default 'offered',
  accepted_at timestamptz,
  created_at timestamptz not null default now(),
  agreed_pay numeric,
  pay_approved boolean not null default false
);
create table if not exists public.job_activity (
  id uuid primary key default gen_random_uuid(),
  job_id uuid not null references public.jobs(id),
  contractor_id uuid not null references public.contractors(id),
  event_type text not null,
  created_at timestamptz not null default now()
);
create table if not exists public.service_pricing (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.customers(id),
  property_id uuid references public.properties(id),
  customer_price numeric,
  price_period text not null default 'monthly',
  labor_budget numeric,
  labor_period text not null default 'visit',
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table if not exists public.invoices (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.customers(id),
  job_id uuid references public.jobs(id),
  amount numeric not null default 0,
  status text not null default 'draft',
  due_date date,
  paid_at timestamptz,
  created_at timestamptz not null default now()
);
alter table public.owner_accounts enable row level security;
alter table public.contractors enable row level security;
alter table public.customers enable row level security;
alter table public.properties enable row level security;
alter table public.jobs enable row level security;
alter table public.job_assignments enable row level security;
alter table public.job_activity enable row level security;
alter table public.service_pricing enable row level security;
alter table public.invoices enable row level security;
-- Deliberately no permissive policies. The staging UI cannot access data until
-- independently reviewed owner/worker policies and remaining tables are installed.
commit;
