create function hq_schedule.biweekly_draft(jid uuid) returns integer
language plpgsql security definer set search_path='' as $$
declare j public.jobs; prior numeric; amount numeric; n integer; first_cent bigint; last_cent bigint;
begin
 select * into strict j from public.jobs where id=jid for update;
 if j.status is distinct from 'Completed' or j.finished_at is null or j.from_estimate is not false then return 0;end if;
 perform 1 from public.job_assignments where job_id=jid for update;
 if exists(select from public.job_assignments where job_id=jid and (pay_approved or agreed_pay is not null or lower(status) not in ('accepted','assigned'))) then return 0;end if;
 select count(*) into n from public.job_assignments where job_id=jid;
 if n=0 then return 0;end if;
 -- Allocate fractional cents cumulatively over the customer's property list.
 with rates as (
 select p.id,s.customer_price
 from public.properties p join public.customers c on c.id=p.customer_id
 join public.recurring_services r on r.property_id=p.id and r.active and r.frequency='biweekly'
 join public.service_pricing s on s.property_id=p.id and s.customer_id=c.id and s.active and (s.plan_id is null or s.plan_id=r.id)
 where c.id=(select customer_id from public.properties where id=j.property_id)
 and c.billing_day in (1,15) and r.service_type=j.service_type and s.price_period='monthly' and s.customer_price>0
 and (select count(*) from public.service_pricing x where x.active and x.property_id=p.id)=1
 and (select count(*) from public.recurring_services x where x.active and x.property_id=p.id)=1
 )
 select coalesce(sum(customer_price) filter(where id<j.property_id),0),max(customer_price) filter(where id=j.property_id) into prior,amount from rates;
 if amount is null then return 0;end if;
 first_cent:=round(prior*480/26);last_cent:=round((prior+amount)*480/26);
 if last_cent-first_cent<n then return 0;end if;
 with team as (select id,row_number() over(order by contractor_id)-1 pos from public.job_assignments where job_id=jid)
 update public.job_assignments a set agreed_pay=((last_cent+n-1-pos)/n-(first_cent+n-1-pos)/n)/100.0
 from team where a.id=team.id and a.agreed_pay is null and not a.pay_approved;
 return n;
end $$;
revoke all on function hq_schedule.biweekly_draft(uuid) from public,anon,authenticated;
create function hq_schedule.on_biweekly_finish() returns trigger language plpgsql security definer set search_path='' as $$
begin
 perform hq_schedule.biweekly_draft(new.id);
 return new;
end $$;
revoke all on function hq_schedule.on_biweekly_finish() from public,anon,authenticated;
create trigger draft_biweekly_pay after update of finished_at,status on public.jobs
for each row when (new.finished_at is not null and new.status='Completed' and (old.finished_at is null or old.status is distinct from new.status))
execute function hq_schedule.on_biweekly_finish();