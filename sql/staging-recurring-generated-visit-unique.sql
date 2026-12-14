-- Staging only: prevent concurrent generation of the same recurring visit.
-- Applies only to system-generated recurring jobs; manually created jobs remain flexible.
begin;
create unique index if not exists staging_unique_generated_recurring_visit
 on public.jobs (property_id,scheduled_date,lower(btrim(service_type)))
 where description = 'Generated from recurring schedule' and scheduled_date is not null;
commit;