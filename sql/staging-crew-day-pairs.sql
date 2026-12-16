create table hq_finance.crew_day_pairs (
 worker_id uuid primary key references public.contractors(id) on delete cascade,
 required_id uuid not null references public.contractors(id),
 check(worker_id<>required_id)
);
alter table hq_finance.crew_day_pairs enable row level security;
revoke all on hq_finance.crew_day_pairs from public,anon,authenticated;
create function public.hq_crew_day_pairs() returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if public.green_team_is_owner() is not true then raise insufficient_privilege;end if;
 return coalesce((select jsonb_object_agg(worker_id,required_id) from hq_finance.crew_day_pairs),'{}'::jsonb);
end $$;
revoke all on function public.hq_crew_day_pairs() from public,anon;
grant execute on function public.hq_crew_day_pairs() to authenticated;
