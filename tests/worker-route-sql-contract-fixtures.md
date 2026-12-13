# Worker route integration scenarios (staging only)

**Never run these scenarios against the live Green Team database.** Use a disposable database with synthetic owner, worker, job and assignment IDs, and the same RLS policy structure. The SQL contract test checks source text only; it does not exercise PostgreSQL, authentication, concurrency, or RLS.

## Required scenarios

| Case | Setup | Action | Expected outcome |
| --- | --- | --- | --- |
| First save | Two assignments with NULL individual orders | Owner saves B,A | B=1 and A=2; shared job order unchanged |
| Independent routes | Two workers assigned to the same jobs | Owner saves A,B for worker 1 and B,A for worker 2 | Each worker sees their own order |
| Stale order | Existing order changed after preview | Submit old expected_order | Entire transaction rejected; no partial update |
| Duplicate ID | Payload repeats one assignment | Submit | Rejected; no changes |
| Missing ID | Payload omits an assignment | Submit | Rejected; no changes |
| Wrong worker | Payload includes another worker's assignment | Submit | Rejected; no changes |
| Wrong date | Payload includes assignment for another day | Submit | Rejected; no changes |
| Unauthorized | Authenticated non-owner calls RPC | Submit | Rejected by owner check and RLS |
| Anonymous | No auth session | Submit | Rejected |
| Schedule change | Move job date after route preview | Submit stale preview | Rejected; no changes |
| Concurrent insert | Insert new assignment during save | Simultaneous transactions | Save cannot silently omit the new assignment; verify lock ordering |
| Concurrent date move | Move an assigned job from another date into target day | Simultaneous transactions | No silent partial save; verify lock ordering |
| Pay preservation | Assignment includes agreed_pay and pay_approved | Save route | Pay and approval fields unchanged |
| Recurrence preservation | Future recurring jobs exist | Save one day's route | Future dates and assignments unchanged |
| Portal isolation | Log in as each worker | View day route | Worker sees only own jobs and own order, never prices/pay |

## Release gate

1. Run `node --test tests/worker-route-sql-contract.test.cjs`.
2. Apply the draft migration only in a disposable staging database; validate PostgreSQL syntax and all scenarios above.
3. Confirm RLS and execute grants for owner and worker sessions.
4. Check for deadlocks with existing assignment-writing paths; standardize locking if needed.
5. Verify owner dashboard and employee portal with browser-based tests.
6. Obtain explicit approval before any live migration or production deployment.
