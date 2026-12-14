-- Green Team HQ staging: worker-specific route order.
-- Apply ONLY after the base schema, owner_accounts and job_assignments exist.
-- Never run against the production project without a separately reviewed release.
begin;

alter table public.job_assignments
  add column if not exists route_stop_order integer;

alter table public.job_assignments
  drop constraint if exists job_assignments_route_stop_order_positive;
alter table public.job_assignments
  add constraint job_assignments_route_stop_order_positive
  check (route_stop_order is null or route_stop_order > 0);

create or replace function public.green_team_save_worker_route(
  p_contractor_id uuid,
  p_day date,
  p_stops jsonb
)
returns integer
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_expected integer;
  v_actual integer;
  v_row record;
begin
  if auth.uid() is null or not exists (
    select 1 from public.owner_accounts oa where oa.user_id = auth.uid()
  ) then
    raise exception 'Owner authorization required' using errcode = '42501';
  end if;
  if p_contractor_id is null or p_day is null
     or p_stops is null or jsonb_typeof(p_stops) <> 'array'
     or jsonb_array_length(p_stops) = 0 then
    raise exception 'Invalid worker route payload';
  end if;
  v_expected := jsonb_array_length(p_stops);
  if v_expected > 500 then raise exception 'Route exceeds maximum stop count'; end if;

  -- Lock the worker's assignment rows for the selected date. The client
  -- must supply EVERY assignment on that worker/date, not a partial subset.
  perform 1 from public.job_assignments a
    join public.jobs j on j.id = a.job_id
    where a.contractor_id = p_contractor_id and j.scheduled_date = p_day
    order by a.id for update of a;

  select count(*) into v_actual
  from public.job_assignments a
  join public.jobs j on j.id = a.job_id
  where a.contractor_id = p_contractor_id and j.scheduled_date = p_day;
  if v_actual <> v_expected then
    raise exception 'Route changed; refresh before saving';
  end if;

  if exists (
    select 1 from jsonb_array_elements(p_stops) s
    where jsonb_typeof(s) <> 'object'
      or not (s ? 'id' and s ? 'expected_order' and s ? 'expected_status')
      or jsonb_typeof(s->'id') <> 'string'
      or jsonb_typeof(s->'expected_status') <> 'string'
      or jsonb_typeof(s->'expected_order') not in ('number','null')
  ) then raise exception 'Invalid stop snapshot'; end if;

  -- Parse IDs safely; malformed UUIDs fail the entire transaction.
  if (select count(distinct (s->>'id')::uuid)
      from jsonb_array_elements(p_stops) s) <> v_expected then
    raise exception 'Duplicate assignment IDs';
  end if;

  for v_row in
    select (s.value->>'id')::uuid as assignment_id,
           case when s.value->>'expected_order' is null then null
                else (s.value->>'expected_order')::integer end as expected_order,
           s.value->>'expected_status' as expected_status,
           s.ordinality::integer as new_order
    from jsonb_array_elements(p_stops) with ordinality as s(value, ordinality)
  loop
    update public.job_assignments a
    set route_stop_order = v_row.new_order
    from public.jobs j
    where a.id = v_row.assignment_id
      and a.job_id = j.id
      and a.contractor_id = p_contractor_id
      and j.scheduled_date = p_day
      and a.status = v_row.expected_status
      and a.route_stop_order is not distinct from v_row.expected_order;
    if not found then
      raise exception 'Stale or unauthorized assignment; refresh route';
    end if;
  end loop;
  return v_expected;
end;
$$;

revoke all on function public.green_team_save_worker_route(uuid,date,jsonb) from public, anon;
grant execute on function public.green_team_save_worker_route(uuid,date,jsonb) to authenticated;
commit;
