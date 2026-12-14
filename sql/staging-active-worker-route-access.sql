-- Green Team HQ isolated staging. Preserve owner access and historical assignments.
CREATE OR REPLACE FUNCTION public.green_team_is_assigned(p_job_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select (select auth.uid()) is not null and exists(
   select 1 from public.job_assignments a
   join public.contractors c on c.id=a.contractor_id
   where a.job_id=p_job_id and c.active is true and c.user_id=(select auth.uid())
 );
$function$;

CREATE OR REPLACE FUNCTION public.green_team_is_assigned_property(p_property_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select (select auth.uid()) is not null and exists(
   select 1 from public.jobs j
   join public.job_assignments a on a.job_id=j.id
   join public.contractors c on c.id=a.contractor_id
   where j.property_id=p_property_id and c.active is true and c.user_id=(select auth.uid())
 );
$function$;

alter policy staging_worker_identity on public.contractors
 using (active is true and user_id=(select auth.uid()));
alter policy staging_worker_assignments on public.job_assignments
 using (exists(select 1 from public.contractors c where c.id=job_assignments.contractor_id
 and c.active is true and c.user_id=(select auth.uid())));
alter policy staging_worker_activity on public.job_activity
 using (exists(select 1 from public.contractors c where c.id=job_activity.contractor_id
 and c.active is true and c.user_id=(select auth.uid())));
