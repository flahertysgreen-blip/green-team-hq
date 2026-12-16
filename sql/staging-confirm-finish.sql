-- Owner records the service finish separately from the original schedule and payroll approval.
create function public.hq_confirm_finish(args jsonb)
returns timestamptz language plpgsql security definer set search_path='' as $$
declare j public.jobs; actual timestamptz; local_time timestamp; report_id uuid;
 worker_ids uuid[]; expected uuid[]; last_event uuid;
begin
 if public.green_team_is_owner() is not true then raise insufficient_privilege;end if;
 select * into strict j from public.jobs where id=(args->>'job')::uuid for update;
 if j.finished_at is not null or lower(trim(j.status)) in ('cancelled','canceled','awaiting scheduling approval')
 or j.status is distinct from args->>'status' or j.scheduled_date is distinct from (args->>'scheduled')::date
 or j.property_id is distinct from (args->>'property')::uuid or j.service_type is distinct from args->>'service'
 then raise exception 'Job changed or already finished. Refresh before reviewing.';end if;
 perform 1 from public.job_assignments where job_id=j.id for update;
 select array_agg(contractor_id order by contractor_id) into worker_ids from public.job_assignments
 where job_id=j.id and lower(trim(status)) in ('accepted','assigned');
 select array_agg(v::uuid order by v::uuid) into expected from jsonb_array_elements_text(args->'workers') v;
 select id into last_event from public.job_activity where job_id=j.id order by created_at desc,id desc limit 1;
 if worker_ids is distinct from expected or last_event is distinct from (args->>'last_event')::uuid then
  raise exception 'Crew or activity changed. Refresh before reviewing.';end if;
 report_id:=(args->>'report')::uuid;
 if report_id is not null then
  select a.created_at into actual from public.job_activity a
   where a.id=report_id and a.job_id=j.id and a.contractor_id=any(worker_ids) and a.event_type='completed'
   and not exists(select from public.job_activity b where b.job_id=j.id and b.contractor_id=a.contractor_id
    and (b.created_at,b.id)>(a.created_at,a.id));
 else
  if (args->>'local') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}(:[0-9]{2})?$' then raise exception 'Enter an Eastern date and time.';end if;
  local_time:=(args->>'local')::timestamp;
  actual:=local_time at time zone 'America/New_York';
  if actual at time zone 'America/New_York'<>local_time
    or (actual-interval '1 hour') at time zone 'America/New_York'=local_time
    or (actual+interval '1 hour') at time zone 'America/New_York'=local_time then
   raise exception 'That local hour was skipped or repeated. Select an exact crew report.';end if;
 end if;
 if actual is null or not isfinite(actual) or actual>clock_timestamp() or actual<j.started_at then
  raise exception 'Check the finish time. It must follow the start and cannot be in the future.';end if;
 if (actual at time zone 'America/New_York')::date is distinct from (args->>'confirmed_day')::date then
  raise exception 'The service day changed. Refresh and check the date.';end if;
 if exists(select from public.invoices where job_id=j.id) then raise exception 'Review the linked invoice before changing completion.';end if;
 if exists(select from hq_visits.reports where job_id=j.id and expires>now() and completed<>actual) then
  raise exception 'Disable the existing service report link before changing its finish time.';end if;
 update public.jobs set status='Completed',finished_at=actual where id=j.id;
 return actual;
end $$;
revoke all on function public.hq_confirm_finish(jsonb) from public,anon,authenticated;
grant execute on function public.hq_confirm_finish(jsonb) to authenticated;
