-- Store terms before approval. Existing approvals stay one-time.
alter table hq_quotes.estimates add column cadence text not null default 'once',
 add column rate text not null default 'once',
 add constraint estimate_terms check((cadence='once' and rate='once') or
  (cadence in ('weekly','biweekly','monthly') and rate in ('visit','month1','month15')));
alter table public.recurring_services add column visit_instructions text;
alter table public.service_pricing add column plan_id uuid references public.recurring_services(id);
create or replace function public.hq_estimate_owner(action text, args jsonb default '{}')
returns jsonb language plpgsql security definer set search_path='' as $$
declare q hq_quotes.estimates; secret text; pid uuid; cid uuid; cname text; addr text;
begin
 if not exists(select from public.owner_accounts where user_id=auth.uid()) then
  raise insufficient_privilege;
 end if;
 if action='list' then
  return coalesce((select jsonb_agg((to_jsonb(e)-'token_hash'-'created_by') order by e.created_at desc)
   from hq_quotes.estimates e),'[]'::jsonb);
 end if;
 if action='save' then
  pid:=(args->>'property_id')::uuid;
  select c.id,c.name,coalesce(nullif(p.address,''),p.property_name,'') into strict cid,cname,addr
  from public.properties p join public.customers c on c.id=p.customer_id where p.id=pid;
  if args->>'id' is null then
   insert into hq_quotes.estimates(property_id,customer_id,customer,address,scope,cents,cadence,rate)
    values(pid,cid,cname,addr,trim(args->>'scope'),(args->>'cents')::int,coalesce(args->>'cadence','once'),coalesce(args->>'rate','once')) returning * into q;
  else
   update hq_quotes.estimates set property_id=pid,customer_id=cid,customer=cname,address=addr,
    cadence=coalesce(args->>'cadence',cadence),rate=coalesce(args->>'rate',rate),scope=trim(args->>'scope'),cents=(args->>'cents')::int,revision=revision+1
    where id=(args->>'id')::uuid and revision=(args->>'revision')::int and status='Draft' returning * into strict q;
  end if;
 elsif action='link' then
  secret:=replace(gen_random_uuid()::text||gen_random_uuid()::text,'-','');
  update hq_quotes.estimates set status='Pending',token_hash=sha256(convert_to(secret,'UTF8')),
   expires_at=now()+interval '14 days',revision=revision+1
   where id=(args->>'id')::uuid and revision=(args->>'revision')::int and status in ('Draft','Pending') returning * into strict q;
 elsif action='withdraw' then
  update hq_quotes.estimates set status='Withdrawn',token_hash=null,revision=revision+1
   where id=(args->>'id')::uuid and revision=(args->>'revision')::int and status in ('Draft','Pending') returning * into strict q;
 else raise exception 'Unknown action';end if;
 return jsonb_build_object('id',q.id,'revision',q.revision,'token',secret);
end $$;
revoke all on function public.hq_estimate_owner(text,jsonb) from public,anon,authenticated;
grant execute on function public.hq_estimate_owner(text,jsonb) to authenticated;

