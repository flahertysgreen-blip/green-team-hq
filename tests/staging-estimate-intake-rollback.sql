begin;
do $$
declare
 o uuid:=(select user_id from public.owner_accounts limit 1); cid uuid; a jsonb;
 payload jsonb:=jsonb_build_object('customer_name','QA intake','address','QA address','city','Ocala','state','FL',
 'phone','352-555-0100','email','qa@example.invalid','scope','Mulch','cents',10250);
 j int:=(select count(*) from public.jobs); i int:=(select count(*) from public.invoices);
begin
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',gen_random_uuid()::text,true);
 begin perform public.hq_estimate_intake(payload);raise exception 'non-owner';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claim.sub',o::text,true);
 begin perform public.hq_estimate_intake(payload||'{"cents":0}');raise exception 'invalid amount';exception when check_violation then null;end;
 if exists(select from public.customers where name='QA intake') then raise exception 'partial creation';end if;
 a:=public.hq_estimate_intake(payload);
 select id into strict cid from public.customers where name='QA intake' and phone='352-555-0100' and email='qa@example.invalid';
 if not(public.hq_estimate_owner('list') @> jsonb_build_array(jsonb_build_object('id',a->>'id','customer_id',cid,'address','QA address','status','Draft','cents',10250))) then raise exception 'draft';end if;
 begin perform public.hq_estimate_intake(payload);raise exception 'name duplicate';exception when raise_exception then if sqlerrm not like 'This name%' then raise;end if;end;
 payload:=jsonb_build_object('customer_id',cid,'address','QA address','scope','Lawn','cents',5000);
 begin perform public.hq_estimate_intake(payload);raise exception 'duplicate';exception when raise_exception then if sqlerrm not like 'Address already%' then raise;end if;end;
 perform public.hq_estimate_intake(payload||'{"address":"QA second"}');
 if (select count(*) from public.properties where customer_id=cid)<>2 or (select count(*) from public.jobs)<>j
  or (select count(*) from public.invoices)<>i then raise exception 'unexpected side effects';end if;
end $$;
select 'passed' result;
rollback;
