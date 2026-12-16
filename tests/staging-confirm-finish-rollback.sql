begin;
do $$
declare o uuid:=(select user_id from public.owner_accounts limit 1);
 u uuid:=gen_random_uuid(); worker uuid; c uuid; p uuid; j uuid; e uuid; a jsonb; stamp timestamptz;
begin
 insert into auth.users(id) values(u);
 insert into public.contractors(name,user_id,active) values('QA Finish',u,true) returning id into worker;
 insert into public.customers(name) values('QA Finish') returning id into c;
 insert into public.properties(customer_id,address) values(c,'QA Finish') returning id into p;
 insert into public.jobs(property_id,service_type,scheduled_date,status) values(p,'QA','2026-01-09','Available') returning id into j;
 a:=jsonb_build_object('job',j,'service','QA','property',p,'scheduled','2026-01-09','status','Available','workers','[]'::jsonb,'confirmed_day','2026-01-08','local','2026-01-08T23:59:59');
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',u::text,true);
 begin perform public.hq_confirm_finish(a);raise exception 'worker access';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claim.sub',o::text,true);
 begin perform public.hq_confirm_finish(a||'{"local":"2026-03-08T02:30"}');raise exception 'gap';exception when raise_exception then if sqlerrm not like 'That local hour%' then raise;end if;end;
 begin perform public.hq_confirm_finish(a||'{"local":"2026-11-01T01:30"}');raise exception 'fold';exception when raise_exception then if sqlerrm not like 'That local hour%' then raise;end if;end;
 begin perform public.hq_confirm_finish(a||'{"local":"2099-01-01T12:00"}');raise exception 'future';exception when raise_exception then if sqlerrm not like 'Check the finish%' then raise;end if;end;
 stamp:=public.hq_confirm_finish(a);
 if stamp is distinct from '2026-01-09T04:59:59Z'::timestamptz then raise exception 'wrong Eastern day';end if;
 begin perform public.hq_confirm_finish(a);raise exception 'replay';exception when raise_exception then if sqlerrm not like 'Job changed%' then raise;end if;end;
 reset role;
 insert into public.jobs(property_id,service_type,scheduled_date,status) values(p,'QA','2026-01-09','Available') returning id into j;
 insert into public.job_assignments(job_id,contractor_id,status,agreed_pay,pay_approved) values(j,worker,'Accepted',30,false);
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',u::text,true);
 e:=public.green_team_record_worker_activity(j,worker,'completed');
 perform set_config('request.jwt.claim.sub',o::text,true);
 a:=a||jsonb_build_object('job',j,'report',e,'confirmed_day',(now() at time zone 'America/New_York')::date);
 begin perform public.hq_confirm_finish(a);raise exception 'stale';exception when raise_exception then if sqlerrm not like 'Crew or activity%' then raise;end if;end;
 stamp:=public.hq_confirm_finish(a||jsonb_build_object('workers',array[worker],'last_event',e));
 if stamp is distinct from (select created_at from public.job_activity where id=e)
 or exists(select from public.green_team_owner_assignment_pay() where pay_approved and id in(select id from public.job_assignments where job_id=j))
 or not exists(select from public.jobs where id=j and scheduled_date='2026-01-09' and status='Completed') then raise exception 'side effects';end if;
end $$;
select 'passed' result;
rollback;
