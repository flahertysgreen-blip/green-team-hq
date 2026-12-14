-- Staging-only global daily job route ordering RPC.
-- Kept separate from worker-specific assignment route ordering.
begin;
create or replace function public.green_team_save_route_order(p_day date,p_stops jsonb)
returns integer language plpgsql security invoker set search_path=''
as $$
declare item jsonb; n integer; i integer:=0; changed integer; j_id uuid;
 old_order integer; existing_day date;
begin
 if (select auth.uid()) is null or not (select public.green_team_is_owner()) then
  raise exception 'Owner access required' using errcode='42501';
 end if;
 if p_day is null or p_stops is null or jsonb_typeof(p_stops)<>'array' then raise exception 'Invalid route payload';end if;
 n:=jsonb_array_length(p_stops);
 if n<1 or n>1000 then raise exception 'Invalid route length';end if;
 if (select count(distinct x->>'id') from jsonb_array_elements(p_stops) x)<>n then raise exception 'Duplicate route stops';end if;
 perform 1 from public.jobs where scheduled_date=p_day order by id for update;
 if (select count(*) from public.jobs where scheduled_date=p_day)<>n then
  raise exception 'Route changed; refresh before saving' using errcode='40001';end if;
 for item in select value from jsonb_array_elements(p_stops) loop
  if jsonb_typeof(item)<>'object' or not(item?'id') or not(item?'expected_order') then raise exception 'Invalid stop data';end if;
  j_id:=(item->>'id')::uuid;
  select route_stop_order,scheduled_date into old_order,existing_day from public.jobs where id=j_id;
  if not found or existing_day is distinct from p_day or old_order is distinct from (item->>'expected_order')::integer then
   raise exception 'Route changed; refresh before saving' using errcode='40001';end if;
 end loop;
 for item in select value from jsonb_array_elements(p_stops) loop
  i:=i+1;update public.jobs set route_stop_order=i where id=(item->>'id')::uuid and scheduled_date=p_day;
  get diagnostics changed=row_count;
  if changed<>1 then raise exception 'Route changed; refresh before saving' using errcode='40001';end if;
 end loop;
 return n;
end;$$;
revoke all on function public.green_team_save_route_order(date,jsonb) from public,anon;
grant execute on function public.green_team_save_route_order(date,jsonb) to authenticated;
commit;