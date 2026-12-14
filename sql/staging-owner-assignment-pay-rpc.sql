-- Staging: owner-only assignment pay RPC, preserving worker-safe column grants.
-- Requires base schema; no production data accessed.
begin;
create or replace function public.green_team_owner_assignment_pay()
returns table(id uuid, agreed_pay numeric, pay_approved boolean)
language sql stable security definer set search_path = ''
as $$
  select a.id, a.agreed_pay, a.pay_approved
  from public.job_assignments a
  where (select auth.uid()) is not null
    and exists (
      select 1 from public.owner_accounts o
      where o.user_id = (select auth.uid())
    )
  order by a.id;
$$;
revoke all on function public.green_team_owner_assignment_pay() from public, anon;
grant execute on function public.green_team_owner_assignment_pay() to authenticated;
commit;
