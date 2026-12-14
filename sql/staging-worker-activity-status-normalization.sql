-- Staging-only worker activity: match the employee portal's case-insensitive assignment status handling.
-- All writes go through this function; no direct employee INSERT grant.
begin;
create or replace function public.green_team_record_worker_activity(
 p_job_id uuid,p_contractor_id uuid,p_event_type text
) returns uuid
language plpgsql security definer set search_path = ''
as $$
declare v_id uuid; v_status text; v_prior text;
begin
 if (select auth.uid()) is null or p_job_id is null or p_contractor_id is null
    or p_event_type not in ('started','completed') then
   raise exception 'Invalid activity request' using errcode='22023';
 end if;
 if not exists(
   select 1 from public.contractors c where c.id=p_contractor_id
     and c.user_id=(select auth.uid()) and c.active=true
 ) then
   raise exception 'Worker authorization required' using errcode='42501';
 end if;
 select j.status into v_status from public.jobs j
 join public.job_assignments a on a.job_id=j.id
 where j.id=p_job_id and a.contractor_id=p_contractor_id
   and lower(trim(a.status)) in ('accepted','assigned')
 for update of j;
 if not found or lower(coalesce(v_status,'')) in ('cancelled','canceled','completed') then
   raise exception 'Job is not available for worker activity' using errcode='42501';
 end if;
 select a.event_type into v_prior from public.job_activity a
 where a.job_id=p_job_id and a.contractor_id=p_contractor_id
 order by a.created_at desc,a.id desc limit 1;
 if v_prior='completed' or v_prior=p_event_type then
   raise exception 'Activity already recorded' using errcode='23505';
 end if;
 insert into public.job_activity(job_id,contractor_id,event_type)
 values(p_job_id,p_contractor_id,p_event_type) returning id into v_id;
 return v_id;
end;
$$;
revoke all on function public.green_team_record_worker_activity(uuid,uuid,text) from public,anon;
grant execute on function public.green_team_record_worker_activity(uuid,uuid,text) to authenticated;
commit;
