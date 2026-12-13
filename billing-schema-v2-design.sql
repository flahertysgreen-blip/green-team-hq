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
  billing_cycle_id uuid references public.billing_cycles(id) on delete restrict,
  amount numeric(12,2) not null check (amount > 0),
  method text not null check (method in ('cash','check','card','online','zelle','other')),
  received_on date not null,
  external_reference text,
  notes text,
  recorded_at timestamptz not null default now(),
  recorded_by uuid not null default auth.uid(),
  voided_at timestamptz,
  void_reason text,
  constraint void_reason_required check ((voided_at is null and void_reason is null) or (voided_at is not null and nullif(trim(void_reason),'') is not null))
);
create unique index if not exists billing_payment_reference_unique
 on public.billing_payment_entries(external_reference)
 where external_reference is not null and voided_at is null;
create index if not exists billing_payment_customer_date_idx
 on public.billing_payment_entries(customer_id,received_on desc);
create index if not exists billing_payment_invoice_idx
 on public.billing_payment_entries(invoice_id) where voided_at is null;
create index if not exists billing_payment_cycle_idx
 on public.billing_payment_entries(billing_cycle_id) where voided_at is null;

-- Prevent linking a customer's payment to another customer's invoice.
create or replace function public.billing_payment_same_customer()
returns trigger language plpgsql security invoker set search_path=public as $$
begin
 if new.invoice_id is not null and not exists (
   select 1 from public.invoices i
   where i.id=new.invoice_id and i.customer_id=new.customer_id
 ) then raise exception 'Payment customer does not match invoice customer'; end if;
 if new.billing_cycle_id is not null and not exists (
   select 1 from public.billing_cycles bc
   join public.billing_subscriptions bs on bs.id=bc.subscription_id
   where bc.id=new.billing_cycle_id and bs.customer_id=new.customer_id
     and (new.invoice_id is null or bc.invoice_id=new.invoice_id)
 ) then raise exception 'Payment cycle does not match customer or invoice'; end if;
 return new;
end $$;
drop trigger if exists billing_payment_same_customer_trigger on public.billing_payment_entries;
create trigger billing_payment_same_customer_trigger
 before insert or update of invoice_id,billing_cycle_id,customer_id on public.billing_payment_entries
 for each row execute function public.billing_payment_same_customer();

-- Keep subscription customer and property aligned with the actual pricing record.
create or replace function public.billing_subscription_matches_pricing()
returns trigger language plpgsql security invoker set search_path=public as $sql$
begin
 if not exists (
   select 1 from public.service_pricing sp
   where sp.id=new.pricing_id
     and sp.customer_id=new.customer_id
     and sp.property_id is not distinct from new.property_id
     and sp.price_period='monthly'
 ) then raise exception 'Subscription does not match a monthly service pricing record'; end if;
 return new;
end $sql$;
drop trigger if exists billing_subscription_matches_pricing_trigger on public.billing_subscriptions;
create trigger billing_subscription_matches_pricing_trigger
 before insert or update of pricing_id,customer_id,property_id on public.billing_subscriptions
 for each row execute function public.billing_subscription_matches_pricing();

-- Only one customer's invoice may be linked to a cycle; confirm it belongs
-- to the same customer as the subscription.
create or replace function public.billing_cycle_invoice_matches_customer()
returns trigger language plpgsql security invoker set search_path=public as $sql$
begin
 if new.invoice_id is not null and not exists (
   select 1 from public.invoices i
   join public.billing_subscriptions s on s.customer_id=i.customer_id
   where s.id=new.subscription_id and i.id=new.invoice_id
 ) then raise exception 'Cycle invoice does not belong to subscription customer'; end if;
 return new;
end $sql$;
drop trigger if exists billing_cycle_invoice_matches_customer_trigger on public.billing_cycles;
create trigger billing_cycle_invoice_matches_customer_trigger
 before insert or update of invoice_id,subscription_id on public.billing_cycles
 for each row execute function public.billing_cycle_invoice_matches_customer();

