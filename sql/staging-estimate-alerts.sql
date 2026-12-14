-- Recipient is configured privately per deployment. Do not replay staging events on activation.
create table hq_quotes.alert_settings(
 singleton boolean primary key default true check(singleton),
 recipient text not null check(recipient like '%_@_%._%')
);
create table hq_quotes.decision_alerts(
 estimate_id uuid primary key references hq_quotes.estimates(id),
 recipient text, decision text not null check(decision in ('Approved','Declined')),
 occurred_at timestamptz not null, seen_at timestamptz,
 email_state text not null default 'disabled' check(email_state in ('disabled','queued','sent','failed'))
);
revoke all on hq_quotes.alert_settings,hq_quotes.decision_alerts from public,anon,authenticated;
alter table hq_quotes.alert_settings enable row level security;
alter table hq_quotes.decision_alerts enable row level security;
create function hq_quotes.capture_decision() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 insert into hq_quotes.decision_alerts(estimate_id,recipient,decision,occurred_at)
 values(new.id,(select recipient from hq_quotes.alert_settings where singleton),new.status,new.responded_at)
 on conflict(estimate_id) do nothing;
 return new;
end $$;
revoke all on function hq_quotes.capture_decision() from public,anon,authenticated;
create trigger record_estimate_response after update of status on hq_quotes.estimates
for each row when(old.status='Pending' and new.status in ('Approved','Declined'))
execute function hq_quotes.capture_decision();

create function public.hq_estimate_alerts(mark_seen uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if not exists(select from public.owner_accounts where user_id=auth.uid()) then raise insufficient_privilege;end if;
 if mark_seen is not null then
  update hq_quotes.decision_alerts set seen_at=now() where estimate_id=mark_seen and seen_at is null;
 end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',a.estimate_id,'customer',e.customer,
  'decision',a.decision,'occurred_at',a.occurred_at) order by a.occurred_at desc)
  from hq_quotes.decision_alerts a join hq_quotes.estimates e on e.id=a.estimate_id where a.seen_at is null),'[]'::jsonb);
end $$;
revoke all on function public.hq_estimate_alerts(uuid) from public,anon,authenticated;
grant execute on function public.hq_estimate_alerts(uuid) to authenticated;
