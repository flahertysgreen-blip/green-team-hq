# Green Team HQ staging pilot run sheet

**Status: NOT EXECUTED.** This sheet is for recording evidence, not a claim of successful testing.

## Before starting

- [ ] Confirm the exact staging URL, Supabase project, and deployment commit SHA.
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

## Evidence and reconciliation

For each scenario record the **before/after** assignment and activity row counts, the worker account, job ID (test-only), visible route state, and a redacted screenshot. For E14, test backend authorization with the employee's own session; hiding the owner navigation is not enough. For E05/E06, verify the exact number of activity rows in the staging database, not just the UI message.

## Launch gate

**NO-GO** until every E01–E15 result is Pass, no critical bugs remain, both automated workflows pass at the candidate commit, and rollback/support ownership is confirmed. Any cross-worker data exposure, financial authorization failure, duplicate completion, or stale assignment write blocks launch.

**Decision:** NO-GO — staging execution has not yet been recorded.

**Candidate commit:** _To be filled after deployment._

**Pilot testers:** _To be assigned._

**Approval and date:** _Pending._
