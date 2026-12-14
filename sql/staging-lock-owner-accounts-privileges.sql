begin;
revoke all on public.owner_accounts from authenticated,anon,public;
grant select on public.owner_accounts to authenticated;
commit;