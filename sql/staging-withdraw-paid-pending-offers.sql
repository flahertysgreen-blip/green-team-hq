-- Staging only: owner may withdraw a pending offer even when proposed pay is populated.
-- Accepted or assigned work remains protected.
begin;
create or replace function public.green_team_owner_remove_unaccepted_offer(
 p_assignment_id uuid,p_expected_status text
) returns boolean language plpgsql security definer set search_path='' as $$
begin
 if (select auth.uid()) is null or not exists(
   select 1 from public.owner_accounts where user_id=(select auth.uid())
 ) then raise exception 'Owner authorization required' using errcode='42501';end if;
 if p_assignment_id is null or lower(trim(coalesce(p_expected_status,''))) not in ('offered','pending')
 then raise exception 'Invalid offer removal' using errcode='22023';end if;
 delete from public.job_assignments
 where id=p_assignment_id and status=p_expected_status
   and lower(trim(status)) in ('offered','pending')
   and accepted_at is null;
 if not found then raise exception 'Offer changed or was accepted; refresh before removal' using errcode='40001';end if;
 return true;
end;$$;
revoke all on function public.green_team_owner_remove_unaccepted_offer(uuid,text) from public,anon;
grant execute on function public.green_team_owner_remove_unaccepted_offer(uuid,text) to authenticated;
commit;