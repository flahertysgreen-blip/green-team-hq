-- Keep historical payees even after a worker leaves the roster.
alter table hq_finance.cash_log add column worker_id uuid, add column worker_name text;
CREATE OR REPLACE FUNCTION public.hq_financial_health(last_month date, entry jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare person uuid; payee text; first_day date; cutoff date; local_day date:=(now() at time zone 'America/New_York')::date;
begin
 if public.green_team_is_owner() is not true then raise insufficient_privilege;end if;
 if last_month is null or not isfinite(last_month) or extract(day from last_month)<>1 or last_month>local_day then raise exception 'Choose a current or past month.';end if;
 first_day:=(last_month-interval '11 months')::date;
 cutoff:=least(local_day+1,(last_month+interval '1 month')::date);
 if entry is not null then
  if entry->>'action'='void' then
   update hq_finance.cash_log set voided_at=now() where id=(entry->>'id')::uuid and voided_at is null and day>=first_day and day<cutoff;
  elsif entry->>'action'='add' and (entry->>'day')::date>=first_day and (entry->>'day')::date<cutoff then
   if entry->>'category'='Crew paid' then
    select id,name into person,payee from public.contractors where id=(entry->>'worker_id')::uuid;
    if person is null then raise exception 'Choose a crew member.';end if;
   end if;
   insert into hq_finance.cash_log(id,day,category,cents,memo,worker_id,worker_name) values((entry->>'id')::uuid,(entry->>'day')::date,entry->>'category',(entry->>'cents')::bigint,trim(entry->>'memo'),person,payee)
    on conflict(id) do nothing;
  else raise exception 'Check the entry date and action.';end if;
 end if;
 return jsonb_build_object(
 'roster',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',name,'active',active) order by name,id) from public.contractors),'[]'::jsonb),
 'entries',coalesce((select jsonb_agg(jsonb_build_object('day',day,'category',category,'cents',cents,'memo',memo,'id',id,'worker_id',worker_id,'worker_name',worker_name) order by day desc,created_at desc)
 from hq_finance.cash_log where voided_at is null and day>=first_day and day<cutoff),'[]'::jsonb),
 'payments',coalesce((select jsonb_agg(jsonb_build_object('day',paid_day,'cents',round(amount*100)))
 from (select (paid_at at time zone 'America/New_York')::date paid_day,amount from public.invoices where paid_at is not null and amount>0 and lower(trim(coalesce(status,''))) not in ('void','voided','cancelled','canceled','refunded')) x
 where paid_day>=first_day and paid_day<cutoff),'[]'::jsonb),
 'undated',(select count(*) from public.invoices where paid_at is null and lower(trim(status))='paid'));
end $function$
;
