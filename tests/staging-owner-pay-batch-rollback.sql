-- Run as a single rollback-only transaction on isolated staging, with a staging owner present.
begin;
do $test$
declare
 o uuid:=(select user_id from public.owner_accounts limit 1);
 w uuid:=gen_random_uuid(); c uuid; p uuid; j uuid; k uuid; k2 uuid; a uuid; rule_id uuid;
 first_assignment uuid; items jsonb:='[]'::jsonb; payload jsonb; n int; amount numeric;
begin
 insert into auth.users(id) values(w);
 perform set_config('request.jwt.claim.sub',o::text,true);
 set local role authenticated;
 insert into public.customers(name) values('QA rollback') returning id into c;
 insert into public.contractors(name,user_id) values('QA worker one',w) returning id into k;
 insert into public.contractors(name) values('QA worker two') returning id into k2;
 insert into public.recurring_pay_rules(customer_id,labor_budget,active) values(c,400.01,true) returning id into rule_id;
 for i in 1..17 loop
  insert into public.properties(customer_id,address) values(c,'QA stop '||i) returning id into p;
  insert into public.jobs(property_id,service_type,scheduled_date) values(p,'Mow',current_date) returning id into j;
  perform public.green_team_owner_create_assignment(j,case when i<=9 then k else k2 end,null,false);
  select id into strict a from public.job_assignments where job_id=j;
  if i=1 then first_assignment:=a; end if;
  amount:=case when i<=3 then 22.23 when i<=9 then 22.22 else 25 end;
  items:=items||jsonb_build_array(jsonb_build_object('id',a,'job_id',j,'contractor_id',case when i<=9 then k else k2 end,
   'expected_status',(select status from public.job_assignments where id=a),'expected_pay',null,'agreed_pay',amount));
 end loop;
 payload:=jsonb_build_array(jsonb_build_object('source','rule','source_id',rule_id,'budget',400.01,'updates',items));
 perform set_config('request.jwt.claim.sub',w::text,true);
 begin
  perform public.green_team_owner_apply_pay_batch(current_date,payload);
  raise exception 'Employee write unexpectedly succeeded';
 exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',o::text,true);
 begin
  perform public.green_team_owner_apply_pay_batch(current_date,jsonb_set(payload,'{0,budget}','410'::jsonb));
  raise exception 'Stale budget not rejected';
 exception when sqlstate '40001' then null; end;
 begin
  perform public.green_team_owner_apply_pay_batch(current_date,jsonb_set(payload,'{0,updates,0,agreed_pay}','25'::jsonb));
  raise exception 'Incorrect total not rejected';
 exception when sqlstate '22023' then null; end;
 -- Accept an offer after preview and check that no other row is changed.
 begin
  perform set_config('request.jwt.claim.sub',w::text,true);
  perform public.green_team_worker_accept_offer(first_assignment);
  perform set_config('request.jwt.claim.sub',o::text,true);
  begin
   perform public.green_team_owner_apply_pay_batch(current_date,payload);
   raise exception 'Accepted job was overwritten';
  exception when sqlstate '40001' then null; end;
  if exists(select from public.green_team_owner_assignment_pay() x join public.job_assignments y on x.id=y.id where y.contractor_id in(k,k2) and x.agreed_pay is not null)
  then raise exception 'Partial pay saved';end if;
  raise exception 'Undo acceptance fixture' using errcode='ZT001';
 exception when sqlstate 'ZT001' then null;end;
 n:=public.green_team_owner_apply_pay_batch(current_date,payload);
 if n<>17 then raise exception 'Unexpected count';end if;
 select sum(x.agreed_pay) into amount from public.green_team_owner_assignment_pay() x join public.job_assignments y on x.id=y.id where y.contractor_id=k and not x.pay_approved;
 if amount is distinct from 200.01 then raise exception 'First worker total mismatch';end if;
 select sum(x.agreed_pay) into amount from public.green_team_owner_assignment_pay() x join public.job_assignments y on x.id=y.id where y.contractor_id=k2 and not x.pay_approved;
 if amount is distinct from 200 then raise exception 'Second worker total mismatch';end if;
 begin
  perform public.green_team_owner_apply_pay_batch(current_date,payload);
  raise exception 'Stale preview replayed';
 exception when sqlstate '40001' then null; end;
end $test$;
select 'passed' as result;
rollback;