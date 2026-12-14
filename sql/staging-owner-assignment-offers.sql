-- Staging only: owner-managed crew offers without direct assignment table write grants.
begin;
create or replace function public.green_team_owner_create_assignment(
 p_job_id uuid,p_contractor_id uuid,p_pay numeric,p_approved boolean
) returns uuid language plpgsql security definer set search_path='' as $$
declare v_id uuid;
begin
 if (select auth.uid()) is null or not exists(select 1 from public.owner_accounts where user_id=(select auth.uid()))
 then raise exception 'Owner authorization required' using errcode='42501';end if;
 if p_job_id is null or p_contractor_id is null or p_approved is null or p_pay < 0
 then raise exception 'Invalid offer' using errcode='22023';end if;
 perform 1 from public.jobs where id=p_job_id for update;
 if not found then raise exception 'Job not found';end if;
 if not exists(select 1 from public.contractors where id=p_contractor_id and active=true)
 then raise exception 'Worker unavailable';end if;
 if exists(select 1 from public.job_assignments where job_id=p_job_id and contractor_id=p_contractor_id)
 then raise exception 'Assignment already exists' using errcode='23505';end if;
 insert into public.job_assignments(job_id,contractor_id,status,agreed_pay,pay_approved)
 values(p_job_id,p_contractor_id,'Offered',p_pay,p_approved) returning id into v_id;
 return v_id;
end;$$;
create or replace function public.green_team_owner_remove_unaccepted_offer(
 p_assignment_id uuid,p_expected_status text
) returns boolean language plpgsql security definer set search_path='' as $$
begin
 if (select auth.uid()) is null or not exists(select 1 from public.owner_accounts where user_id=(select auth.uid()))
 then raise exception 'Owner authorization required' using errcode='42501';end if;
 if p_assignment_id is null or p_expected_status is null then raise exception 'Invalid removal';end if;
 delete from public.job_assignments where id=p_assignment_id and status=p_expected_status
  and lower(status) not in ('accepted','assigned') and accepted_at is null
  and agreed_pay is null and pay_approved=false;
 if not found then raise exception 'Offer changed; refresh before removal' using errcode='40001';end if;
 return true;
end;$$;
revoke all on function public.green_team_owner_create_assignment(uuid,uuid,numeric,boolean) from public,anon;
revoke all on function public.green_team_owner_remove_unaccepted_offer(uuid,text) from public,anon;
grant execute on function public.green_team_owner_create_assignment(uuid,uuid,numeric,boolean) to authenticated;
grant execute on function public.green_team_owner_remove_unaccepted_offer(uuid,text) to authenticated;
commit;