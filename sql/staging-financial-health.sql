-- Owner-only staging records. Independent of invoices and payroll approvals.
create schema hq_finance;
revoke all on schema hq_finance from public,anon,authenticated;
create table hq_finance.cash_log(
 id uuid primary key, day date not null, category text not null check(category in
 ('Outside payment','Crew paid','Fuel','Materials','Equipment & repairs','Insurance','Storage','Software','Processing fees','Advertising','Other operating costs','Refund')),
 cents bigint not null check(cents between 1 and 999999999), memo text not null check(length(trim(memo)) between 1 and 150),
 recorded_by uuid not null default auth.uid(), created_at timestamptz not null default now(), voided_at timestamptz);
alter table hq_finance.cash_log enable row level security;
revoke all on hq_finance.cash_log from public,anon,authenticated;
create function public.hq_financial_health(last_month date, entry jsonb default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare first_day date; cutoff date; local_day date:=(now() at time zone 'America/New_York')::date;
begin
 if public.green_team_is_owner() is not true then raise insufficient_privilege;end if;
 if last_month is null or not isfinite(last_month) or extract(day from last_month)<>1 or last_month>local_day then raise exception 'Choose a current or past month.';end if;
 first_day:=(last_month-interval '11 months')::date;
 cutoff:=least(local_day+1,(last_month+interval '1 month')::date);
 if entry is not null then
  if entry->>'action'='void' then
   update hq_finance.cash_log set voided_at=now() where id=(entry->>'id')::uuid and voided_at is null and day>=first_day and day<cutoff;
  elsif entry->>'action'='add' and (entry->>'day')::date>=first_day and (entry->>'day')::date<cutoff then
   insert into hq_finance.cash_log(id,day,category,cents,memo) values((entry->>'id')::uuid,(entry->>'day')::date,entry->>'category',(entry->>'cents')::bigint,trim(entry->>'memo'))
    on conflict(id) do nothing;
  else raise exception 'Check the entry date and action.';end if;
 end if;
 return jsonb_build_object(
 'entries',coalesce((select jsonb_agg(jsonb_build_object('day',day,'category',category,'cents',cents,'memo',memo,'id',id) order by day desc,created_at desc)
 from hq_finance.cash_log where voided_at is null and day>=first_day and day<cutoff),'[]'::jsonb),
 'payments',coalesce((select jsonb_agg(jsonb_build_object('day',paid_day,'cents',round(amount*100)))
 from (select (paid_at at time zone 'America/New_York')::date paid_day,amount from public.invoices where paid_at is not null and amount>0 and lower(trim(coalesce(status,''))) not in ('void','voided','cancelled','canceled','refunded')) x
 where paid_day>=first_day and paid_day<cutoff),'[]'::jsonb),
 'undated',(select count(*) from public.invoices where paid_at is null and lower(trim(status))='paid'));
end $$;
revoke all on function public.hq_financial_health(date,jsonb) from public,anon,authenticated;
grant execute on function public.hq_financial_health(date,jsonb) to authenticated;
