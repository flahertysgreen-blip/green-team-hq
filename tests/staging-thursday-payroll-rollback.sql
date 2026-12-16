-- Run as one transaction in isolated staging. No live payments or notifications.
begin;
do $$
declare o uuid:=(select user_id from public.owner_accounts limit 1);
 u uuid:=gen_random_uuid();other_user uuid:=gen_random_uuid();worker uuid;other_worker uuid;
 c uuid;p uuid;j uuid;a uuid;second_offer uuid;
begin
 insert into auth.users(id) values(u),(other_user);
 insert into public.contractors(name,user_id,active) values('QA Thursday A',u,true) returning id into worker;
 insert into public.contractors(name,user_id,active) values('QA Thursday B',other_user,true) returning id into other_worker;
 insert into public.customers(name) values('QA Thursday') returning id into c;
 insert into public.properties(customer_id,address) values(c,'QA Thursday') returning id into p;
 insert into public.jobs(property_id,service_type,scheduled_date,status) values(p,'QA','2026-12-17','Available') returning id into j;
 insert into public.job_assignments(job_id,contractor_id,status,agreed_pay,pay_approved) values(j,worker,'Offered',25,false) returning id into a;
 insert into public.job_assignments(job_id,contractor_id,status,agreed_pay,pay_approved) values(j,other_worker,'Offered',35,true) returning id into second_offer;
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',o::text,true);
 perform public.green_team_owner_update_assignment_pay(a,'Offered',25,false,27.50,true);
 perform set_config('request.jwt.claim.sub',u::text,true);
 if exists(select from public.green_team_owner_assignment_pay()) then raise exception 'Employee saw pay';end if;
 begin perform public.green_team_worker_accept_offer(second_offer);raise exception 'Accepted another worker offer';exception when serialization_failure or insufficient_privilege then null;end;
 perform public.green_team_worker_accept_offer(a);
 perform public.green_team_record_worker_activity(j,worker,'completed');
 perform set_config('request.jwt.claim.sub',o::text,true);
 update public.jobs set status='Completed',finished_at='2026-12-18 04:59:59+00' where id=j;
 if not found then raise exception 'Owner completion missing';end if;
 if (select sum(pay.agreed_pay) from public.green_team_owner_assignment_pay() pay
 join public.job_assignments x on x.id=pay.id join public.jobs z on z.id=x.job_id
 where x.job_id=j and pay.pay_approved and lower(x.status) in ('assigned','accepted')
 and (z.finished_at at time zone 'America/New_York')::date='2026-12-17') is distinct from 27.50 then raise exception 'Wrong included amount';end if;
end $$;
select 'passed' result;
rollback;
