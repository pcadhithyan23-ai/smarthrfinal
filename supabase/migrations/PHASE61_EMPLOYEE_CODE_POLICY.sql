-- REVIEW BEFORE RUNNING: UUID keys in profiles/payroll/attendance are internal
-- relational keys; employee_records.employee_code is the HR-assigned display ID.
-- This script never generates, replaces, or renumbers employee codes.
-- 1. Audit unassigned and duplicate employee IDs first:
select user_id, employee_code from public.employee_records
where employee_code is null or btrim(employee_code) = '';
select btrim(employee_code) as employee_code, count(*) as duplicates
from public.employee_records
where employee_code is not null and btrim(employee_code) <> ''
group by btrim(employee_code) having count(*) > 1;
-- 2. After resolving any duplicates, manually execute the following statement
--    to enforce uniqueness for populated IDs (intentionally commented out):
-- create unique index if not exists employee_records_employee_code_unique_assigned
--   on public.employee_records (btrim(employee_code))
--   where employee_code is not null and btrim(employee_code) <> '';
-- 3. Existing rows without assigned codes must be completed by admin.
--    Do not introduce a generated default or replace internal UUID foreign keys.