-- SAFETY GATE: this design has no audited SMS/payment-link sender yet.
-- A client must not mark a cycle as sent merely by updating a status field.
-- Remove this guard only when a trusted server-side send flow is implemented,
-- verified against Lawn Buddy, and explicitly approved for activation.
create or replace function public.billing_cycle_send_guard()
returns trigger language plpgsql security invoker set search_path=public as $sql$
begin
 if new.status='sent' then
   raise exception 'Sending disabled until owner-approved server-side billing gateway is live';
 end if;
 if new.status='approved' and not exists (
   select 1 from public.billing_subscriptions s
   where s.id=new.subscription_id
     and s.active=true and s.verified_against_lawnbuddy=true
     and s.verified_at is not null
 ) then
   raise exception 'Cannot approve an unverified or inactive subscription';
 end if;
 return new;
end $sql$;
drop trigger if exists billing_cycle_send_guard_trigger on public.billing_cycles;
create trigger billing_cycle_send_guard_trigger
 before insert or update of status,subscription_id on public.billing_cycles
 for each row execute function public.billing_cycle_send_guard();

-- Preserve a paid cycle's identity and amount. A payment is tied to a specific
-- subscription/month; changing that cycle afterward would misstate its balance.
-- Corrections require a reviewed adjustment workflow, not editing history.
create or replace function public.billing_cycle_paid_lock()
returns trigger language plpgsql security invoker set search_path=public as $sql$
begin
 if exists (
   select 1 from public.billing_payment_entries p
   where p.billing_cycle_id=old.id and p.voided_at is null
 ) and (
   new.subscription_id is distinct from old.subscription_id
   or new.billing_month is distinct from old.billing_month
   or new.amount is distinct from old.amount
   or new.invoice_id is distinct from old.invoice_id
   or new.status='void'
 ) then
   raise exception 'Cycle with active payments cannot be reassigned, repriced, or voided';
 end if;
 return new;
end $sql$;
drop trigger if exists billing_cycle_paid_lock_trigger on public.billing_cycles;
create trigger billing_cycle_paid_lock_trigger
 before update on public.billing_cycles
 for each row execute function public.billing_cycle_paid_lock();

-- New payments must be attributed to the authenticated owner and start unvoided.
-- Client-supplied recorded_by cannot impersonate another user.
create or replace function public.billing_payment_insert_guard()
returns trigger language plpgsql security invoker set search_path=public as $sql$
begin
 if auth.uid() is null or not public.is_green_team_owner() then
   raise exception 'Only an authenticated owner may record payments';
 end if;
 if new.recorded_by is distinct from auth.uid() then
   raise exception 'Payment recorder must match authenticated owner';
 end if;
 if new.voided_at is not null or new.void_reason is not null then
   raise exception 'New payments cannot start voided';
 end if;
 return new;
end $sql$;
drop trigger if exists billing_payment_insert_guard_trigger on public.billing_payment_entries;
create trigger billing_payment_insert_guard_trigger
 before insert on public.billing_payment_entries
 for each row execute function public.billing_payment_insert_guard();

-- Payment ledger is append-only. A correction is a void with a reason,
-- followed by a new entry; amounts and invoice allocations are never overwritten.
create or replace function public.billing_payment_immutable()
returns trigger language plpgsql security invoker set search_path=public as $sql$
begin
 if tg_op='DELETE' then
   raise exception 'Payment entries cannot be deleted; void with a reason';
 end if;
 if old.voided_at is not null then
   raise exception 'Voided payment entries cannot be edited';
 end if;
 if new.id is distinct from old.id
   or new.customer_id is distinct from old.customer_id
   or new.invoice_id is distinct from old.invoice_id
   or new.billing_cycle_id is distinct from old.billing_cycle_id
   or new.amount is distinct from old.amount
   or new.method is distinct from old.method
   or new.received_on is distinct from old.received_on
   or new.external_reference is distinct from old.external_reference
   or new.notes is distinct from old.notes
   or new.recorded_at is distinct from old.recorded_at
   or new.recorded_by is distinct from old.recorded_by
 then raise exception 'Payment entries are immutable; void and re-enter'; end if;
 if new.voided_at is null or nullif(trim(new.void_reason),'') is null then
   raise exception 'Void requires a timestamp and reason';
 end if;
 return new;
