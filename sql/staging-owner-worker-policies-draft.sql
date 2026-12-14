-- Staging-only access policies. Owner may manage business data.
-- Workers may read their own identity, assignments, jobs and job properties.
-- No worker access to customer contacts, prices, invoices or approved pay.
begin;
create or replace function public.green_team_is_owner()
returns boolean language sql stable security definer
set search_path = ''
as $$
 select (select auth.uid()) is not null and exists (
  select 1 from public.owner_accounts where user_id = (select auth.uid())
 );
$$;
revoke all on function public.green_team_is_owner() from public, anon;
grant execute on function public.green_team_is_owner() to authenticated;

create or replace function public.green_team_is_assigned(p_job_id uuid)
returns boolean language sql stable security definer
set search_path = ''
as $$
 select (select auth.uid()) is not null and exists (
  select 1 from public.job_assignments a
  join public.contractors c on c.id = a.contractor_id
  where a.job_id = p_job_id and c.user_id = (select auth.uid())
 );
$$;
revoke all on function public.green_team_is_assigned(uuid) from public, anon;
grant execute on function public.green_team_is_assigned(uuid) to authenticated;

create or replace function public.green_team_is_assigned_property(p_property_id uuid)
returns boolean language sql stable security definer
set search_path = ''
as $$
 select (select auth.uid()) is not null and exists (
  select 1 from public.jobs j
  join public.job_assignments a on a.job_id = j.id
  join public.contractors c on c.id = a.contractor_id
  where j.property_id = p_property_id and c.user_id = (select auth.uid())
 );
$$;
revoke all on function public.green_team_is_assigned_property(uuid) from public, anon;
grant execute on function public.green_team_is_assigned_property(uuid) to authenticated;

create policy staging_owner_account_self on public.owner_accounts
for select to authenticated using (user_id = (select auth.uid()));
create policy staging_owner_contractors on public.contractors
for all to authenticated using ((select public.green_team_is_owner()))
with check ((select public.green_team_is_owner()));
create policy staging_worker_own_contractors on public.contractors
for select to authenticated using (user_id = (select auth.uid()));
create policy staging_owner_customers on public.customers
for all to authenticated using ((select public.green_team_is_owner()))
with check ((select public.green_team_is_owner()));
create policy staging_owner_properties on public.properties
for all to authenticated using ((select public.green_team_is_owner()))
with check ((select public.green_team_is_owner()));
create policy staging_worker_assigned_properties on public.properties
for select to authenticated using (public.green_team_is_assigned_property(id));
create policy staging_owner_jobs on public.jobs
for all to authenticated using ((select public.green_team_is_owner()))
with check ((select public.green_team_is_owner()));
create policy staging_worker_assigned_jobs on public.jobs
for select to authenticated using (public.green_team_is_assigned(id));
create policy staging_owner_assignments on public.job_assignments
for all to authenticated using ((select public.green_team_is_owner()))
with check ((select public.green_team_is_owner()));
create policy staging_worker_own_assignments on public.job_assignments
for select to authenticated using (exists (
 select 1 from public.contractors c where c.id=contractor_id and c.user_id=(select auth.uid())
));
create policy staging_owner_activity on public.job_activity
for all to authenticated using ((select public.green_team_is_owner()))
with check ((select public.green_team_is_owner()));
create policy staging_worker_own_activity on public.job_activity
for select to authenticated using (exists (
 select 1 from public.contractors c where c.id=contractor_id and c.user_id=(select auth.uid())
));
create policy staging_owner_pricing on public.service_pricing
for all to authenticated using ((select public.green_team_is_owner()))
with check ((select public.green_team_is_owner()));
create policy staging_owner_invoices on public.invoices
for all to authenticated using ((select public.green_team_is_owner()))
with check ((select public.green_team_is_owner()));

-- Prevent workers reading agreed_pay and pay_approved through the assignments table.
-- PostgREST requires SELECT column grants in addition to row policies.
revoke all on public.owner_accounts, public.contractors, public.customers,
 public.properties, public.jobs, public.job_assignments, public.job_activity,
 public.service_pricing, public.invoices from anon;
revoke all on public.job_assignments from authenticated;
grant select(id,job_id,contractor_id,status,accepted_at,created_at,route_stop_order)
 on public.job_assignments to authenticated;
-- Owner needs full assignment access, but column grants are role-wide:
-- use owner-only SECURITY DEFINER RPC for pay reads/writes, never a broad grant.
grant select,insert,update,delete on public.owner_accounts, public.contractors,
 public.customers, public.properties, public.jobs, public.job_activity,
 public.service_pricing, public.invoices to authenticated;
commit;
