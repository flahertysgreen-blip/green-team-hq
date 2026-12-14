create schema if not exists hq_quotes;
revoke all on schema hq_quotes from public,anon,authenticated;
create table hq_quotes.estimates(
 id uuid primary key default gen_random_uuid(),
 property_id uuid not null references public.properties(id),
 customer_id uuid not null references public.customers(id),
 customer text not null, address text not null,
 scope text not null check(length(trim(scope)) between 1 and 3000),
 cents integer not null check(cents between 1 and 99999999),
 status text not null default 'Draft' check(status in ('Draft','Pending','Approved','Declined','Withdrawn')),
 token_hash bytea unique, expires_at timestamptz, responded_at timestamptz, signer text,
 created_at timestamptz not null default now(),created_by uuid not null default auth.uid(),
 revision integer not null default 1
);
revoke all on hq_quotes.estimates from public,anon,authenticated;
alter table hq_quotes.estimates enable row level security;

create function public.hq_estimate_owner(action text, args jsonb default '{}')
returns jsonb language plpgsql security definer set search_path='' as $$
declare q hq_quotes.estimates; secret text; pid uuid; cid uuid; cname text; addr text;
begin
 if not exists(select from public.owner_accounts where user_id=auth.uid()) then
  raise insufficient_privilege;
 end if;
 if action='list' then
  return coalesce((select jsonb_agg((to_jsonb(e)-'token_hash'-'created_by') order by e.created_at desc)
   from hq_quotes.estimates e),'[]'::jsonb);
 end if;
 if action='save' then
  pid:=(args->>'property_id')::uuid;
  select c.id,c.name,coalesce(nullif(p.address,''),p.property_name,'') into strict cid,cname,addr
  from public.properties p join public.customers c on c.id=p.customer_id where p.id=pid;
  if args->>'id' is null then
   insert into hq_quotes.estimates(property_id,customer_id,customer,address,scope,cents)
    values(pid,cid,cname,addr,trim(args->>'scope'),(args->>'cents')::int) returning * into q;
  else
   update hq_quotes.estimates set property_id=pid,customer_id=cid,customer=cname,address=addr,
    scope=trim(args->>'scope'),cents=(args->>'cents')::int,revision=revision+1
    where id=(args->>'id')::uuid and revision=(args->>'revision')::int and status='Draft' returning * into strict q;
  end if;
 elsif action='link' then
  secret:=replace(gen_random_uuid()::text||gen_random_uuid()::text,'-','');
  update hq_quotes.estimates set status='Pending',token_hash=sha256(convert_to(secret,'UTF8')),
   expires_at=now()+interval '14 days',revision=revision+1
   where id=(args->>'id')::uuid and revision=(args->>'revision')::int and status in ('Draft','Pending') returning * into strict q;
 elsif action='withdraw' then
  update hq_quotes.estimates set status='Withdrawn',token_hash=null,revision=revision+1
   where id=(args->>'id')::uuid and revision=(args->>'revision')::int and status in ('Draft','Pending') returning * into strict q;
 else raise exception 'Unknown action';end if;
 return jsonb_build_object('id',q.id,'revision',q.revision,'token',secret);
end $$;
revoke all on function public.hq_estimate_owner(text,jsonb) from public,anon,authenticated;
grant execute on function public.hq_estimate_owner(text,jsonb) to authenticated;

create function public.hq_estimate_review(secret text, decision text default null, signer_name text default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare q hq_quotes.estimates; h bytea;
begin
 if secret is null or secret !~ '^[0-9a-f]{64}$' then return null;end if;
 h:=sha256(convert_to(secret,'UTF8'));
 if decision is null then
  select * into q from hq_quotes.estimates where token_hash=h and expires_at>now();
 elsif decision in ('Approved','Declined') and length(trim(signer_name)) between 2 and 100 then
  update hq_quotes.estimates set status=decision,signer=trim(signer_name),responded_at=now(),revision=revision+1
   where token_hash=h and status='Pending' and expires_at>now() returning * into q;
 else return null;end if;
 if q.id is null then return null;end if;
 return jsonb_build_object('scope',q.scope,'address',q.address,'cents',q.cents,'status',q.status,'expires_at',q.expires_at);
end $$;
revoke all on function public.hq_estimate_review(text,text,text) from public,anon,authenticated;
grant execute on function public.hq_estimate_review(text,text,text) to anon,authenticated;
