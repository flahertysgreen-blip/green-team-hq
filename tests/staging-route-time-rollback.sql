begin; do $$ declare a uuid; b uuid; p uuid; w uuid[]; d date:=(now() at time zone 'America/New_York')::date-10; batch jsonb; begin
perform set_config('request.jwt.claim.sub',(select user_id::text from public.owner_accounts limit 1),true);
select id into p from public.properties limit 1;
select array_agg(id) into w from (select id from contractors where active limit 2)x;
insert into jobs(property_id,service_type,status,scheduled_date) values(p,'Test A','Available',d) returning id into a;
insert into jobs(property_id,service_type,status,scheduled_date) values(p,'Test B','Available',d) returning id into b;
select jsonb_agg(jsonb_build_object('job',id,'property',p,'scheduled',d,'local',d::text||'T12:00','status',status,'service',service_type,'workers',w,'add',true)) into batch from jobs where id in(a,b);
begin perform public.hq_finish_day(jsonb_set(batch,'{1,local}','"2099-01-01T12:00"')); raise exception 'bad' using errcode='XX000';exception when raise_exception then null;end;
if exists(select from job_assignments where job_id in(a,b)) then raise exception 'partial';end if;
if public.hq_finish_route(batch,'09:00','15:30')<>2 then raise exception 'count';end if;
if (select count(*) from job_assignments where job_id in(a,b) and not pay_approved and agreed_pay is null)<>4 then raise exception 'pay';end if;
if (select count(*) from jobs where id in(a,b) and route_begin='09:00' and route_end='15:30' and (finished_at at time zone 'America/New_York')::time='15:30')<>2 then raise exception 'times';end if;end $$; rollback;