-- Disposable PostgreSQL integration fixture. NEVER run against production.
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE anon NOLOGIN;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
 SELECT nullif(current_setting('test.user_id',true),'')::uuid
$$;
CREATE TABLE public.contractors(id uuid PRIMARY KEY);
CREATE TABLE public.jobs(id uuid PRIMARY KEY,scheduled_date date NOT NULL);
CREATE TABLE public.job_assignments(
 id uuid PRIMARY KEY,job_id uuid NOT NULL REFERENCES public.jobs(id),
 contractor_id uuid NOT NULL REFERENCES public.contractors(id),
 status text NOT NULL,agreed_pay numeric NOT NULL DEFAULT 25,
 UNIQUE(job_id,contractor_id)
);
CREATE FUNCTION public.is_green_team_owner() RETURNS boolean LANGUAGE sql STABLE AS $$
 SELECT current_setting('test.is_owner',true)='true'
$$;
INSERT INTO public.contractors VALUES
 ('11111111-1111-1111-1111-111111111111'),
 ('22222222-2222-2222-2222-222222222222');
INSERT INTO public.jobs VALUES
 ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','2026-12-14'),
 ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb','2026-12-14');
INSERT INTO public.job_assignments(id,job_id,contractor_id,status,agreed_pay) VALUES
 ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','11111111-1111-1111-1111-111111111111','offered',30),
 ('bbbbbbbb-0000-0000-0000-000000000002','bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb','11111111-1111-1111-1111-111111111111','accepted',35),
 ('cccccccc-0000-0000-0000-000000000003','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','22222222-2222-2222-2222-222222222222','offered',40);
SELECT set_config('test.user_id','99999999-9999-9999-9999-999999999999',false);
SELECT set_config('test.is_owner','true',false);
