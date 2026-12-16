begin;
do $$
declare o uuid:=(select user_id from public.owner_accounts limit 1);u uuid:=gen_random_uuid();
 w uuid;c uuid;p uuid;j uuid;a uuid;r jsonb;initial numeric;bad jsonb;
begin
 insert into auth.users(id) values(u);
 insert into public.contractors(name,user_id,active) values('QA Close',u,true) returning id into w;
 insert into public.customers(name) values('QA Close') returning id into c;
 insert into public.properties(customer_id,address) values(c,'QA Close') returning id into p;
 foreach initial in array array[null,27.50]::numeric[] loop
  insert into public.jobs(property_id,service_type,scheduled_date,status,finished_at)
  values(p,'QA','2026-01-09','Completed','2026-01-09 04:59:59+00') returning id into j;
  insert into public.job_assignments(job_id,contractor_id,status,agreed_pay,pay_approved)
  values(j,w,'Accepted',initial,false) returning id into a;
  r:=jsonb_build_object('assignment',a,'job',j,'worker',w,'prior',initial,'status','Accepted','amount',27.50,
  'property',p,'service','QA','day','2026-01-08','close','2026-01-08','finished','2026-01-09T04:59:59Z','reason','QA review');
  update public.jobs set finished_at=null where id=j;
  set local role authenticated;
  perform set_config('request.jwt.claim.sub',u::text,true);
  begin perform public.hq_close_pay(r);raise exception 'worker approval';exception when insufficient_privilege then null;end;
  begin perform public.hq_close_history('2026-01-08');raise exception 'worker history';exception when insufficient_privilege then null;end;
  perform set_config('request.jwt.claim.sub',o::text,true);
  begin perform public.hq_close_pay(r||'{"finished":null,"day":"2026-01-09","close":"2026-01-15"}');raise exception 'missing finish counted';
  exception when raise_exception then if sqlerrm<>'Confirm the actual finish time.' then raise;end if;end;
  reset role;update public.jobs set finished_at='2026-01-09 04:59:59+00' where id=j;set local role authenticated;
  for bad in select value from jsonb_array_elements('[{"amount":-1},{"amount":12.345},{"reason":""},{"prior":99},{"close":"2026-01-15"},{"status":"Offered"}]') loop
   begin perform public.hq_close_pay(r||bad);raise exception 'invalid accepted';
   exception when raise_exception then if sqlerrm='invalid accepted' then raise;end if;end;
  end loop;
  if initial is not null then
   begin perform public.hq_close_pay(r||'{"amount":40}');raise exception 'overwritten';
   exception when raise_exception then if sqlerrm not like 'Check the amount%' then raise;end if;end;
  end if;
  perform public.hq_close_pay(r);
  begin perform public.hq_close_pay(r);raise exception 'replayed';
  exception when raise_exception then if sqlerrm not like 'Assignment changed%' then raise;end if;end;
  if not exists(select from public.green_team_owner_assignment_pay() where id=a and agreed_pay=27.50 and pay_approved)
   or not(public.hq_close_history('2026-01-08') @> jsonb_build_array(jsonb_build_object('job',j,'initial',initial is null))) then raise exception 'approval missing';end if;
  reset role;
 end loop;
end $$;
select 'passed' result;
rollback;
