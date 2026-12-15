begin;
do $$
declare c uuid; p uuid; p2 uuid; d date:='2037-02-01'; o uuid:=(select user_id from public.owner_accounts limit 1);
 r jsonb; n int:=(select count(*) from public.invoices);
begin
 insert into public.customers(name,billing_day) values('QA bundle',15) returning id into c;
 insert into public.properties(customer_id,address) values(c,'QA 1') returning id into p;
 insert into public.properties(customer_id,address) values(c,'QA 2') returning id into p2;
 insert into public.service_pricing(customer_id,property_id,price_period,customer_price,active)
 values(c,p,'monthly',60,true),(c,p2,'monthly',90,true);
 perform hq_visits.prepare_monthly(d);
 if exists(select from hq_visits.monthly_drafts where customer_id=c) then raise exception 'wrong cycle';end if;
 perform hq_visits.prepare_monthly(d+14);
 perform hq_visits.prepare_monthly(d+14);
 if (select count(*) from hq_visits.monthly_drafts where customer_id=c and amount=150)<>1 then raise exception 'monthly total';end if;
 update public.customers set billing_day=1 where id=c;
 perform hq_visits.prepare_monthly(d);
 if (select count(*) from hq_visits.monthly_drafts where customer_id=c)<>1 then raise exception 'cycle duplicate';end if;
 perform hq_visits.prepare_monthly(d+28);
 if (select count(*) from hq_visits.monthly_drafts where customer_id=c)<>2 then raise exception 'next cycle';end if;
 insert into public.service_pricing(customer_id,price_period,customer_price,active) values(c,'monthly',150,true);
 if (select amount from hq_visits.current_plans where customer_id=c) is not null then raise exception 'ambiguous total';end if;
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',gen_random_uuid()::text,true);
 begin perform public.hq_monthly_review(d);raise exception 'Nonowner';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claim.sub',o::text,true);
 r:=public.hq_monthly_review(d);
 if not (r @> jsonb_build_array(jsonb_build_object('id',c,'state','Changed · review before billing'))) then raise exception 'no warning';end if;
 if (select count(*) from public.invoices)<>n then raise exception 'invoice written';end if;
end $$;
select 'passed' result;
rollback;
