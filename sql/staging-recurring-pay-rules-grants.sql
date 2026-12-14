-- RLS on recurring_pay_rules remains owner-only; grants enable authenticated owner CRUD subject to that policy.
begin;
grant select,insert,update,delete on public.recurring_pay_rules to authenticated;
revoke all on public.recurring_pay_rules from anon,public;
commit;