end $sql$;
drop trigger if exists billing_payment_immutable_trigger on public.billing_payment_entries;
create trigger billing_payment_immutable_trigger
 before update or delete on public.billing_payment_entries
 for each row execute function public.billing_payment_immutable();

-- Invoice balance view: only invoice-allocated, non-voided payments count.
-- security_invoker ensures underlying invoices and payment RLS policies apply.
create or replace view public.billing_invoice_balances
with (security_invoker=true) as
select i.id as invoice_id, i.customer_id, i.amount as invoiced_amount,
       coalesce(sum(p.amount),0)::numeric(12,2) as received_amount,
       greatest(i.amount-coalesce(sum(p.amount),0),0)::numeric(12,2) as outstanding_amount,
       greatest(coalesce(sum(p.amount),0)-i.amount,0)::numeric(12,2) as overpaid_amount,
       case when coalesce(sum(p.amount),0)=0 then 'unpaid'
            when coalesce(sum(p.amount),0)<i.amount then 'partial'
            when coalesce(sum(p.amount),0)=i.amount then 'paid'
            else 'overpaid' end as payment_state
from public.invoices i
left join public.billing_payment_entries p on p.invoice_id=i.id and p.voided_at is null
group by i.id,i.customer_id,i.amount;
-- Subscription cycle balance also counts cash recorded before an invoice exists.
-- Cycle-linked payments are deliberately not applied to other months/properties.
create or replace view public.billing_cycle_balances
with (security_invoker=true) as
select bc.id as billing_cycle_id,bs.customer_id,bs.pricing_id,bc.billing_month,
       bc.amount as cycle_amount,
       coalesce(sum(p.amount),0)::numeric(12,2) as received_amount,
       greatest(bc.amount-coalesce(sum(p.amount),0),0)::numeric(12,2) as outstanding_amount,
       greatest(coalesce(sum(p.amount),0)-bc.amount,0)::numeric(12,2) as excess_amount,
       case when coalesce(sum(p.amount),0)=0 then 'unpaid'
            when coalesce(sum(p.amount),0)<bc.amount then 'partial'
            when coalesce(sum(p.amount),0)=bc.amount then 'paid'
            else 'overpaid' end as payment_state
from public.billing_cycles bc
join public.billing_subscriptions bs on bs.id=bc.subscription_id
left join public.billing_payment_entries p on p.billing_cycle_id=bc.id and p.voided_at is null
group by bc.id,bs.customer_id,bs.pricing_id,bc.billing_month,bc.amount;
revoke all on public.billing_cycle_balances from anon;
grant select on public.billing_cycle_balances to authenticated;

revoke all on public.billing_invoice_balances from anon;
grant select on public.billing_invoice_balances to authenticated;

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
grant select,insert,update,delete on public.billing_subscriptions, public.billing_cycles to authenticated;
grant select,insert,update on public.billing_payment_entries to authenticated;

commit;

-- REQUIRED BEFORE USE:
-- 1. Test pricing/customer/property and cycle/invoice trigger consistency.
-- 2. Test void/correction flows and unallocated payment handling with realistic invoices.
-- 2a. Require cycle association for cash Mark Paid, and reconcile legacy invoice-only payments.
-- 2b. Validate matching invoice and cycle IDs when both are supplied.
-- 3. Define credit/refund/partial-payment reconciliation and audit trail.
-- 4. Test RLS with owner, contractor and anonymous JWTs.
-- 5. Validate invoice duplication and SMS approval through a server-side gateway.
-- 6. No automatic charging. Global Payments integration remains separate.
