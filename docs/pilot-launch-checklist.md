# Green Team HQ — controlled pilot launch checklist

**Status:** review checklist, not approval to deploy. Production remains unchanged until the owner explicitly approves a release. Do not modify live Supabase schema or business records as part of this checklist without separate approval.

## Release blockers

- [ ] Review and explicitly approve `docs/worker-route-sql-review.sql` before applying to the live database. Verify backups, migration permissions, existing RLS and function grants, and rollback strategy.
- [ ] Verify the individual worker route save RPC exists in the intended environment and persists the expected `job_assignments.route_stop_order` values. Check the owner can save, while employees and anonymous users cannot.
- [ ] Complete an end-to-end test in a safe staging environment with representative, non-sensitive data.
- [ ] Confirm owner access, employee access, and password recovery work on a real mobile browser and desktop browser.
- [ ] Review production environment configuration, secrets, domain, TLS, and deployment access.
- [ ] Get explicit owner sign-off before merging the development branch into `main` or deploying production.

## End-to-end pilot script

1. Owner creates a job for a selected day, including customer, property, service and address.
2. Owner assigns one employee to that day. Verify the assignment is **not** copied to future occurrences of a recurring job.
3. Employee signs in and sees only their assigned/offered jobs for the selected day, without customer prices, invoice amounts, payroll, or owner financials.
4. Owner offers a job. Employee can view the offer but cannot record work until assigned/accepted.
5. Owner changes an assignment or reschedules a job while employee has the old route open. Verify employee cannot record work from the stale view and can refresh.
6. Owner saves an individual worker route; employee sees the saved order. Confirm another worker can have a different order on the same date.
7. Employee marks a job started, then completed. Verify the route summary and owner view reflect the activity without duplicates.
8. Owner changes a future recurring-job crew. Verify all other future dates remain unassigned unless manually assigned.
9. Test a day with no jobs, invalid date, failed network request, and a route refresh after a changed assignment.
10. Validate address navigation and printed route from a phone and desktop.

## Operational readiness

- [ ] Confirm employee roster and real customer/property data are accurate.
- [ ] Review backup/restore and recovery procedure; document who can perform a restore.
- [ ] Document how staff should report a problem and the temporary fallback process for dispatching routes.
- [ ] Run automated staging and worker-route SQL checks on the exact release commit.
- [ ] Record pilot findings, severity, fixes, and retest evidence.
- [ ] Owner approves a limited employee pilot before switching the whole business.

## Exit criteria

Pilot is ready only when blockers above are cleared and the owner has approved it. Full launch requires successful real-world pilot testing and explicit production deployment approval.
