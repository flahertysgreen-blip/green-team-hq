begin;
do $$
declare o uuid:=(select user_id from public.owner_accounts limit 1);
 m date:=date_trunc('month',now() at time zone 'America/New_York')::date; r jsonb; n int;
 a jsonb:=jsonb_build_object('id',gen_random_uuid(),'action','add','day',m,'memo','QA check','category','Fuel','cents',1050);
begin
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',gen_random_uuid()::text,true);
 begin perform public.hq_financial_health(m,a);raise exception 'worker';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claim.sub',o::text,true);
 n:=jsonb_array_length(public.hq_financial_health(m)->'entries');
 perform public.hq_financial_health(m,a);
 r:=public.hq_financial_health(m,a);
 if jsonb_array_length(r->'entries')<>n+1 then raise exception 'duplicate';end if;
 r:=public.hq_financial_health(m,a||'{"action":"void"}');
 if jsonb_array_length(r->'entries')<>n then raise exception 'void';end if;
end $$;
select 'passed' result;
rollback;
