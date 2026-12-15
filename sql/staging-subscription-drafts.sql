-- Staging only. These snapshots have no payment provider or delivery side effects.
alter table public.jobs add column completion_reported_at timestamptz;
create function hq_visits.mark_reported() returns trigger language plpgsql set search_path='' as $$
begin
 if new.status='Completed' then
  if tg_op='INSERT' or old.status is distinct from 'Completed' then new.completion_reported_at:=clock_timestamp();
  else new.completion_reported_at:=old.completion_reported_at;end if;
 else new.completion_reported_at:=null;end if;
 return new;
end $$;
revoke all on function hq_visits.mark_reported() from public,anon,authenticated;
create trigger owner_reports_visit before insert or update on public.jobs for each row execute function hq_visits.mark_reported();

create table hq_visits.monthly_drafts(
 customer_id uuid references public.customers(id) on delete cascade,
 cycle date not null, bill_day smallint not null check(bill_day in (1,15)),
 amount numeric(12,2) not null check(amount>0), prepared_at timestamptz not null default now(),
 primary key(customer_id,cycle)
);
alter table hq_visits.monthly_drafts enable row level security;
revoke all on hq_visits.monthly_drafts from public,anon,authenticated;

-- A customer-wide price and property overrides cannot safely be added together.
create view hq_visits.current_plans with (security_invoker=true) as
 select c.id as customer_id,c.billing_day,
 case when count(s.id)>0 and bool_and(s.price_period='monthly' and s.customer_price>0)
  and (count(s.id)=1 or count(distinct s.property_id)=count(s.id))
  and bool_and(s.property_id is null or p.customer_id is not distinct from c.id)
 then sum(s.customer_price) end as amount
 from public.customers c
 left join public.service_pricing s on s.customer_id=c.id and s.active and s.customer_price is not null
 left join public.properties p on p.id=s.property_id
 where c.billing_day in (1,15) group by c.id,c.billing_day;
revoke all on hq_visits.current_plans from public,anon,authenticated;

create function hq_visits.prepare_monthly(d date default (now() at time zone 'America/New_York')::date)
returns int language plpgsql set search_path='' as $$
declare n int;
begin
 insert into hq_visits.monthly_drafts(customer_id,cycle,bill_day,amount)
 select customer_id,date_trunc('month',d)::date,billing_day,amount from hq_visits.current_plans
 where billing_day=extract(day from d) and amount>0
 on conflict(customer_id,cycle) do nothing;
 get diagnostics n=row_count;
 return n;
end $$;
revoke all on function hq_visits.prepare_monthly(date) from public,anon,authenticated;
select cron.schedule('hq-staging-monthly-preview','0 13,22 1,15 * *','select hq_visits.prepare_monthly()');

create function public.hq_monthly_review(period_start date)
returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if public.green_team_is_owner() is not true then raise insufficient_privilege;end if;
 return coalesce((select jsonb_agg(jsonb_build_object('customer',c.name,'id',c.id,'day',coalesce(d.bill_day,p.billing_day),
 'amount',coalesce(d.amount,p.amount),'state',case
 when d.customer_id is not null and (p.amount is distinct from d.amount or p.billing_day is distinct from d.bill_day)
 then 'Changed · review before billing'
 when d.customer_id is not null then 'Draft only · unsent'
 when p.amount is null then 'Check monthly prices'
 when period_start+p.billing_day-1 < (now() at time zone 'America/New_York')::date then 'No draft · review'
 else 'Planned' end) order by c.name)
 from hq_visits.current_plans p full join
 (select * from hq_visits.monthly_drafts where cycle=period_start) d using(customer_id)
 join public.customers c on c.id=coalesce(p.customer_id,d.customer_id)),'[]'::jsonb);
end $$;
revoke all on function public.hq_monthly_review(date) from public,anon,authenticated;
grant execute on function public.hq_monthly_review(date) to authenticated;
create or replace function public.hq_visit_owner(visit uuid,action text default 'view',selected uuid[] default null,amount_cents integer default null,expected_day integer default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare j public.jobs; secret text; stamp timestamptz; cid uuid; cycle smallint;
begin
 if public.green_team_is_owner() is not true or auth.uid() is null then raise insufficient_privilege;end if;
 select * into strict j from public.jobs where id=visit for update;
 if action='revoke' then delete from hq_visits.reports where job_id=visit;return 'true'::jsonb;end if;
 select customer_id into strict cid from public.properties where id=j.property_id;
 select billing_day into cycle from public.customers where id=cid for share;
 select coalesce(j.finished_at,max(created_at),j.completion_reported_at) into stamp from public.job_activity where job_id=visit and event_type='completed';
 if action='view' then
  return jsonb_build_object('stamp',stamp,'day',cycle,'customer',cid,'property',j.property_id,
   'expires',(select expires from hq_visits.reports where job_id=visit),
   'photos',coalesce((select jsonb_agg(jsonb_build_object('id',id,'jpeg',encode(jpeg,'base64')) order by uploaded)
   from hq_visits.photos where job_id=visit and property_id=j.property_id),'[]'::jsonb));
 end if;
 if action is distinct from 'share' or stamp is null or lower(j.status) in ('cancelled','canceled')
  or coalesce(cardinality(selected),0)=0 or cardinality(selected)<>(select count(*) from hq_visits.photos
   where job_id=visit and property_id=j.property_id and id=any(selected)) then raise exception 'Check visit and photos.';end if;
 if cycle is distinct from expected_day then raise exception 'Refresh billing day before sharing.';end if;
 if cycle is null then
  if amount_cents is null or amount_cents not between 1 and 99999999 then raise exception 'Confirm per-visit amount.';end if;
  if exists(select from public.service_pricing where customer_id=cid and (property_id is null or property_id=j.property_id) and active and price_period='monthly')
  then raise exception 'Set the subscription day in Edit customer first.';end if;
  if exists(select from public.invoices where job_id=visit) then raise exception 'An invoice already exists. Review Billing.';end if;
 elsif amount_cents is not null then raise exception 'Subscription visits have no charge today.';end if;
 secret:=replace(gen_random_uuid()::text||gen_random_uuid()::text,'-','');
 delete from hq_visits.reports where job_id=visit;
 insert into hq_visits.reports values(visit,j.property_id,cid,stamp,cycle,amount_cents,selected,sha256(convert_to(secret,'UTF8')),now()+interval '30 days');
 return jsonb_build_object('token',secret);
end $$;
revoke all on function public.hq_visit_owner(uuid,text,uuid[],integer,integer) from public,anon,authenticated;
grant execute on function public.hq_visit_owner(uuid,text,uuid[],integer,integer) to authenticated;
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
  insert into public.customers(name,phone,email,notes,billing_day)
   values(trim(p_customer->>'name'),nullif(p_customer->>'phone',''),nullif(p_customer->>'email',''),nullif(p_customer->>'notes',''),(p_customer->>'billing_day')::smallint) returning id into cid;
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
