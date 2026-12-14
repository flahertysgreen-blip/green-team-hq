-- Staging only: employee can accept their own offered job, without payroll access.
begin;
create or replace function public.green_team_worker_accept_offer(p_assignment_id uuid)
returns boolean language plpgsql security definer set search_path='' as $$
declare v_worker uuid;
begin
 if (select auth.uid()) is null or p_assignment_id is null then
   raise exception 'Sign in to accept an offer' using errcode='42501';
 end if;
 select id into v_worker from public.contractors
 where user_id=(select auth.uid()) and active=true limit 1;
 if v_worker is null then raise exception 'Active employee account required' using errcode='42501';end if;
 update public.job_assignments a set status='Accepted',accepted_at=now()
 where a.id=p_assignment_id and a.contractor_id=v_worker
   and lower(trim(a.status))='offered' and a.accepted_at is null
   and exists(select 1 from public.jobs j where j.id=a.job_id
     and lower(coalesce(j.status,'')) not in ('canceled','cancelled','completed'));
 if not found then raise exception 'Offer unavailable; refresh your route' using errcode='40001';end if;
 return true;
end;$$;
revoke all on function public.green_team_worker_accept_offer(uuid) from public,anon;
grant execute on function public.green_team_worker_accept_offer(uuid) to authenticated;
commit;