alter table public.customers add column billing_day smallint check(billing_day in (1,15));
create schema hq_visits;
revoke all on schema hq_visits from public,anon,authenticated;
create table hq_visits.photos(
 id uuid primary key default gen_random_uuid(),job_id uuid not null references public.jobs(id) on delete cascade,
 property_id uuid not null,author uuid not null, jpeg bytea not null, uploaded timestamptz default now(),
 unique(job_id,id)
);
create table hq_visits.reports(
 job_id uuid primary key references public.jobs(id) on delete cascade,
 property_id uuid not null, customer_id uuid not null, completed timestamptz not null,
 billing_day smallint, cents integer, photo_ids uuid[] not null, digest bytea unique not null, expires timestamptz not null
);
alter table hq_visits.photos enable row level security;
alter table hq_visits.reports enable row level security;
revoke all on all tables in schema hq_visits from public,anon,authenticated;

create function public.hq_add_after_photo(visit uuid,photo text) returns uuid
language plpgsql security definer set search_path='' as $$
declare j public.jobs; img bytea; result uuid;
begin
 select * into strict j from public.jobs where id=visit for update;
 if lower(j.status) in ('cancelled','canceled') or not exists(
  select from public.job_activity a where a.job_id=visit and a.event_type='completed'
  and (public.green_team_is_owner() or exists(select from public.contractors c
   join public.job_assignments s on s.contractor_id=c.id and s.job_id=visit
   where c.id=a.contractor_id and c.user_id=auth.uid() and c.active and lower(s.status) in ('accepted','assigned')
   and a.created_at>now()-interval '24 hours'))
 ) and not (coalesce(public.green_team_is_owner(),false) and (j.finished_at is not null or j.status='Completed'))
 then raise insufficient_privilege;end if;
 if (select count(*) from hq_visits.photos where job_id=visit)>=6 then raise exception 'Six photo limit reached';end if;
 if photo is null or length(photo)>550000 then raise exception 'Photo too large';end if;
 img:=decode(photo,'base64');
 if octet_length(img)<100 or substring(img from 1 for 3)<>decode('ffd8ff','hex')
 or right(encode(substring(img from octet_length(img)-1),'hex'),4)<>'ffd9' then raise exception 'JPEG required';end if;
 insert into hq_visits.photos(job_id,property_id,author,jpeg) values(visit,j.property_id,auth.uid(),img) returning id into result;
 return result;
end $$;
revoke all on function public.hq_add_after_photo(uuid,text) from public,anon,authenticated;
grant execute on function public.hq_add_after_photo(uuid,text) to authenticated;

create function public.hq_visit_owner(visit uuid,action text default 'view',selected uuid[] default null,amount_cents integer default null,expected_day integer default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare j public.jobs; secret text; stamp timestamptz; cid uuid; cycle smallint;
begin
 if public.green_team_is_owner() is not true or auth.uid() is null then raise insufficient_privilege;end if;
 select * into strict j from public.jobs where id=visit for update;
 if action='revoke' then delete from hq_visits.reports where job_id=visit;return 'true'::jsonb;end if;
 select customer_id into strict cid from public.properties where id=j.property_id;
 select billing_day into cycle from public.customers where id=cid for share;
 select coalesce(j.finished_at,max(created_at)) into stamp from public.job_activity where job_id=visit and event_type='completed';
 if action='view' then
  return jsonb_build_object('stamp',stamp,'day',cycle,'customer',cid,'property',j.property_id,
   'expires',(select expires from hq_visits.reports where job_id=visit),
   'photos',coalesce((select jsonb_agg(jsonb_build_object('id',id,'jpeg',encode(jpeg,'base64')) order by uploaded)
   from hq_visits.photos where job_id=visit and property_id=j.property_id),'[]'::jsonb));
 end if;
 if action is distinct from 'share' or stamp is null or lower(j.status) in ('cancelled','canceled')
  or coalesce(cardinality(selected),0)=0 or cardinality(selected)<>(select count(*) from hq_visits.photos
   where job_id=visit and property_id=j.property_id and id=any(selected)) then raise exception 'Check visit and photos.';end if;
 if cycle is distinct from expected_day then raise exception 'Refresh billing day before sharing.';end if;
 if cycle is null then
  if amount_cents is null or amount_cents not between 1 and 99999999 then raise exception 'Confirm per-visit amount.';end if;
  if exists(select from public.service_pricing where customer_id=cid and (property_id is null or property_id=j.property_id) and active and price_period='monthly')
  then raise exception 'Set the subscription day in Edit customer first.';end if;
  if exists(select from public.invoices where job_id=visit) then raise exception 'An invoice already exists. Review Billing.';end if;
 elsif amount_cents is not null then raise exception 'Subscription visits have no charge today.';end if;
 secret:=replace(gen_random_uuid()::text||gen_random_uuid()::text,'-','');
 delete from hq_visits.reports where job_id=visit;
 insert into hq_visits.reports values(visit,j.property_id,cid,stamp,cycle,amount_cents,selected,sha256(convert_to(secret,'UTF8')),now()+interval '30 days');
 return jsonb_build_object('token',secret);
end $$;
revoke all on function public.hq_visit_owner(uuid,text,uuid[],integer,integer) from public,anon,authenticated;
grant execute on function public.hq_visit_owner(uuid,text,uuid[],integer,integer) to authenticated;

create function public.hq_view_visit(secret text) returns jsonb
language sql security definer set search_path='' as $$
 select jsonb_build_object('completed',r.completed,'day',r.billing_day,'cents',r.cents,'photos',(select jsonb_agg(encode(f.jpeg,'base64') order by f.uploaded)
 from hq_visits.photos f where f.job_id=r.job_id and f.id=any(r.photo_ids)))
 from hq_visits.reports r join public.jobs j on j.id=r.job_id and j.property_id=r.property_id
 join public.properties p on p.id=r.property_id and p.customer_id=r.customer_id
 join public.customers c on c.id=r.customer_id and c.billing_day is not distinct from r.billing_day
 where secret ~ '^[0-9a-f]{64}$' and r.digest=sha256(convert_to(secret,'UTF8')) and r.expires>now()
 and lower(j.status) not in ('canceled','cancelled')
$$;
revoke all on function public.hq_view_visit(text) from public,anon,authenticated;
grant execute on function public.hq_view_visit(text) to anon,authenticated;
