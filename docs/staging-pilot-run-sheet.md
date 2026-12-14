# Green Team HQ staging pilot run sheet

**Status: NOT EXECUTED.** This sheet is for recording evidence, not a claim of successful testing.

> **Backend isolation blocker (verified 2026-12-13):** Vercel has a READY preview for commit `670995f3d701d4f3005ff840532b339fb49c0622`, but both `index.html` and `employee.html` currently hardcode the same Supabase project reference. Preview deployment status does **not** establish database isolation. Do not create pilot users, jobs, assignments, invoices, or activity rows until a dedicated staging backend is configured and verified. Never copy production credentials or real customer records into staging.

## Automated isolation preflight

After creating a **separate** staging Supabase project and configuring both HTML entry points for that project on the staging deployment, run:

```bash
STAGING_SUPABASE_PROJECT_REF=<staging-project-ref> node scripts/check-staging-isolation.cjs
```

The command is read-only and fails if either HTML entry point still points to the known production project, if the two entries disagree, or if no staging reference is supplied. **A pass only confirms source-code project references**; it does not verify deployed runtime configuration, database RLS, credentials, or tenant separation. Confirm those independently before pilot writes.

## Before starting

- [ ] Confirm the exact staging URL, **dedicated staging Supabase project**, and deployment commit SHA; verify the owner and employee clients both use that staging project.
- [ ] Confirm staging uses separate test accounts and test-only properties/jobs; never enter live customer or payment information.
- [ ] Confirm the staging workflow and worker-route SQL contract checks passed for the deployment SHA.
- [ ] Prepare one owner account and two distinct employee accounts, each in a separate browser session.
- [ ] Record a rollback owner/contact and how to revert the staging deployment.

## Test log

Use [employee-owner-acceptance-tests.md](employee-owner-acceptance-tests.md) for the exact E01–E15 scenarios.

| Scenario | Result (Pass / Fail / Blocked) | Tester and date | Evidence / issue link |
| --- | --- | --- | --- |
| E01: Separate employee visibility | Not run | | |
| E02: Per-employee stop order | Not run | | |
| E03: Reassign before work | Not run | | |
| E04: Reject stale assignment | Not run | | |
| E05: Start and complete | Not run | | |
| E06: Prevent duplicate completion | Not run | | |
| E07: Cancelled job | Not run | | |
| E08: Rescheduled job | Not run | | |
| E09: Refresh on tab return | Not run | | |
| E10: Offline restrictions | Not run | | |
| E11: Reconnect and reload | Not run | | |
| E12: Interrupted submission | Not run | | |
| E13: Daily recurring assignment | Not run | | |
| E14: Employee authorization / financial access | Not run | | |
| E15: Preserve reassigned worker history | Not run | | |

## Suggested execution sequence

1. **Identity and isolation (E01, E14):** Log in as Worker A and Worker B in separate sessions. Confirm Worker A cannot fetch Worker B's assigned route or owner financial records using their own authenticated API session. Stop immediately if authorization fails.
2. **Scheduling and changes (E02, E03, E04, E07, E08, E13):** Save a distinct stop order, reassign a stop, then test an old open employee tab. Confirm the rejected write by comparing staging activity row counts. Test cancellation, date moves, and two separate recurring occurrences.
3. **Work reporting (E05, E06, E15):** Record Start and Complete once, attempt a duplicate, then reassign the job. Compare the activity history with the initial snapshot; old worker records must remain intact.
4. **Connectivity and refresh (E09–E12):** Switch tabs, disconnect and reconnect, and interrupt an activity request. Confirm stale controls stay disabled and no duplicate activity is inserted.

## Go/no-go sign-off

| Gate | Required evidence | Status |
| --- | --- | --- |
| Candidate revision | READY preview URL and full Git commit SHA | Preview found; backend isolation blocked |
| Automated checks | Successful staging and SQL checks on that exact SHA | Missing |
| Account isolation | E01 and E14 screenshots and authenticated API responses | Not run |
| Assignment safety | E02–E04, E07–E08, E13 results and activity row comparison | Not run |
| Activity integrity | E05–E06, E15 event counts and owner history | Not run |
| Offline behavior | E09–E12 results | Not run |
| Rollback | Named responsible person and tested staging rollback steps | Missing |
| Owner approval | Sign-off after reviewing all evidence | Pending |

**Important:** A GitHub Actions workflow called “staging checks” validates code; it does not, by itself, prove the app has been deployed to a separate staging environment or that staging database policies have been tested.

## Evidence and reconciliation

For each scenario record the **before/after** assignment and activity row counts, the worker account, job ID (test-only), visible route state, and a redacted screenshot. For E14, test backend authorization with the employee's own session; hiding the owner navigation is not enough. For E05/E06, verify the exact number of activity rows in the staging database, not just the UI message.

## Launch gate

**NO-GO** until every E01–E15 result is Pass, no critical bugs remain, both automated workflows pass at the candidate commit, and rollback/support ownership is confirmed. Any cross-worker data exposure, financial authorization failure, duplicate completion, or stale assignment write blocks launch.

**Decision:** NO-GO — staging execution has not yet been recorded.

**Candidate commit:** _To be filled after deployment._

**Pilot testers:** _To be assigned._

**Approval and date:** _Pending._
