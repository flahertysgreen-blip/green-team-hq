begin;
do $$
declare o uuid:=(select user_id from public.owner_accounts limit 1);
 p uuid:=(select id from public.properties limit 1); a jsonb; d text; n int;
begin
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',gen_random_uuid()::text,true);
 begin perform public.hq_estimate_alerts();raise exception 'non-owner';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claim.sub',o::text,true);
 n:=jsonb_array_length(public.hq_estimate_alerts());
 foreach d in array array['Approved','Declined'] loop
  a:=public.hq_estimate_owner('link',public.hq_estimate_owner('save',
   jsonb_build_object('property_id',p,'scope','QA','cents',1200)));
  set local role anon;
  begin perform public.hq_estimate_alerts();raise exception 'anon';exception when insufficient_privilege then null;end;
  perform public.hq_estimate_review(a->>'token',d,'QA tester');
  perform public.hq_estimate_review(a->>'token',d,'QA tester');
  reset role;
  if not exists(select from hq_quotes.decision_alerts where estimate_id=(a->>'id')::uuid and decision=d
   and recipient=(select recipient from hq_quotes.alert_settings) and email_state='disabled') then raise exception 'recipient';end if;
  set local role authenticated;
  if jsonb_array_length(public.hq_estimate_alerts())<>n+1 then raise exception 'wrong count';end if;
  if jsonb_array_length(public.hq_estimate_alerts((a->>'id')::uuid))<>n then raise exception 'acknowledgment';end if;
 end loop;
end $$;
select 'passed' result;
rollback;
