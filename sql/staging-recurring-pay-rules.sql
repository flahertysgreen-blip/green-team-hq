-- Staging-only companion migration for owner-managed recurring labor budgets.
-- Requires public.customers, public.properties, public.owner_accounts.
-- Apply after the reviewed base schema; do not apply to production as part of pilot.
begin;

create table if not exists public.recurring_pay_rules (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.customers(id) on delete cascade,
  property_id uuid references public.properties(id) on delete cascade,
  labor_budget numeric(12,2) not null check (labor_budget >= 0),
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- NULL property_id represents one shared customer-level budget.
create unique index if not exists recurring_pay_rules_customer_level_unique
  on public.recurring_pay_rules(customer_id) where property_id is null;
create unique index if not exists recurring_pay_rules_property_level_unique
  on public.recurring_pay_rules(customer_id,property_id) where property_id is not null;

-- A property-specific rule must belong to the selected customer.
create or replace function public.green_team_validate_pay_rule_property()
returns trigger language plpgsql security invoker set search_path = ''
as $$
begin
  if new.property_id is not null and not exists (
    select 1 from public.properties p
    where p.id = new.property_id and p.customer_id = new.customer_id
  ) then
    raise exception 'Property does not belong to customer';
  end if;
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists recurring_pay_rules_validate_property on public.recurring_pay_rules;
create trigger recurring_pay_rules_validate_property
before insert or update on public.recurring_pay_rules
for each row execute function public.green_team_validate_pay_rule_property();

alter table public.recurring_pay_rules enable row level security;
drop policy if exists recurring_pay_rules_owner_only on public.recurring_pay_rules;
create policy recurring_pay_rules_owner_only on public.recurring_pay_rules
for all to authenticated
using (exists (
  select 1 from public.owner_accounts oa where oa.user_id = (select auth.uid())
))
with check (exists (
  select 1 from public.owner_accounts oa where oa.user_id = (select auth.uid())
));

revoke all on public.recurring_pay_rules from public, anon;
grant select, insert, update, delete on public.recurring_pay_rules to authenticated;
commit;
