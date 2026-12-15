begin;
do $$
declare o uuid:=(select user_id from public.owner_accounts limit 1);
 a jsonb; r jsonb; pid uuid; cid uuid; f text; d date:=make_date(extract(year from now())::int+1,1,31);
begin
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',o::text,true);
 foreach f in array array['weekly','biweekly','monthly'] loop
  a:=public.hq_estimate_intake(jsonb_build_object('customer_name','QA-'||gen_random_uuid(),'address','QA-'||gen_random_uuid(),
   'scope','Private terms','cents',19999,'cadence',f,'rate',case when f='weekly' then 'visit' else 'month15' end));
  a:=public.hq_estimate_owner('link',a);
  r:=public.hq_estimate_review(a->>'token','Approved','QA');
  if r->>'cadence' is distinct from f then raise exception 'customer terms missing';end if;
  r:=public.hq_schedule_estimate(jsonb_build_object('id',a->>'id','revision',(a->>'revision')::int+1,'day',d,'service','QA lawn','instructions','Crew only'));
  select property_id into strict pid from public.jobs where id=(r->>'job_id')::uuid;
  select customer_id into strict cid from public.properties where id=pid;
  if (select count(*) from public.jobs where property_id=pid)<>(case f when 'weekly' then 12 when 'biweekly' then 6 else 3 end)
   or exists(select from public.jobs where property_id=pid and description<>'Crew only') then raise exception 'visit count or privacy %',f;end if;
  if f='monthly' and not exists(select from public.jobs where property_id=pid and scheduled_date=d+interval '2 months') then raise exception 'March anchor';end if;
  if not exists(select from public.service_pricing where property_id=pid and customer_price=199.99 and price_period=case when f='weekly' then 'visit' else 'monthly' end)
  then raise exception 'price';end if;
  if f<>'weekly' and not exists(select from public.customers where id=cid and billing_day=15) then raise exception 'cycle';end if;
 end loop;
end $$;
select 'passed' result;
rollback;
