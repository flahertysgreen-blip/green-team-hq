# Staging schema inventory — Green Team HQ

**Status:** Schema not installed. Read-only inspection of the isolated Supabase project on 2026-12-13 found no application tables in `public`.

**Project ref:** `novcnpbzdoqjjixrctuh` (staging only). **Production ref:** `fwosqywzvxryapgcjpli` — do not run migrations there as part of this pilot.

## Browser entry point dependencies

| Entry point | Tables referenced |
| --- | --- |
| `index.html` owner | `owner_accounts`, `jobs`, `service_pricing`, `customers`, `properties`, `job_activity`, `contractors`, `job_assignments`, `recurring_pay_rules`, `invoices` |
| `employee.html` worker | `contractors`, `job_assignments`, `jobs`, `properties`, `job_activity` |

Owner RPC calls: `green_team_save_route_order`, `green_team_owner_assignment_pay`, `green_team_save_worker_route`.

These are **source-code references**, not a complete DDL specification. Schema columns, foreign keys, policies, triggers, and RPC behavior must be obtained from reviewed migrations or separately designed and tested; do not infer them solely from table names.

## Pre-migration checks

- [x] Isolated staging Supabase project exists.
- [x] Staging Vercel preview for commit `56da95dd14fde11626d0f94fada988a821f34728` reached READY.
- [x] Read-only staging query returned zero public application tables.
- [ ] Locate and review canonical application SQL migrations.
- [ ] Confirm tables and columns against both browser entry points.
- [ ] Review owner-only access, employee-only assigned jobs, and no financial access under RLS.
- [ ] Apply reviewed migrations **only** to staging.
- [ ] Run schema introspection, SQL contract checks, and employee-authenticated isolation tests.
- [ ] Create synthetic owner/worker accounts and jobs only after access rules are verified.

**Launch gate:** NO-GO until the staging schema, access policies, and all E01–E15 acceptance scenarios pass. No production data should be imported.
