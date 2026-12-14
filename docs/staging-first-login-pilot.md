# Green Team HQ — first real-login staging pilot

**Environment:** Supabase staging project `novcnpbzdoqjjixrctuh` and Vercel preview from `staging-isolated`. Do not use production credentials, customer records, or payroll data.

## Prerequisites
1. Create **two separate staging Auth users** using the Supabase staging Auth administration UI: one owner and one fictional employee. Send password setup invitations through the provider; never store passwords in the repository or paste them into support messages.
2. In staging only, add the owner's Auth UUID to `public.owner_accounts.user_id`.
3. In staging only, create a fictional active `public.contractors` record with `user_id` equal to the employee's Auth UUID. Do **not** put the employee in `owner_accounts`.
4. As the owner, create a fictional customer, property with address, and a future-dated job. Use an unmistakable test name such as `STAGING TEST — DO NOT SERVICE`. No real addresses or personal information.
5. In the owner dashboard, offer that job to the fictional employee with a fictional proposed pay amount. Verify the owner dashboard shows it as **awaiting acceptance**.

## Role and workflow checks
- [ ] Employee cannot log in using the owner dashboard as an owner.
- [ ] Employee sees only their own offered job and address, not owner pricing, payroll, or other customers.
- [ ] Employee clicks **Accept this job**; the job becomes actionable on refresh.
- [ ] A second click or replay of the same acceptance request fails safely.
- [ ] Employee marks the job started, then completed; duplicate events are rejected.
- [ ] Owner sees the accepted assignment and recorded activity after refresh.
- [ ] Owner cannot change agreed pay on an accepted assignment.
- [ ] Owner can withdraw a separate, unaccepted paid offer.
- [ ] Employee cannot access a job offered only to a different worker.
- [ ] Worker route ordering remains consistent after refresh.
- [ ] The dashboard correctly distinguishes unassigned, offered, and accepted jobs.
- [ ] Employee sign-out clears private route information.
- [ ] No production database, customer, or payroll records were changed.

## Go/no-go
**NO-GO** if either role can see unauthorized data, an employee can modify pay, accepted jobs disappear, the route displays another worker's jobs, or the offer/activity workflow fails. Keep billing in Lawn Buddy until independently validated.

After testing, delete the fictional pilot records and staging Auth accounts using authorized staging administration. Preserve test results without credentials.
