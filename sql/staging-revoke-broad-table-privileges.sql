-- Security hardening: RLS does not protect TRUNCATE.
-- Remove broad table-level privileges not needed by browser clients.
begin;
revoke truncate,references,trigger on
 public.contractors,public.customers,public.properties,public.jobs,
 public.job_activity,public.service_pricing,public.invoices,
 public.recurring_services,public.recurring_pay_rules
 from authenticated;
commit;