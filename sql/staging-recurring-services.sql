-- Staging-only recurring visit schedule table used by owner dashboard.
begin;
create table if not exists public.recurring_services (
 id uuid primary key default gen_random_uuid(),
 property_id uuid not null references public.properties(id) on delete cascade,
 service_type text not null,
 frequency text not null check(frequency in ('weekly','biweekly','monthly','seasonal')),
 next_service_date date,
 active boolean not null default true,
 created_at timestamptz not null default now()
);
alter table public.recurring_services enable row level security;
drop policy if exists staging_owner_recurring_services on public.recurring_services;
create policy staging_owner_recurring_services on public.recurring_services
 for all to authenticated
 using((select public.green_team_is_owner()))
 with check((select public.green_team_is_owner()));
revoke all on public.recurring_services from public,anon;
grant select,insert,update,delete on public.recurring_services to authenticated;
commit;