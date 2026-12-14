-- One owner transaction for a new property, optional new customer and draft.
create function public.hq_estimate_intake(args jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
 cid uuid:=(args->>'customer_id')::uuid; pid uuid;
 cname text:=trim(args->>'customer_name'); street text:=trim(args->>'address');
begin
 if not exists(select from public.owner_accounts where user_id=auth.uid()) then
  raise insufficient_privilege;
 end if;
 if args->>'id' is not null or args->>'property_id' is not null or nullif(street,'') is null then
  raise exception 'Enter a new service address for this new draft.';
 end if;
 if cid is null then
  if nullif(cname,'') is null then raise exception 'Enter the customer name.';end if;
  perform pg_advisory_xact_lock(101,hashtext(lower(cname)));
  if exists(select from public.customers where lower(trim(name))=lower(cname)) then
   raise exception 'This name is already saved. Choose Existing customer or use a distinct full name.';
  end if;
  insert into public.customers(name,phone,email)
  values(cname,nullif(trim(args->>'phone'),''),nullif(trim(args->>'email'),'')) returning id into cid;
 else
  perform 1 from public.customers where id=cid for key share;
  if not found then raise exception 'Refresh Customers and try again.';end if;
 end if;
 perform pg_advisory_xact_lock(hashtext(lower(street)));
 if exists(select from public.properties where lower(trim(address))=lower(street)
  and (coalesce(trim(city),'')='' or coalesce(trim(args->>'city'),'')='' or lower(trim(city))=lower(trim(args->>'city')))) then
  raise exception 'Address already saved. Choose Existing property or include the unit number.';
 end if;
 insert into public.properties(customer_id,address,city,state,zip_code)
 values(cid,street,nullif(trim(args->>'city'),''),nullif(trim(args->>'state'),''),nullif(trim(args->>'zip_code'),''))
 returning id into pid;
 return public.hq_estimate_owner('save',jsonb_build_object('property_id',pid,'scope',args->>'scope','cents',args->>'cents'));
end $$;
revoke all on function public.hq_estimate_intake(jsonb) from public,anon,authenticated;
grant execute on function public.hq_estimate_intake(jsonb) to authenticated;
