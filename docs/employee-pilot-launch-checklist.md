# Green Team HQ — employee pilot launch checklist

This checklist is for a **controlled pilot**, not a production launch. Do not use real employee or customer records in test environments without authorization.

## Release gate
- [ ] All GitHub Actions checks pass on the development branch.
- [ ] Review database migrations, row-level security, and role permissions.
- [ ] Confirm employees can see **only their own assigned routes**, with no customer billing, employee pay, or owner financial data.
- [ ] Verify the owner can change worker assignments **daily**, including on the same date.
- [ ] Verify biweekly recurring services continue throughout the year and can be reassigned without altering their recurrence.
- [ ] Test a worker with no assigned stops, an offered stop, a canceled stop, and a completed stop.
- [ ] Confirm employee activity submissions cannot be duplicated by repeated taps.
- [ ] Verify refresh after app return and network reconnection, including during an activity submission.
- [ ] Verify failed route loads never display stale assignments as current.
- [ ] Test on a Windows desktop and at least one employee phone browser; no push notifications are required.
- [ ] Confirm backup/rollback procedure and owner approval before touching production.

## Suggested pilot sequence
1. Owner verifies next-day routes in the development/staging environment.
2. Select one employee and a small set of test stops.
3. Change one assignment and its stop order while the employee portal is open.
4. Have the employee leave the browser and return; verify the refreshed route.
5. Simulate loss and restoration of connectivity; verify the warning and recovery.
6. Submit one activity and check that it appears once in the owner view.
7. Record defects and resolve them before expanding the pilot.

## Stop conditions
Pause the pilot for cross-employee data exposure, financial data exposure, missing or duplicated work records, incorrect daily assignments, or inability to confirm the saved route.

**Status:** Checklist only. Completion is not asserted; production and live business data remain unchanged.
