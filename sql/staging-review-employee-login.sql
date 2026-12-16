-- The owner reviews an invited, verified login before attaching it to a scheduling profile.
-- Do not accept caller-supplied email as proof of account ownership.
create function public.hq_review_employee_login(worker uuid,expected_login uuid default null,expected_email text default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
 c public.contractors; login_id uuid; address text; verified boolean; invited boolean;
begin
 if public.green_team_is_owner() is not true then raise insufficient_privilege; end if;
 select * into c from public.contractors where id=worker and active is true for update;
 if not found or c.user_id is not null then raise exception 'Refresh this crew profile.';end if;
 address:=lower(trim(c.email));
 if coalesce(address,'')='' then return jsonb_build_object('state','missing');end if;
 if (select count(*) from public.contractors where lower(trim(email))=address)<>1 then
  return jsonb_build_object('state','duplicate');
 end if;
 if (select count(*) from auth.users where lower(trim(email))=address and deleted_at is null)<>1 then
  return jsonb_build_object('state','unavailable');
 end if;
 select u.id,u.email_confirmed_at is not null,u.invited_at is not null into login_id,verified,invited
 from auth.users u where lower(trim(u.email))=address and u.deleted_at is null
 and not coalesce(u.is_anonymous,false) and (u.banned_until is null or u.banned_until<=now())
 and not exists(select from public.owner_accounts o where o.user_id=u.id)
 and not exists(select from public.contractors x where x.user_id=u.id)
 for update;
 if not found or not invited then return jsonb_build_object('state','unavailable');end if;
 if not verified then return jsonb_build_object('state','pending');end if;
 if expected_login is null then
  return jsonb_build_object('state','ready','email',address,'login',login_id,'name',c.name);
 end if;
 if expected_login is distinct from login_id or expected_email is distinct from address then
  raise exception 'Refresh and verify the account again.';
 end if;
 update public.contractors set user_id=login_id where id=c.id and active and user_id is null;
 if not found then raise exception 'Crew profile changed.';end if;
 return jsonb_build_object('state','linked');
end $$;
revoke all on function public.hq_review_employee_login(uuid,uuid,text) from public,anon;
grant execute on function public.hq_review_employee_login(uuid,uuid,text) to authenticated;
