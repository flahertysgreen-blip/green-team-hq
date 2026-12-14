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

## Read-only production metadata comparison (2026-12-13)

A read-only `information_schema.columns` query on the existing Supabase project confirms eight of the ten referenced tables: `owner_accounts`, `jobs`, `service_pricing`, `customers`, `properties`, `job_activity`, `contractors`, `job_assignments`, and `invoices` (nine confirmed). **`recurring_pay_rules` was not found.** The source code references it, so its intended definition must be reviewed before migration.

Production metadata also reports RLS enabled on 15 application tables, including `recurring_services`, `job_financials`, `job_offers`, `job_photos`, `contractor_pay`, and `estimates`. RLS enabled does not establish that individual policies are correct. **No customer rows were queried or copied.**

**Next action:** review existing migration SQL and function definitions, reconcile missing `recurring_pay_rules`, then create a reviewed schema and authorization test plan for staging. Do not copy production policies without checking worker visibility and owner financial restrictions.

Read-only function inventory found `green_team_owner_assignment_pay()` and `green_team_save_route_order(p_day date, p_stops jsonb)`, but **did not find `green_team_save_worker_route`**, despite the owner dashboard referencing it. Treat that RPC as a separate integration blocker until its intended behavior and authorization are defined.

## Assignment-specific route ordering gap

Read-only column inspection confirms `jobs.route_stop_order` exists in the current backend, but `job_assignments.route_stop_order` does **not**. The owner dashboard reads and verifies `job_assignments.route_stop_order` when saving a worker's ordered route and calls `green_team_save_worker_route(p_contractor_id, p_day, p_stops)`, which is also absent from the current backend. **The worker-specific route-save path is therefore not ready.**

A reviewed staging migration must add assignment-specific order, preserve the existing global job order for compatibility, and implement an owner-authorized atomic route-save RPC that rejects stale status/order snapshots. It must validate contractor, date, assignment membership, uniqueness, and job status, and avoid permitting employees to change pay or other workers' assignments. Test the exact RPC signature and return count against the owner dashboard before any pilot sign-off.

## Staging migration progress (2026-12-13)

Applied successfully to **staging only**: `staging_base_deny_default`, `staging_worker_route_order`, and `staging_recurring_pay_rules`. No test users or customer records created.

**Security design blocker:** `sql/staging-owner-worker-policies-draft.sql` is a draft and **must not be applied yet**. PostgreSQL column grants apply to the shared `authenticated` role, so granting full assignment access to the owner via ordinary table grants would also expose `agreed_pay` and `pay_approved` to workers. Conversely, restricting those columns prevents the current owner dashboard from reading assignments as written. A reviewed owner-only RPC or safe owner-facing view, and worker-safe assignment read path, are required before activating policies. Employee status writes also require a reviewed RPC with identity checks. The staging database remains deny-by-default until resolved.
