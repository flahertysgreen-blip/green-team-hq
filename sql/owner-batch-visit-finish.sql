create or replace function public.hq_finish_day(stops jsonb) returns integer
language plpgsql security definer set search_path='' as $$
declare s jsonb; j public.jobs; w uuid; n integer:=0; d date;
begin
 if public.green_team_is_owner() is not true then raise insufficient_privilege; end if;
 if jsonb_typeof(stops) is distinct from 'array' or jsonb_array_length(stops) not between 1 and 100 then raise exception 'Choose 1 to 100 visits.'; end if;
 for s in select value from jsonb_array_elements(stops) order by value->>'job' loop
  select * into strict j from public.jobs where id=(s->>'job')::uuid for update;
  d:=coalesce(d,j.scheduled_date);
  if d is null or j.scheduled_date is distinct from d or j.completion_reported_at is not null
    or j.status not in ('Available','Assigned','In Progress','Accepted') or j.finished_at is not null
    or exists(select from public.job_assignments where job_id=j.id and lower(trim(status)) not in ('accepted','assigned'))
  then raise exception 'Visit changed or has an outstanding offer. Refresh and review individually.';end if;
  if jsonb_typeof(s->'workers') is distinct from 'array' or jsonb_array_length(s->'workers')=0 then raise exception 'Select the crew.';end if;
  if s->>'add'='true' then
   if j.status<>'Available' or exists(select from public.job_assignments where job_id=j.id) or exists(select from public.job_activity where job_id=j.id) then raise exception 'Crew changed. Refresh.';end if;
   for w in select value::uuid from jsonb_array_elements_text(s->'workers') loop
    if not exists(select from public.contractors where id=w and active) or exists(select from public.job_assignments where job_id=j.id and contractor_id=w) then raise exception 'Check crew selection.';end if;
    insert into public.job_assignments(job_id,contractor_id,status,pay_approved) values(j.id,w,'Assigned',false);
   end loop;
  end if;
  perform public.hq_confirm_finish(s||jsonb_build_object('confirmed_day',d));
  n:=n+1;
 end loop;
 return n;
end $$;
revoke all on function public.hq_finish_day(jsonb) from public,anon;
grant execute on function public.hq_finish_day(jsonb) to authenticated;