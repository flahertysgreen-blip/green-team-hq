begin;
do $$ declare k uuid; source uuid; begin
select j.id into strict source from jobs j join properties p on p.id=j.property_id join customers c on c.id=p.customer_id where c.id in (select customer_id from service_pricing where active and customer_price=105.88) and exists(select from job_assignments where job_id=j.id) and j.scheduled_date='2026-12-19' limit 1;
insert into jobs(property_id,service_type,status,scheduled_date,from_estimate) select property_id,service_type,'Available',date '2026-12-18',false from jobs where id=source returning id into k;
insert into job_assignments(job_id,contractor_id,status,pay_approved) select k,contractor_id,'Assigned',false from job_assignments where job_id=source;
update jobs set status='Completed',finished_at='2026-12-18 16:00-05' where id=k;
if (select count(*) from job_assignments where job_id=k and agreed_pay between 9.76 and 9.78 and not pay_approved)<>2 or hq_schedule.biweekly_draft(k)<>0 then raise exception 'draft failed';end if;
end $$;
rollback;