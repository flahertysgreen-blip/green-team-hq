-- Green Team HQ: BILLING V2 DESIGN ONLY. NOT APPLIED.
-- Apply only after owner approves the migration, existing subscriptions have been
-- reconciled with Lawn Buddy, and access/duplicate tests pass.
-- This replaces the earlier billing-schema-staging.sql draft; do not run both.
-- Verified 2026: customers.id, properties.id, service_pricing.id and invoices.id are UUID.
-- No saved card numbers, tokens, payment URLs, or processor credentials are stored here.

begin;

create table if not exists public.billing_subscriptions (
  id uuid primary key default gen_random_uuid(),
  pricing_id uuid not null unique references public.service_pricing(id) on delete restrict,
  customer_id uuid not null references public.customers(id) on delete restrict,
  property_id uuid references public.properties(id) on delete restrict,
  billing_day smallint not null check (billing_day in (1,15)),
  payment_method text not null default 'manual'
    check (payment_method in ('manual','cash','check','online_link','saved_card_manual','other')),
  active boolean not null default true,
  verified_against_lawnbuddy boolean not null default false,
  verified_at timestamptz,
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint verified_timestamp_consistency check (not verified_against_lawnbuddy or verified_at is not null)
);
create index if not exists billing_subscriptions_customer_idx on public.billing_subscriptions(customer_id);

-- One monthly cycle per subscription. Drafts are not invoices and cannot send SMS.
create table if not exists public.billing_cycles (
  id uuid primary key default gen_random_uuid(),
  subscription_id uuid not null references public.billing_subscriptions(id) on delete restrict,
  billing_month date not null check (extract(day from billing_month)=1),
  amount numeric(12,2) not null check (amount >= 0),
  status text not null default 'draft'
    check (status in ('draft','held','approved','sent','void')),
  invoice_id uuid unique references public.invoices(id) on delete restrict,
  owner_reviewed_at timestamptz,
  sent_at timestamptz,
  notes text,
  created_at timestamptz not null default now(),
  unique(subscription_id,billing_month),
  constraint no_unreviewed_send check (status not in ('approved','sent') or owner_reviewed_at is not null),
  constraint no_sent_without_invoice check (status <> 'sent' or invoice_id is not null),
  constraint sent_has_timestamp check (status <> 'sent' or sent_at is not null)
);

-- Payment balances and paid/partial statuses must be DERIVED from verified allocations,
-- not manually toggled. Cash received before an invoice is created is unallocated.
-- Record payments with an idempotency reference when available.
-- Invoice-linked payment is for ONE invoice; subscription/cycle can be associated
-- through billing_cycles.invoice_id. Unallocated payments are tracked separately.
create table if not exists public.billing_payment_entries (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.customers(id) on delete restrict,
  invoice_id uuid references public.invoices(id) on delete restrict,
  amount numeric(12,2) not null check (amount > 0),
  method text not null check (method in ('cash','check','card','online','zelle','other')),
  received_on date not null,
  external_reference text,
  notes text,
  recorded_at timestamptz not null default now(),
  recorded_by uuid not null default auth.uid(),
  voided_at timestamptz,
  void_reason text,
  constraint void_reason_required check (voided_at is null or nullif(trim(void_reason),'') is not null)
);
create unique index if not exists billing_payment_reference_unique
 on public.billing_payment_entries(external_reference)
 where external_reference is not null and voided_at is null;
create index if not exists billing_payment_customer_date_idx
 on public.billing_payment_entries(customer_id,received_on desc);
create index if not exists billing_payment_invoice_idx
 on public.billing_payment_entries(invoice_id) where voided_at is null;

-- Prevent linking a customer's payment to another customer's invoice.
create or replace function public.billing_payment_same_customer()
returns trigger language plpgsql security invoker set search_path=public as $$
begin
 if new.invoice_id is not null and not exists (
   select 1 from public.invoices i
   where i.id=new.invoice_id and i.customer_id=new.customer_id
 ) then raise exception 'Payment customer does not match invoice customer'; end if;
 return new;
end $$;
drop trigger if exists billing_payment_same_customer_trigger on public.billing_payment_entries;
create trigger billing_payment_same_customer_trigger
 before insert or update of invoice_id,customer_id on public.billing_payment_entries
 for each row execute function public.billing_payment_same_customer();

-- Keep subscription customer and property aligned with the actual pricing record.
create or replace function public.billing_subscription_matches_pricing()
returns trigger language plpgsql security invoker set search_path=public as $
begin
 if not exists (
   select 1 from public.service_pricing sp
   where sp.id=new.pricing_id
     and sp.customer_id=new.customer_id
     and sp.property_id is not distinct from new.property_id
     and sp.price_period='monthly'
 ) then raise exception 'Subscription does not match a monthly service pricing record'; end if;
 return new;
end $;
drop trigger if exists billing_subscription_matches_pricing_trigger on public.billing_subscriptions;
create trigger billing_subscription_matches_pricing_trigger
 before insert or update of pricing_id,customer_id,property_id on public.billing_subscriptions
 for each row execute function public.billing_subscription_matches_pricing();

-- Only one customer's invoice may be linked to a cycle; confirm it belongs
-- to the same customer as the subscription.
create or replace function public.billing_cycle_invoice_matches_customer()
returns trigger language plpgsql security invoker set search_path=public as $
begin
 if new.invoice_id is not null and not exists (
   select 1 from public.invoices i
   join public.billing_subscriptions s on s.customer_id=i.customer_id
   where s.id=new.subscription_id and i.id=new.invoice_id
 ) then raise exception 'Cycle invoice does not belong to subscription customer'; end if;
 return new;
end $;
drop trigger if exists billing_cycle_invoice_matches_customer_trigger on public.billing_cycles;
create trigger billing_cycle_invoice_matches_customer_trigger
 before insert or update of invoice_id,subscription_id on public.billing_cycles
 for each row execute function public.billing_cycle_invoice_matches_customer();

-- Owner-only access. A logged-in contractor cannot read or write billing data.
alter table public.billing_subscriptions enable row level security;
alter table public.billing_cycles enable row level security;
alter table public.billing_payment_entries enable row level security;
create policy billing_subscriptions_owner on public.billing_subscriptions
 for all to authenticated using ((select public.is_green_team_owner()))
 with check ((select public.is_green_team_owner()));
create policy billing_cycles_owner on public.billing_cycles
 for all to authenticated using ((select public.is_green_team_owner()))
 with check ((select public.is_green_team_owner()));
create policy billing_payment_entries_owner on public.billing_payment_entries
 for all to authenticated using ((select public.is_green_team_owner()))
 with check ((select public.is_green_team_owner()));
revoke all on public.billing_subscriptions, public.billing_cycles, public.billing_payment_entries from anon;
grant select,insert,update,delete on public.billing_subscriptions, public.billing_cycles, public.billing_payment_entries to authenticated;

commit;

-- REQUIRED BEFORE USE:
-- 1. Test pricing/customer/property and cycle/invoice trigger consistency.
-- 2. Build an immutable allocation/credit ledger; paid and partial statuses are not stored here.
-- 3. Define credit/refund/partial-payment reconciliation and audit trail.
-- 4. Test RLS with owner, contractor and anonymous JWTs.
-- 5. Validate invoice duplication and SMS approval through a server-side gateway.
-- 6. No automatic charging. Global Payments integration remains separate.
