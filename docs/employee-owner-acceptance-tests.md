# Employee pilot: owner-to-worker acceptance test

**Environment:** staging / development only. Do not use real customer data, real invoices, or production credentials.

## Test setup

- Create two test employees (Worker A and Worker B), one owner test account, and two test properties.
- Create two jobs for the same day. Give each job a distinct address and service.
- Capture the starting assignments, activity rows, and owner dashboard status.
- Use separate browser sessions for owner, Worker A, and Worker B. Do not share credentials.

## Acceptance scenarios

| ID | Owner action | Employee action | Required result |
| --- | --- | --- | --- |
| E01 | Assign Job 1 to A and Job 2 to B for today | Each employee signs in | Each sees only their own job, with address and stop order; no billing or other worker's route |
| E02 | Reverse the order of two jobs assigned to A | A refreshes | A sees the saved assignment-specific order |
| E03 | Reassign Job 1 from A to B before work begins | A returns to the app; B refreshes | Job 1 disappears from A's actionable stops and appears on B's route |
| E04 | Reassign Job 1 while A has an old route open | A attempts Start | Stale assignment is rejected; no new activity row for A |
| E05 | Leave Job 2 assigned to B | B marks Started, then Completed | Exactly one Started and one Completed event for B; owner can see completion |
| E06 | Leave Job 2 completed | B tries Completed again | No duplicate completion event; worker sees the completed state |
| E07 | Cancel a scheduled job | Worker refreshes | Job cannot be started or completed |
| E08 | Move a job to another date | Worker attempts action from old day | Old-date action is rejected; correct day reflects new schedule |
| E09 | Change A's assignments while A switches browser tabs | A returns | Route refreshes without a manual refresh |
| E10 | Disconnect A's network while route is open | A tries an activity action or printing | Action and printing blocked; stale route not presented as verified |
| E11 | Reconnect after E10 | A waits for route reload | Current assignments display; only verified assigned jobs become actionable |
| E12 | Disconnect during an activity submission | A reconnects and refreshes | No blind duplicate submission; inspect server activity before retrying |
| E13 | Assign a recurring customer's generated visit to A today and B on the next occurrence | Both employees view their dates | Each occurrence uses its own daily assignment; recurrence does not permanently bind a worker |
| E14 | View owner financial pages | Employee attempts to navigate directly to owner/financial data | Access denied by backend policies, not merely hidden by the UI |
| E15 | Reassign a previously started job | Owner inspects history | Prior employee activity remains attributed to the original employee; no history rewrite |

## Evidence to record for each scenario

- **Pass / Fail / Blocked**, date and tester.
- Screenshot of the relevant employee view and owner view (no sensitive customer information).
- Count of matching `job_activity` records before and after; confirm the actor and event type.
- For authorization scenarios, verify the actual API/database response under employee credentials.
- Record unexpected behavior and the related GitHub issue before retrying.

## Pilot go / no-go

Do not launch until staging workflows pass, owner and employee sessions complete E01–E15, employee RLS/financial access checks pass, and rollback and support contacts are documented. Any duplicate activity, cross-worker data leak, unauthorized financial access, or lost reassignment history is a **stop**.

This document is an acceptance plan, **not** evidence that these scenarios have already passed.
