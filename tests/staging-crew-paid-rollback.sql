begin;
do $$
declare
 o uuid:=(select user_id from public.owner_accounts limit 1);u uuid:=gen_random_uuid();
 w uuid;other_id uuid;r jsonb;res jsonb;d date:='2025-12-01';
begin
 insert into auth.users(id) values(u);
 insert into public.contractors(name,user_id,active) values('QA Pay',u,true) returning id into w;
 insert into public.contractors(name,active) values('QA Pay',false) returning id into other_id;
 r:=jsonb_build_object('action','add','id',gen_random_uuid(),'category','Crew paid','cents',2775,'day','2025-12-31','memo','QA');
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',u::text,true);
 begin perform public.hq_financial_health(d,r);raise exception 'worker access';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claim.sub',o::text,true);
 begin perform public.hq_financial_health(d,r);raise exception 'missing accepted';exception when raise_exception then if sqlerrm<>'Choose a crew member.' then raise;end if;end;
 r:=r||jsonb_build_object('worker_id',w);
 perform public.hq_financial_health(d,r);
 res:=public.hq_financial_health(d,r);
 if (select count(*) from jsonb_array_elements(res->'entries') x where x->>'worker_id'=w::text and x->>'worker_name'='QA Pay' and x->>'cents'='2775')<>1 then raise exception 'bad retry';end if;
 res:=public.hq_financial_health(d,r||jsonb_build_object('worker_id',other_id,'id',gen_random_uuid()));
 if not exists(select from jsonb_array_elements(res->'entries') x where x->>'worker_id'=other_id::text) then raise exception 'inactive missing';end if;
 res:=public.hq_financial_health(d,r||'{"action":"void"}');
 if exists(select from jsonb_array_elements(res->'entries') x where x->>'worker_id'=w::text) then raise exception 'void still counted';end if;
end $$;
select 'passed' result;
rollback;
