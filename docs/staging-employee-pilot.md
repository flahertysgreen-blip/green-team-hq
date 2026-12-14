# Green Team HQ employee pilot

**Staging only · December 14, 2026**  
[Owner dashboard](https://green-team-hq-git-staging-isolated-flaherty-s-green-team.vercel.app/) · [Employee route](https://green-team-hq-git-staging-isolated-flaherty-s-green-team.vercel.app/employee.html)

Use the stable branch address above. An older deployment address may still display a previous build. Keep Lawn Buddy as the live schedule and billing record during the pilot.

## Pilot checklist

| Check | Evidence to collect | Current status |
| --- | --- | --- |
| Owner recovery | Newest email returns to the staging reset form, the new password works, the owner dashboard loads | Live test pending |
| Employee access | One active employee signs in on a separate device with their own account | No employee linked yet |
| Daily assignments | An unaccepted test offer moves between two workers. The former worker loses the stop on refresh | Database test passed. Two-device test pending |
| Employee updates | Accept, start and complete a visit. Refresh the owner crew view | Simulated browser and staging database tests passed separately |
| Thursday close | Compare worker totals and pending items with the same dates in the current payroll record | Sample checks passed. Parallel review pending |
| Invoice review | Match a monthly subscription, a per-visit price and an existing invoice to the billing record | Sample checks passed. Parallel review pending |

## First sign-in

1. Open the owner dashboard above in the browser where the preview is authorized. A Vercel access prompt is separate from Green Team HQ sign-in.
2. If recovery is needed, request one reset. Open the newest email in that browser. A rate-limit message means no new email was sent.
3. Confirm the new-password form opens and verify access after signing out and back in. If the old login reappears, record the time and hostname only. Keep the full email link, tokens and password private.
4. In Launch readiness, verify that the pilot worker is active and linked. Use a separate browser profile or device for employee sign-in. Check preview access before starting a route.

## Test a day

- Use synthetic properties and jobs. Assign only the people working that day. Refresh the employee route after changing the roster.
- If using a shared budget, preview it before offers are accepted. Confirm the service date, eligible stops, worker totals and any skipped rounds. Saving a split proposes amounts. Approval is separate.
- Review pay before acceptance. Accepted or assigned work is locked against normal pay edits. Flag an unresolved entry for owner review and keep the original assignment intact.
- Record start and completion as the worker. Verify only assigned stops appear and that no customer prices, invoices or payroll details are shown. Reconnect after going offline and verify the latest route loads.
- On the owner screen, refresh crew progress. Check all workers and the service date before changing the official job status to Completed.

## Thursday close and billing

- Select the closing Thursday. The period starts the previous Friday and runs through Thursday night in Florida time. Payday is the following Friday. The preview does not transfer money or freeze records.
- Review missing workers, pending or locked pay, and employee completion reports on jobs that are still open. When no completion timestamp exists, the scheduled date determines the payroll week.
- In Billing review, verify the month and the 1st or 15th against Lawn Buddy. Check the property address and review duplicate, voided, mismatched or missing invoice links. A customer-wide price may cover multiple stops.
- Billing drafts are temporary. Export any needed worksheet before signing out. This screen does not submit invoices or collect payments.

## Development verification

Branch `staging-isolated` uses Supabase project `novcnpbzdoqjjixrctuh`. Run `node --test tests/*.cjs` from the repository root. Chrome checks require a Chrome installation. Verify pass and skip counts. These browser checks use simulated responses.

For an authorized staging database test, run each SQL test as one complete transaction including its final rollback. Both require a staging owner. Keep them out of production.

- [Worker access and reassignment](../tests/staging-worker-access-rollback.sql)
- [Shared-budget allocation and rollback](../tests/staging-owner-pay-batch-rollback.sql)

Before a live cutover, verify email delivery, preview access, crew sign-in, migration counts, pricing, and a full parallel payroll and billing review. Resolve discrepancies before relying on HQ for those workflows.
