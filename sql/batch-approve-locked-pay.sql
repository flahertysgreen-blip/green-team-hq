create function public.hq_batch_approve(entries jsonb) returns integer
language plpgsql security invoker set search_path='' as $$
declare e jsonb; n integer:=0;
begin
 if jsonb_typeof(entries) is distinct from 'array' or jsonb_array_length(entries)=0 then raise exception 'Select pay entries'; end if;
 for e in select value from jsonb_array_elements(entries) order by value->>'job',value->>'assignment' loop
 if (e->>'prior')::numeric is null or (e->>'prior')::numeric<=0 or e->>'close' is distinct from entries->0->>'close' then raise exception 'Review individually';end if;
 if public.hq_close_pay(e||jsonb_build_object('amount',e->'prior','reason','Owner batch approval')) is not true then raise exception 'Refresh payroll';end if;
 n:=n+1;
 end loop;
 return n;
end $$;
revoke all on function public.hq_batch_approve(jsonb) from public,anon;
grant execute on function public.hq_batch_approve(jsonb) to authenticated;