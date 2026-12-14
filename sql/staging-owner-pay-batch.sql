-- Isolated staging. One transaction for all proposed splits; never approve or send pay.
create function public.green_team_owner_apply_pay_batch(p_day date,p_batches jsonb)
returns integer language plpgsql security definer set search_path = ''
as $batch$
declare
 b jsonb; r record; v_id uuid; v_customer uuid; v_property uuid;
 v_budget numeric; v_jobs uuid[]; v_expected uuid[]; v_actual uuid[];
 v_used uuid[] := array[]::uuid[]; v_total numeric; v_saved integer := 0;
begin
 if (select auth.uid()) is null or not exists(
   select 1 from public.owner_accounts where user_id=(select auth.uid())
 ) then raise exception 'Owner authorization required' using errcode='42501'; end if;
 if p_day is null or jsonb_typeof(p_batches) is distinct from 'array' or jsonb_array_length(p_batches)=0
 then raise exception 'Select a date and preview a budget' using errcode='22023'; end if;
 for b in select value from jsonb_array_elements(p_batches) order by value->>'source_id' loop
  v_id:=(b->>'source_id')::uuid;
  if b->>'source'='pricing' then
   select customer_id,property_id,labor_budget into v_customer,v_property,v_budget
   from public.service_pricing where id=v_id and active is true and labor_period='visit'
    and property_id is null for share;
   if exists(select 1 from public.recurring_pay_rules where customer_id=v_customer and property_id is null and active)
   then raise exception 'A recurring rule now overrides this price. Refresh.' using errcode='40001';end if;
  elsif b->>'source'='rule' then
   select customer_id,property_id,labor_budget into v_customer,v_property,v_budget
   from public.recurring_pay_rules where id=v_id and active is true for share;
  else raise exception 'Unknown budget source' using errcode='22023'; end if;
  if v_customer is null or v_budget is null or v_budget<0 or v_budget is distinct from (b->>'budget')::numeric
  then raise exception 'Budget changed. Refresh and preview again.' using errcode='40001';end if;
  if jsonb_typeof(b->'updates') is distinct from 'array' or jsonb_array_length(b->'updates')=0
  then raise exception 'Empty budget allocation' using errcode='22023';end if;
  select array_agg(x.id order by x.id),sum(x.agreed_pay) into v_expected,v_total
  from jsonb_to_recordset(b->'updates') as x(id uuid,agreed_pay numeric);
  if v_total is distinct from v_budget or v_used && v_expected
  then raise exception 'Overlapping or unbalanced budget' using errcode='22023';end if;
  -- Match the current service round, including the property-specific overrides used by the preview.
  select array_agg(q.id order by q.id) into v_jobs from (
   select j.id from public.jobs j join public.properties p on p.id=j.property_id
   where j.scheduled_date=p_day and p.customer_id=v_customer
    and lower(trim(coalesce(j.status,''))) not in ('canceled','cancelled')
    and (p.id=v_property or (v_property is null and
     not exists(select 1 from public.recurring_pay_rules z where z.active and z.property_id=p.id)
     and not exists(select 1 from public.service_pricing z where z.active and z.property_id=p.id
      and z.labor_period='visit' and z.labor_budget is not null)))
    order by j.id for update of j
  ) q;
  if v_jobs is null or exists(select 1 from public.jobs j where j.id=any(v_jobs)
    and (j.finished_at is not null or lower(trim(j.status))='completed'))
  then raise exception 'Round has changed or closed jobs. Refresh and review.' using errcode='40001';end if;
  select array_agg(q.id order by q.id) into v_actual from (
   select a.id from public.job_assignments a where a.job_id=any(v_jobs)
    and lower(trim(coalesce(a.status,''))) not in ('declined','cancelled','canceled','rejected')
    order by a.id for update
  ) q;
  if v_actual is distinct from v_expected or exists(
    select 1 from unnest(v_jobs) j(job_id) where not exists(
      select 1 from public.job_assignments a where a.job_id=j.job_id and a.id=any(v_expected)))
  then raise exception 'Crew or stops changed. Refresh and preview again.' using errcode='40001';end if;
  for r in select * from jsonb_to_recordset(b->'updates') as u(
   id uuid,job_id uuid,contractor_id uuid,expected_status text,expected_pay numeric,agreed_pay numeric
  ) order by id loop
   if r.agreed_pay is null or r.agreed_pay<0 or round(r.agreed_pay,2)<>r.agreed_pay
   then raise exception 'Invalid split' using errcode='22023';end if;
   if not exists(
    select 1 from public.job_assignments a join public.contractors c on c.id=a.contractor_id
    where a.id=r.id and a.job_id=r.job_id and a.contractor_id=r.contractor_id and c.active is true
     and lower(trim(a.status)) in ('offered','pending') and a.accepted_at is null and a.pay_approved is false
   ) then raise exception 'Assignment locked or worker inactive. Review again.' using errcode='40001';end if;
   perform public.green_team_owner_update_assignment_pay(r.id,r.expected_status,r.expected_pay,false,r.agreed_pay,false);
   v_saved:=v_saved+1;
  end loop;
  v_used:=v_used||v_expected;
 end loop;
 return v_saved;
end;
$batch$;
revoke all on function public.green_team_owner_apply_pay_batch(date,jsonb) from public,anon,authenticated;
grant execute on function public.green_team_owner_apply_pay_batch(date,jsonb) to authenticated;
