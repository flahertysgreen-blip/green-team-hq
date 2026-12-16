-- Approve completed work without reopening accepted offers.
create table hq_finance.close_approvals(
 assignment_id uuid primary key, job_id uuid not null, worker_id uuid not null,
 work_day date not null, close_day date not null,
 prior_amount numeric, approved_amount numeric not null,
 reason text not null, approved_by uuid not null, approved_at timestamptz not null default now()
);
alter table hq_finance.close_approvals enable row level security;
revoke all on hq_finance.close_approvals from public,anon,authenticated;

create function public.hq_close_pay(args jsonb) returns boolean
language plpgsql security definer set search_path='' as $$
declare
 j public.jobs; a public.job_assignments; amount numeric;
 d date; thursday date; note text;
begin
 if public.green_team_is_owner() is not true then raise insufficient_privilege;end if;
 select * into strict j from public.jobs where id=(args->>'job')::uuid for update;
 if lower(trim(coalesce(j.status,''))) in ('canceled','cancelled')
 or (lower(trim(coalesce(j.status,'')))<>'completed' and j.finished_at is null)
 or j.property_id is distinct from (args->>'property')::uuid
 or j.service_type is distinct from args->>'service'
 then raise exception 'Review the current completed job before approving.';end if;
 if j.finished_at is null or j.finished_at>now() then raise exception 'Confirm the actual finish time.';end if;
 d:=(j.finished_at at time zone 'America/New_York')::date;
 thursday:=d+(11-extract(dow from d)::int)%7;
 if d is null or d>(now() at time zone 'America/New_York')::date
 or d is distinct from (args->>'day')::date or thursday is distinct from (args->>'close')::date
 or j.finished_at is distinct from (args->>'finished')::timestamptz
 then raise exception 'Verify completion and Thursday close. Refresh payroll.';end if;
 select * into strict a from public.job_assignments where id=(args->>'assignment')::uuid for update;
 if a.job_id is distinct from j.id or a.contractor_id is null or a.contractor_id is distinct from (args->>'worker')::uuid
 or lower(trim(coalesce(a.status,''))) not in ('accepted','assigned') or a.status is distinct from args->>'status'
 or a.pay_approved or a.agreed_pay is distinct from (args->>'prior')::numeric
 then raise exception 'Assignment changed or already approved. Refresh payroll.';end if;
 if exists(select from public.job_assignments x where x.job_id=j.id and x.contractor_id=a.contractor_id
  and x.id<>a.id and lower(trim(x.status)) in ('assigned','accepted')) then raise exception 'Duplicate worker assignment.';end if;
 amount:=(args->>'amount')::numeric;note:=trim(args->>'reason');
 if amount is null or amount<0 or amount>9999999.99 or amount<>round(amount,2)
 or (a.agreed_pay is not null and amount<>a.agreed_pay) then raise exception 'Check the amount. Existing agreed pay cannot change.';end if;
 if length(coalesce(note,'')) not between 1 and 200 then raise exception 'Enter an approval note.';end if;
 insert into hq_finance.close_approvals(assignment_id,job_id,worker_id,work_day,close_day,prior_amount,approved_amount,reason,approved_by)
 values(a.id,j.id,a.contractor_id,d,thursday,a.agreed_pay,amount,note,auth.uid());
 update public.job_assignments set agreed_pay=amount,pay_approved=true where id=a.id;
 return true;
end $$;
revoke all on function public.hq_close_pay(jsonb) from public,anon,authenticated;
grant execute on function public.hq_close_pay(jsonb) to authenticated;
create function public.hq_close_history(period_end date) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
 if public.green_team_is_owner() is not true then raise insufficient_privilege;end if;
 return coalesce((select jsonb_agg(jsonb_build_object('worker',coalesce(c.name,x.worker_id::text),
 'job',x.job_id,'day',x.work_day,'initial',x.prior_amount is null,'amount',x.approved_amount,'reason',x.reason,'at',x.approved_at)
 order by x.approved_at desc) from hq_finance.close_approvals x left join public.contractors c on c.id=x.worker_id
 where close_day=period_end),'[]'::jsonb);
end $$;
revoke all on function public.hq_close_history(date) from public,anon,authenticated;
grant execute on function public.hq_close_history(date) to authenticated;
