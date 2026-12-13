-- STAGING PROPOSAL ONLY. Do not run until existing RLS access is audited.
-- Preserve Lawn Buddy billing dates; never infer a billing date from service frequency.
create table if not exists public.customer_billing_preferences (
 customer_id uuid primary key references public.customers(id) on delete cascade,
 billing_day smallint check (billing_day in (1,15)),
 payment_method text not null default 'text_link' check (payment_method in ('text_link','manual_card','cash','check','other')),
 auto_send boolean not null default false,
 auto_charge boolean not null default false check (auto_charge = false),
 processor_customer_token text,
 updated_at timestamptz not null default now()
);
create table if not exists public.billing_payments (
 id uuid primary key default gen_random_uuid(),
 customer_id uuid not null references public.customers(id),
 invoice_id uuid references public.invoices(id),
 billing_month date not null,
 amount numeric(12,2) not null check (amount > 0),
 method text not null check (method in ('cash','check','card','online','other')),
 received_at timestamptz not null default now(),
 note text,
 created_at timestamptz not null default now()
);
create unique index if not exists invoice_customer_job_once on public.invoices(job_id) where job_id is not null;
create unique index if not exists billing_payments_receipt_unique on public.billing_payments(id);
alter table public.customer_billing_preferences enable row level security;
alter table public.billing_payments enable row level security;
-- No broad authenticated/anon policies. Add owner-scoped policies after auth audit.
-- No payment card numbers, CVVs, or unencrypted payment credentials in this database.
-- Payment link generation, processor tokenization, and SMS require server-side integrations.
