-- Apply after staging-estimates.sql. Keep the financial link in the private schema.
alter table public.jobs add column from_estimate boolean not null default false;
alter table hq_quotes.estimates add column job_id uuid unique references public.jobs(id);
create function public.hq_schedule_estimate(args jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare q hq_quotes.estimates; jid uuid; d date; title text; details text;
begin
 if not exists(select from public.owner_accounts where user_id=auth.uid()) then
  raise insufficient_privilege;
 end if;
 select * into strict q from hq_quotes.estimates where id=(args->>'id')::uuid for update;
 if q.status<>'Approved' then raise exception 'Approval is required.';end if;
 if q.job_id is not null then raise exception 'Already scheduled. Refresh Estimates.';end if;
 if q.revision is distinct from (args->>'revision')::int then raise exception 'Refresh Estimates.';end if;
 d:=(args->>'day')::date;
 title:=trim(args->>'service');details:=trim(coalesce(args->>'instructions',''));
 if d is null or not isfinite(d) or d<(now() at time zone 'America/New_York')::date
  or title is null or length(title) not between 1 and 120 or length(details)>1500
  then raise exception 'Check date and crew instructions.';end if;
 perform 1 from public.properties p where p.id=q.property_id and p.customer_id=q.customer_id
  and coalesce(nullif(p.address,''),p.property_name,'')=q.address for update;
 if not found then raise exception 'Customer or service address changed. Review before booking.';end if;
 if exists(select from public.jobs where property_id=q.property_id and scheduled_date=d)
  and (args->>'allow_overlap') is distinct from 'true'
  then raise exception 'There is another visit at this property. Refresh Calendar before booking.';end if;
 insert into public.jobs(property_id,service_type,description,scheduled_date,status,from_estimate)
 values(q.property_id,title,details,d,'Available',true) returning id into jid;
 update hq_quotes.estimates set job_id=jid,revision=revision+1 where id=q.id;
 return jsonb_build_object('job_id',jid);
end $$;
revoke all on function public.hq_schedule_estimate(jsonb) from public,anon,authenticated;
grant execute on function public.hq_schedule_estimate(jsonb) to authenticated;
