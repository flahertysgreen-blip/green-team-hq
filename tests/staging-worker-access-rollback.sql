-- Manual integration test for isolated staging project novcnpbzdoqjjixrctuh only.
-- Run the complete transaction as a single script. Requires a staging owner.
-- Synthetic workers, assignments and invoices are rolled back.
begin;
do $$
declare o uuid:=(select user_id from public.owner_accounts limit 1); w uuid:=gen_random_uuid(); c uuid; p uuid; j uuid; k uuid; oldworker uuid:=gen_random_uuid(); oldcrew uuid; a uuid; i uuid;
begin
insert into auth.users(id) values(w),(oldworker);
perform set_config('request.jwt.claim.sub',o::text,true);
set local role authenticated;
insert into public.customers(name) values('QA rollback') returning id into c;
insert into public.properties(customer_id,address) values(c,'QA') returning id into p;
insert into public.jobs(property_id,service_type,scheduled_date) values(p,'Mow',current_date) returning id into j;
insert into public.contractors(name,user_id) values('QA',w) returning id into k;
insert into public.contractors(name,user_id) values('Original QA',oldworker) returning id into oldcrew;
perform public.green_team_owner_create_assignment(j,oldcrew,null,false);
select id into strict a from public.job_assignments where job_id=j;
perform public.green_team_owner_remove_unaccepted_offer(a,(select status from public.job_assignments where id=a));
perform public.green_team_owner_create_assignment(j,k,25,true);
perform set_config('request.jwt.claim.sub',oldworker::text,true);
if exists(select from public.jobs where id=j) then raise exception 'old crew still sees visit';end if;
perform set_config('request.jwt.claim.sub',o::text,true);
select id into strict a from public.job_assignments where job_id=j;
perform set_config('request.jwt.claim.sub',w::text,true);
perform public.green_team_worker_accept_offer(a);
perform public.green_team_record_worker_activity(j,k,'started');
perform public.green_team_record_worker_activity(j,k,'completed');
perform set_config('request.jwt.claim.sub',o::text,true);
update public.contractors set active=false where id=k;
if not found then raise exception 'test deactivation failed';end if;
perform set_config('request.jwt.claim.sub',w::text,true);
if exists(select from public.jobs where id=j) or exists(select from public.properties where id=p)
 or exists(select from public.job_assignments where id=a) or exists(select from public.job_activity where job_id=j)
 or exists(select from public.contractors where id=k) then raise exception 'inactive worker route visible';end if;
perform set_config('request.jwt.claim.sub',o::text,true);
update public.contractors set active=true where id=k;
perform set_config('request.jwt.claim.sub',w::text,true);
if not exists(select from public.jobs where id=j) or not exists(select from public.properties where id=p)
 or not exists(select from public.job_assignments where id=a) or not exists(select from public.job_activity where job_id=j)
 or not exists(select from public.contractors where id=k) then raise exception 'reactivated worker route missing';end if;
perform set_config('request.jwt.claim.sub',o::text,true);
if not exists(select from public.green_team_owner_assignment_pay() x where x.id=a and x.pay_approved and x.agreed_pay=25) then raise exception 'pay failed'; end if;
update public.jobs set status='Completed',finished_at=now() where id=j;
if not exists(select from public.jobs where id=j and lower(status)='completed') then raise exception 'completion failed'; end if;
insert into public.invoices(customer_id,job_id,amount,status) values(c,j,85.50,'unpaid') returning id into i;
update public.invoices set status='paid',paid_at=now() where id=i;
if not exists(select from public.invoices where id=i and status='paid' and amount=85.50) then raise exception 'payment failed'; end if;
perform set_config('request.jwt.claim.sub',w::text,true);
begin
if exists(select from public.invoices where id=i) then raise exception 'invoice leak';end if;
exception when insufficient_privilege then null;end;
end $$;
select 'passed' result;
rollback;