-- Staging only: accepted or assigned jobs must not have pay silently changed.
begin;
create or replace function public.green_team_owner_update_assignment_pay(
 p_assignment_id uuid,p_expected_status text,p_expected_pay numeric,
 p_expected_approved boolean,p_new_pay numeric,p_new_approved boolean
) returns boolean language plpgsql security definer set search_path = ''
as $$
begin
 if (select auth.uid()) is null or not exists(
  select 1 from public.owner_accounts o where o.user_id=(select auth.uid())
 ) then raise exception 'Owner authorization required' using errcode='42501';end if;
 if p_assignment_id is null or p_expected_status is null or p_expected_approved is null
    or p_new_approved is null or p_new_pay < 0 then
   raise exception 'Invalid assignment pay request' using errcode='22023';
 end if;
 update public.job_assignments a
 set agreed_pay=p_new_pay,pay_approved=p_new_approved
 where a.id=p_assignment_id and a.status=p_expected_status
   and lower(trim(a.status)) not in ('accepted','assigned')
   and a.accepted_at is null
   and a.agreed_pay is not distinct from p_expected_pay
   and a.pay_approved=p_expected_approved;
 if not found then raise exception 'Assignment changed or is already accepted; refresh before saving' using errcode='40001';end if;
 return true;
end;
$$;
revoke all on function public.green_team_owner_update_assignment_pay(uuid,text,numeric,boolean,numeric,boolean) from public,anon;
grant execute on function public.green_team_owner_update_assignment_pay(uuid,text,numeric,boolean,numeric,boolean) to authenticated;
commit;