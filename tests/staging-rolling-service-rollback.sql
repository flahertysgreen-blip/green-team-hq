-- Run in one transaction on isolated staging. All sample data is rolled back.
begin;
do $test$
declare o uuid:=(select user_id from public.owner_accounts limit 1);
 d date := (now() at time zone 'America/New_York')::date + 2;
 answer jsonb; pid uuid; sid uuid; cid uuid; v_day int:=extract(dow from d);
begin
 perform set_config('request.jwt.claim.sub',gen_random_uuid()::text,true);
 set local role authenticated;
 begin
  perform public.green_team_save_rolling_service(null,'QA','weekly',d,v_day);
  raise exception 'Non-owner scheduled work';
 exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claim.sub',o::text,true);
 answer:=public.green_team_save_rolling_service(null,'QA mow','biweekly',d,v_day,
  jsonb_build_object('name','QA rollback','address','QA-'||gen_random_uuid(),'customer_price',150,'price_period','monthly','labor_budget',25,'labor_period','visit'));
 pid:=(answer->>'property_id')::uuid;sid:=(answer->>'schedule_id')::uuid;
 if (answer->>'created')::int<>6 or exists(select from public.jobs where property_id=pid and (scheduled_date-d)%14<>0)
 then raise exception 'Biweekly dates wrong';end if;
 if exists(select from public.job_assignments a join public.jobs j on a.job_id=j.id where j.property_id=pid)
 then raise exception 'Assigned work unexpectedly';end if;
 update public.jobs set scheduled_date=d+1 where property_id=pid and scheduled_date=d;
 answer:=public.green_team_save_rolling_service(pid,'QA mow','biweekly',d,v_day,null,sid,true);
 if (answer->>'created')::int<>0 or exists(select from public.jobs where property_id=pid and scheduled_date=d)
 then raise exception 'Moved visit recreated';end if;
 answer:=public.green_team_save_rolling_service(pid,'QA mow','biweekly',d,v_day,null,sid,false);
 if (select active from public.recurring_services where id=sid) then raise exception 'Pause failed';end if;
 insert into public.customers(name) values('QA weekly') returning id into cid;
 insert into public.properties(customer_id,address) values(cid,'QA weekly') returning id into pid;
 insert into public.jobs(property_id,scheduled_date,service_type,status) values(pid,d,'Existing visit','Available');
 answer:=public.green_team_save_rolling_service(pid,'QA mow','weekly',d,v_day);
 if (answer->>'created')::int<>11 or (select count(*) from public.jobs where property_id=pid)<>12
 or exists(select from public.jobs where property_id=pid and (scheduled_date-d)%7<>0) then raise exception 'Weekly or overlap check failed';end if;
 begin
  perform public.green_team_save_rolling_service(pid,'QA mow','weekly',d,v_day);
  raise exception 'Duplicate accepted';
 exception when others then if sqlerrm not like 'An active plan%' then raise;end if;end;
end $test$;
select 'passed' result;
rollback;
