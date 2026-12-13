# Independent worker routes — implementation plan (not deployed)

## Verified current database schema (read-only inspection, 2026-12-13)

- `job_assignments`: `id uuid`, `job_id uuid`, `contractor_id uuid`, `status text`, `accepted_at timestamptz`, `created_at timestamptz`, `agreed_pay numeric`, `pay_approved boolean`.
- `jobs`: `id uuid`, `scheduled_date date`, `route_stop_order integer`, among other job fields.
- `contractors`: `id uuid`, `user_id uuid`.
- `owner_accounts`: `user_id uuid`.

Current `jobs.route_stop_order` is **shared by all assigned workers** and cannot represent different sequences for different workers. No live database changes were made during this investigation.

## Proposed database change (requires owner approval)

Add nullable `route_stop_order integer` to `job_assignments` with a positive-number check. Each assignment row is unique to a job and worker; its order is therefore worker-specific. Keep the existing `jobs.route_stop_order` for backward compatibility during rollout. Do not copy or auto-assign future recurring jobs.

Do not run the following illustrative DDL against production until reviewed and approved:

```sql
alter table public.job_assignments
  add column route_stop_order integer
  constraint job_assignments_route_stop_order_positive
  check (route_stop_order is null or route_stop_order > 0);
```

Before implementation, inspect existing assignment uniqueness, RLS policies, triggers, indexes, existing route-order RPC, and any related grants. Do not assume a per-worker unique index can be scoped by date without joining `jobs`; date is on `jobs`, not `job_assignments`.

## Secure save contract

Use a single database transaction/function for saving a **complete worker/date sequence**, not one browser UPDATE per stop.

1. Require an authenticated owner in `owner_accounts` using `auth.uid()`; do not trust a client-provided owner ID.
2. Accept `worker_id`, `date`, and an ordered array of assignment IDs, not arbitrary job IDs.
3. Lock relevant assignment and job rows in a consistent order, and validate that every listed assignment belongs to the worker and has a job on that date.
4. Require the submitted set to exactly match all of the worker's current assignments for that date. Reject duplicates, missing assignments, or assignments added during editing. Include an expected snapshot/version token to detect stale reorder attempts.
5. Update only `job_assignments.route_stop_order`, never pay, acceptance, scheduling, customer data, or other workers' assignments.
6. Roll back everything on any validation failure. Prevent concurrent saves from interleaving, including a worker/date advisory transaction lock or equivalent concurrency mechanism.
7. Restrict RPC EXECUTE to authenticated owners. Prefer SECURITY INVOKER with verified owner-only UPDATE policies. If SECURITY DEFINER is unavoidable, audit authorization, search_path, grants, and all input validation before enabling it.
8. Employees can SELECT their own assignment order under existing worker-scoped RLS but cannot change their own stop order.

## Frontend rollout

- Owner Daily Dispatch: load `job_assignments.route_stop_order`; reorder one worker's assignments; save through the new transactional RPC with clear pending, success, stale-data, and failure messages.
- Employee portal: use assignment-specific order when available, fallback to existing shared `jobs.route_stop_order` for legacy records, and finally a deterministic ID tie-break.
- Display whether the order is employee-specific or a legacy shared order.
- Ensure all owner route copy/CSV actions use the same ordering function.
- Keep unsaved drafts isolated by worker and date; validate assignment IDs and status before saving.
- Never assign a crew automatically to future recurring visits.

## Release gates

1. Review proposed SQL and owner/employee RLS with a non-production database.
2. Test two workers sharing one job but using different sequences; ensure one worker's save never changes the other's.
3. Test no assignments, duplicate IDs, stale edits, concurrent saves, accepted offers, missing address, date changes, and future recurring jobs.
4. Verify employee portal cannot see other employees' assignments or any pay/pricing.
5. Obtain explicit approval for live schema migration and, separately, production deployment.