create or replace function public.hq_estimate_review(secret text, decision text default null, signer_name text default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare q hq_quotes.estimates; h bytea;
begin
 if secret is null or secret !~ '^[0-9a-f]{64}$' then return null;end if;
 h:=sha256(convert_to(secret,'UTF8'));
 if decision is null then
  select * into q from hq_quotes.estimates where token_hash=h and expires_at>now();
 elsif decision in ('Approved','Declined') and length(trim(signer_name)) between 2 and 100 then
  update hq_quotes.estimates set status=decision,signer=trim(signer_name),responded_at=now(),revision=revision+1
   where token_hash=h and status='Pending' and expires_at>now() returning * into q;
 else return null;end if;
 if q.id is null then return null;end if;
 return jsonb_build_object('cadence',q.cadence,'rate',q.rate,'scope',q.scope,'address',q.address,'cents',q.cents,'status',q.status,'expires_at',q.expires_at);
end $$;
revoke all on function public.hq_estimate_review(text,text,text) from public,anon,authenticated;
grant execute on function public.hq_estimate_review(text,text,text) to anon,authenticated;
-- One owner transaction for a new property, optional new customer and draft.
create or replace function public.hq_estimate_intake(args jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
 cid uuid:=(args->>'customer_id')::uuid; pid uuid;
 cname text:=trim(args->>'customer_name'); street text:=trim(args->>'address');
begin
 if not exists(select from public.owner_accounts where user_id=auth.uid()) then
  raise insufficient_privilege;
 end if;
 if args->>'id' is not null or args->>'property_id' is not null or nullif(street,'') is null then
  raise exception 'Enter a new service address for this new draft.';
 end if;
 if cid is null then
  if nullif(cname,'') is null then raise exception 'Enter the customer name.';end if;
  perform pg_advisory_xact_lock(101,hashtext(lower(cname)));
  if exists(select from public.customers where lower(trim(name))=lower(cname)) then
   raise exception 'This name is already saved. Choose Existing customer or use a distinct full name.';
  end if;
  insert into public.customers(name,phone,email)
  values(cname,nullif(trim(args->>'phone'),''),nullif(trim(args->>'email'),'')) returning id into cid;
 else
  perform 1 from public.customers where id=cid for key share;
  if not found then raise exception 'Refresh Customers and try again.';end if;
 end if;
 perform pg_advisory_xact_lock(hashtext(lower(street)));
 if exists(select from public.properties where lower(trim(address))=lower(street)
  and (coalesce(trim(city),'')='' or coalesce(trim(args->>'city'),'')='' or lower(trim(city))=lower(trim(args->>'city')))) then
  raise exception 'Address already saved. Choose Existing property or include the unit number.';
 end if;
 insert into public.properties(customer_id,address,city,state,zip_code)
 values(cid,street,nullif(trim(args->>'city'),''),nullif(trim(args->>'state'),''),nullif(trim(args->>'zip_code'),''))
 returning id into pid;
 return public.hq_estimate_owner('save',jsonb_build_object('cadence',args->>'cadence','rate',args->>'rate','property_id',pid,'scope',args->>'scope','cents',args->>'cents'));
end $$;
revoke all on function public.hq_estimate_intake(jsonb) from public,anon,authenticated;
grant execute on function public.hq_estimate_intake(jsonb) to authenticated;
create or replace function hq_schedule.fill_visits(p_id uuid default null)
returns integer language plpgsql set search_path='' as $fill$
declare r record; first_day date; horizon date; stride integer; n integer; total integer:=0;
 local_day date:=(now() at time zone 'America/New_York')::date;
begin
 for r in select * from public.recurring_services
  where active and auto_schedule and frequency in ('weekly','biweekly','monthly')
   and next_service_date is not null and (p_id is null or id=p_id)
  order by id for update loop
  stride:=case when r.frequency='weekly' then 7 else 14 end;
  horizon:=greatest(local_day,r.next_service_date)+83;
  if r.generated_through>=horizon then continue;end if;
  first_day:=greatest(local_day,r.next_service_date,r.generated_through+1);

  -- Do not replace imported stops, holidays the owner moved, or manual work at this property.
  insert into public.jobs(property_id,service_type,scheduled_date,status,description)
   select r.property_id,r.service_type,first_day+offset_days,'Available',coalesce(nullif(r.visit_instructions,''),'Generated from recurring schedule')
   from generate_series(0,horizon-first_day,1) as visits(offset_days)
   where (case when r.frequency='monthly' then
    extract(day from first_day+offset_days)=least(extract(day from r.next_service_date),
    extract(day from date_trunc('month',first_day+offset_days)+interval '1 month - 1 day'))
   else mod(first_day+offset_days-r.next_service_date,stride)=0 end)
   and not exists(select from public.jobs j where j.property_id=r.property_id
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
 if p_frequency is null or p_frequency not in ('weekly','biweekly','monthly') or nullif(trim(p_service),'') is null
  or p_first is null or extract(dow from p_first)::int is distinct from p_weekday or p_active is null
 then raise exception 'Choose weekly, biweekly or monthly and a matching first service date.';end if;
 if sid is not null then
  select * into strict old_plan from public.recurring_services where id=sid for update;
  if old_plan.frequency<>p_frequency and exists(select from public.service_pricing where plan_id=sid and active)
  then raise exception 'Keep the approved service frequency. Pause the schedule for changes.';end if;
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
create or replace view hq_visits.current_plans with (security_invoker=true) as
 select c.id as customer_id,c.billing_day,
 case when count(s.id)>0 and bool_and(s.price_period='monthly' and s.customer_price>0)
  and bool_and(s.plan_id is null or exists(select from public.recurring_services rs where rs.id=s.plan_id and rs.active and rs.next_service_date<=(now() at time zone 'America/New_York')::date))
  and (count(s.id)=1 or count(distinct s.property_id)=count(s.id))
  and bool_and(s.property_id is null or p.customer_id is not distinct from c.id)
 then sum(s.customer_price) end as amount
 from public.customers c
 left join public.service_pricing s on s.customer_id=c.id and s.active and s.customer_price is not null
 left join public.properties p on p.id=s.property_id
 where c.billing_day in (1,15) group by c.id,c.billing_day;
revoke all on hq_visits.current_plans from public,anon,authenticated;

create or replace function public.hq_schedule_estimate(args jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare q hq_quotes.estimates; jid uuid; d date; title text; details text; sid uuid; bill smallint; old_bill smallint;
begin
 if not exists(select from public.owner_accounts where user_id=auth.uid()) then
  raise insufficient_privilege;
 end if;
 select * into strict q from hq_quotes.estimates where id=(args->>'id')::uuid for update;
 if q.status<>'Approved' then raise exception 'Approval is required.';end if;
 if q.job_id is not null then raise exception 'Already scheduled. Refresh Estimates.';end if;
 if q.revision is distinct from (args->>'revision')::int then raise exception 'Refresh Estimates.';end if;
 d:=(args->>'day')::date;
 title:=trim(args->>'service');details:=trim(coalesce(args->>'instructions',''));
 if d is null or not isfinite(d) or d<(now() at time zone 'America/New_York')::date
  or title is null or length(title) not between 1 and 120 or length(details)>1500
  then raise exception 'Check date and crew instructions.';end if;
 perform 1 from public.properties p where p.id=q.property_id and p.customer_id=q.customer_id
  and coalesce(nullif(p.address,''),p.property_name,'')=q.address for update;
 if not found then raise exception 'Customer or service address changed. Review before booking.';end if;
 if exists(select from public.jobs where property_id=q.property_id and scheduled_date=d)
  and (args->>'allow_overlap') is distinct from 'true'
  then raise exception 'There is another visit at this property. Refresh Calendar before booking.';end if;
 if q.cadence<>'once' then
  select billing_day into old_bill from public.customers where id=q.customer_id for update;
  bill:=case q.rate when 'month1' then 1 when 'month15' then 15 else null end;
  if old_bill is not null and old_bill is distinct from bill then raise exception 'Existing subscription has a different billing cycle.';end if;
  if exists(select from public.service_pricing where customer_id=q.customer_id and active and
   (property_id is null or property_id=q.property_id or (customer_price is not null and
   price_period is distinct from case when bill is null then 'visit' else 'monthly' end)))
  then raise exception 'Review existing pricing first. No prices have been overwritten.';end if;
  if exists(select from public.recurring_services where property_id=q.property_id and active)
  then raise exception 'This property already has an active plan.';end if;
  if bill is not null then update public.customers set billing_day=bill where id=q.customer_id;end if;
  insert into public.recurring_services(property_id,service_type,frequency,next_service_date,active,auto_schedule,visit_instructions)
   values(q.property_id,title,q.cadence,d,true,true,details) returning id into sid;
  insert into public.service_pricing(customer_id,property_id,customer_price,price_period,active,plan_id)
   values(q.customer_id,q.property_id,q.cents/100.0,case when bill is null then 'visit' else 'monthly' end,true,sid);
 end if;
 insert into public.jobs(property_id,service_type,description,scheduled_date,status,from_estimate)
 values(q.property_id,title,details,d,'Available',true) returning id into jid;
 if sid is not null then perform hq_schedule.fill_visits(sid);end if;
 update hq_quotes.estimates set job_id=jid,revision=revision+1 where id=q.id;
 return jsonb_build_object('job_id',jid);
end $$;
revoke all on function public.hq_schedule_estimate(jsonb) from public,anon,authenticated;
grant execute on function public.hq_schedule_estimate(jsonb) to authenticated;
