alter table public.jobs add column route_begin time, add column route_end time;
grant select(route_begin,route_end) on public.jobs to authenticated;
create function public.hq_finish_route(stops jsonb,begin_time time,end_time time) returns integer
language plpgsql security definer set search_path='' as $$
declare n integer; payload jsonb;
begin
 if public.green_team_is_owner() is not true then raise insufficient_privilege; end if;
 if end_time is null or end_time>=time '24:00' or begin_time>=end_time then raise exception 'Check route times.';end if;
 select jsonb_agg(s||jsonb_build_object('local',(s->>'scheduled')||'T'||to_char(end_time,'HH24:MI:SS'),'report',null)) into payload from jsonb_array_elements(stops) s;
 n:=public.hq_finish_day(payload);
 update public.jobs set route_begin=begin_time,route_end=end_time where id in(select (s->>'job')::uuid from jsonb_array_elements(payload) s);
 return n;
end $$;
revoke all on function public.hq_finish_route(jsonb,time,time) from public,anon;
grant execute on function public.hq_finish_route(jsonb,time,time) to authenticated;
do $$ declare def text:=pg_get_functiondef('public.hq_view_visit(text)'::regprocedure);
begin
 if position('''completed'',r.completed' in def)=0 then raise exception 'Unexpected visit definition';end if;
 execute replace(def,'''completed'',r.completed','''route_finish'',j.route_end is not null,''completed'',r.completed');
end $$;