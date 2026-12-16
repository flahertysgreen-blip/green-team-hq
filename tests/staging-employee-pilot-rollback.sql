-- One synthetic employee from verified invitation through payroll. No external delivery.
begin;
do $$
declare
 owner_id uuid:=(select user_id from public.owner_accounts limit 1);
 uid uuid:=gen_random_uuid();mail text:=uid::text||'@example.invalid';
 worker uuid;customer uuid;property uuid;visit uuid;offer uuid;report uuid;photo uuid;
 work_day date:=(now() at time zone 'America/New_York')::date;
 close_day date:=work_day+(11-extract(dow from work_day)::int)%7;
 finish timestamptz;info jsonb;bill_count int:=(select count(*) from public.invoices);
 pic text:=encode(decode('ffd8ff'||repeat('00',120)||'ffd9','hex'),'base64');
begin
 insert into auth.users(id,email,invited_at,email_confirmed_at) values(uid,mail,now(),now());
 insert into public.contractors(name,email,active) values('QA employee pilot',mail,true) returning id into worker;
 insert into public.customers(name,billing_day) values('QA employee pilot',15) returning id into customer;
 insert into public.properties(customer_id,address) values(customer,'QA pilot property') returning id into property;
 insert into public.jobs(property_id,service_type,scheduled_date,status) values(property,'QA pilot',work_day,'Available') returning id into visit;
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',uid::text,true);
 if exists(select from public.jobs) then raise exception 'premature visibility';end if;
 perform set_config('request.jwt.claim.sub',owner_id::text,true);
 info:=public.hq_review_employee_login(worker);
 if info->>'state' is distinct from 'ready' then raise exception 'review';end if;
 if public.hq_review_employee_login(worker,(info->>'login')::uuid,info->>'email')->>'state' is distinct from 'linked' then raise exception 'link';end if;
 offer:=public.green_team_owner_create_assignment(visit,worker,27.50,false);
 perform set_config('request.jwt.claim.sub',uid::text,true);
 if (select count(*) from public.jobs)<>1 or not exists(select from public.jobs where id=visit) then raise exception 'route scope';end if;
 if exists(select from public.properties where id<>property) then raise exception 'property scope';end if;
 if exists(select from public.green_team_owner_assignment_pay()) then raise exception 'pay visibility';end if;
 if not public.green_team_worker_accept_offer(offer) then raise exception 'accept';end if;
 begin perform public.green_team_worker_accept_offer(offer);raise exception 'repeat accepted';exception when serialization_failure then null;end;
 report:=public.green_team_record_worker_activity(visit,worker,'completed');
 photo:=public.hq_add_after_photo(visit,pic);
 perform set_config('request.jwt.claim.sub',owner_id::text,true);
 finish:=public.hq_confirm_finish(jsonb_build_object('job',visit,'service','QA pilot','property',property,'scheduled',work_day,'status','Available','workers',array[worker],'confirmed_day',work_day,'last_event',report,'report',report));
 if finish is null or photo is null then raise exception 'missing evidence';end if;
 if exists(select from public.green_team_owner_assignment_pay() where id=offer and pay_approved) then raise exception 'premature pay';end if;
 if not public.hq_close_pay(jsonb_build_object('assignment',offer,'job',visit,'worker',worker,'status','Accepted','amount',27.50,'prior',27.50,'property',property,'service','QA pilot','day',work_day,'close',close_day,'finished',finish,'reason','QA confirmed')) then raise exception 'approval';end if;
 if not exists(select from public.green_team_owner_assignment_pay() where id=offer and pay_approved and agreed_pay=27.50) then raise exception 'missing approved pay';end if;
 if (select count(*) from public.invoices)<>bill_count then raise exception 'unexpected bill';end if;
 reset role;
 if exists(select from hq_finance.cash_log where worker_id=worker) then raise exception 'approval created cash';end if;
 update public.contractors set active=false where id=worker;
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',uid::text,true);
 if exists(select from public.jobs) or exists(select from public.properties) then raise exception 'inactive visibility';end if;
end $$;
select 'passed' result;
rollback;
