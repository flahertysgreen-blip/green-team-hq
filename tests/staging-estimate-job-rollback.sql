begin;
do $$
declare
 o uuid:=(select user_id from public.owner_accounts limit 1);
 p uuid:=(select id from public.properties limit 1);
 a jsonb; b jsonb; jid uuid; d date:=(now() at time zone 'America/New_York')::date+300;
 n int:=(select count(*) from public.invoices);
begin
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',o::text,true);
 a:=public.hq_estimate_owner('link',public.hq_estimate_owner('save',
 jsonb_build_object('property_id',p,'scope','private terms','cents',12345)));
 b:=jsonb_build_object('id',a->>'id','revision',(a->>'revision')::int+1,'day',d,'service','QA','instructions','Crew only');
 begin perform public.hq_schedule_estimate(b);raise exception 'pending accepted';
 exception when raise_exception then if sqlerrm<>'Approval is required.' then raise;end if;end;
 perform public.hq_estimate_review(a->>'token','Approved','QA test');
 perform set_config('request.jwt.claim.sub',gen_random_uuid()::text,true);
 begin perform public.hq_schedule_estimate(b);raise exception 'Nonowner access';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claim.sub',o::text,true);
 insert into public.jobs(property_id,scheduled_date,service_type,status) values(p,d,'Existing','Available');
 begin perform public.hq_schedule_estimate(b);raise exception 'no overlap warning';
 exception when raise_exception then if sqlerrm not like 'There is another visit%' then raise;end if;end;
 b:=b||'{"allow_overlap":true}'::jsonb;
 jid:=(public.hq_schedule_estimate(b)->>'job_id')::uuid;
 begin perform public.hq_schedule_estimate(b);raise exception 'duplicate accepted';
 exception when raise_exception then if sqlerrm not like 'Already scheduled%' then raise;end if;end;
 if not exists(select from public.jobs where id=jid and from_estimate and scheduled_date=d and status='Available'
  and description='Crew only' and service_type='QA') or exists(select from public.job_assignments where job_id=jid)
  or not(public.hq_estimate_owner('list') @> jsonb_build_array(jsonb_build_object('job_id',jid)))
  or (select count(*) from public.invoices)<>n then raise exception 'Invalid result';end if;
end $$;
select 'passed' result;
rollback;
