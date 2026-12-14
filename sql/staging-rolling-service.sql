-- Isolated staging. Existing plans stay manual until explicitly enabled by the owner.
create extension if not exists pg_cron;
alter table public.recurring_services
 add column if not exists auto_schedule boolean not null default false,
 add column if not exists generated_through date;
create unique index if not exists hq_one_rolling_mowing_plan
 on public.recurring_services(property_id) where active and auto_schedule;
create schema if not exists hq_schedule;
revoke all on schema hq_schedule from public,anon,authenticated;

create or replace function hq_schedule.fill_visits(p_id uuid default null)
returns integer language plpgsql set search_path='' as $fill$
declare r record; first_day date; horizon date; stride integer; n integer; total integer:=0;
 local_day date:=(now() at time zone 'America/New_York')::date;
begin
 for r in select * from public.recurring_services
  where active and auto_schedule and frequency in ('weekly','biweekly')
   and next_service_date is not null and (p_id is null or id=p_id)
  order by id for update loop
  stride:=case when r.frequency='weekly' then 7 else 14 end;
  horizon:=greatest(local_day,r.next_service_date)+83;
  if r.generated_through>=horizon then continue;end if;
  first_day:=greatest(local_day,r.next_service_date,r.generated_through+1);
  first_day:=first_day+mod(stride-mod(first_day-r.next_service_date,stride),stride);
  -- Do not replace imported stops, holidays the owner moved, or manual work at this property.
  insert into public.jobs(property_id,service_type,scheduled_date,status,description)
   select r.property_id,r.service_type,first_day+offset_days,'Available','Generated from recurring schedule'
   from generate_series(0,horizon-first_day,stride) as visits(offset_days)
   where not exists(select from public.jobs j where j.property_id=r.property_id
     and j.scheduled_date=first_day+offset_days)
   on conflict (property_id,scheduled_date,lower(btrim(service_type)))
     where description='Generated from recurring schedule' and scheduled_date is not null do nothing;
  get diagnostics n=row_count;
  total:=total+n;
  update public.recurring_services set generated_through=horizon where id=r.id;
 end loop;
 return total;
end $fill$;
revoke all on function hq_schedule.fill_visits(uuid) from public,anon,authenticated;

create or replace function public.green_team_save_rolling_service(
 p_property_id uuid, p_service text, p_frequency text, p_first date, p_weekday int,
 p_customer jsonb default null,p_schedule_id uuid default null,p_active boolean default true)
returns jsonb language plpgsql security definer set search_path='' as $save$
declare
 uid uuid:=(select auth.uid()); cid uuid; pid uuid:=p_property_id; sid uuid:=p_schedule_id;
 local_day date:=(now() at time zone 'America/New_York')::date;
 old_plan public.recurring_services%rowtype; created_count integer;
begin
 if uid is null or not exists(select from public.owner_accounts where user_id=uid)
 then raise exception 'Owner access required' using errcode='42501';end if;
 if p_frequency is null or p_frequency not in ('weekly','biweekly') or nullif(trim(p_service),'') is null
  or p_first is null or extract(dow from p_first)::int is distinct from p_weekday or p_active is null
 then raise exception 'Choose weekly or biweekly and a matching first service date.';end if;
 if sid is not null then
  select * into strict old_plan from public.recurring_services where id=sid for update;
  if old_plan.property_id is distinct from pid then raise exception 'Keep the original property when editing a plan.';end if;
 end if;
 if p_first<local_day and (sid is null or old_plan.next_service_date is distinct from p_first)
 then raise exception 'Choose today or a later first service date.';end if;
 if p_customer is not null then
  if sid is not null or pid is not null or nullif(trim(p_customer->>'name'),'') is null
   or nullif(trim(p_customer->>'address'),'') is null then raise exception 'Enter a new customer and service address.';end if;
  perform pg_advisory_xact_lock(hashtext(lower(trim(p_customer->>'address'))));
  if exists(select from public.properties where lower(trim(address))=lower(trim(p_customer->>'address')))
  then raise exception 'This address already exists. Check Customers and schedule the saved property instead.';end if;
  insert into public.customers(name,phone,email,notes)
   values(trim(p_customer->>'name'),nullif(p_customer->>'phone',''),nullif(p_customer->>'email',''),nullif(p_customer->>'notes','')) returning id into cid;
  insert into public.properties(customer_id,address,city,state,zip_code)
   values(cid,trim(p_customer->>'address'),nullif(p_customer->>'city',''),nullif(p_customer->>'state',''),nullif(p_customer->>'zip_code','')) returning id into pid;
  if p_customer->>'customer_price' is not null or p_customer->>'labor_budget' is not null then
   if (p_customer->>'customer_price')::numeric<0 or (p_customer->>'labor_budget')::numeric<0 then raise exception 'Amounts cannot be negative.';end if;
   insert into public.service_pricing(customer_id,customer_price,price_period,labor_budget,labor_period,active)
    values(cid,(p_customer->>'customer_price')::numeric,p_customer->>'price_period',(p_customer->>'labor_budget')::numeric,p_customer->>'labor_period',true);
  end if;
 end if;
 perform 1 from public.properties where id=pid for update;
 if not found then raise exception 'Choose a valid service address.';end if;
 if p_active and exists(select from public.recurring_services where property_id=pid and active
     and (auto_schedule or lower(trim(service_type))=lower(trim(p_service))) and id is distinct from sid)
 then raise exception 'An active plan already exists. Edit the existing schedule.';end if;
 if sid is null then
  insert into public.recurring_services(property_id,service_type,frequency,next_service_date,active,auto_schedule)
   values(pid,trim(p_service),p_frequency,p_first,p_active,true) returning id into sid;
 else
  update public.recurring_services set service_type=trim(p_service),frequency=p_frequency,next_service_date=p_first,
   active=p_active,auto_schedule=true,
   generated_through=case when frequency=p_frequency and next_service_date=p_first then generated_through end
   where id=sid;
 end if;
 created_count:=hq_schedule.fill_visits(sid);
 return jsonb_build_object('schedule_id',sid,'property_id',pid,'created',created_count);
end $save$;
revoke all on function public.green_team_save_rolling_service(uuid,text,text,date,int,jsonb,uuid,boolean) from public,anon,authenticated;
grant execute on function public.green_team_save_rolling_service(uuid,text,text,date,int,jsonb,uuid,boolean) to authenticated;
select cron.schedule('hq-staging-fill-visits','15 6 * * *','select hq_schedule.fill_visits()');
