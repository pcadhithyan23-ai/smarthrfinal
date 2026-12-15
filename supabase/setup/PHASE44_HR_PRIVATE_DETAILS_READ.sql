-- Phase 44: Review and apply manually in Supabase SQL Editor.
-- Enables authenticated HR / Super Admin to READ employee identity details.
-- This does not grant employees permission to edit submitted fields.
-- Confirm the roles used in your profiles table before running.
create or replace function public.smarthr_is_hr_reviewer()
returns boolean language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid())
      and p.role in ('hr', 'super_admin')
      and p.status = 'active'
  );
$$;
revoke all on function public.smarthr_is_hr_reviewer() from public;
grant execute on function public.smarthr_is_hr_reviewer() to authenticated;

drop policy if exists employee_self_details_read_hr on public.employee_self_service_details;
create policy employee_self_details_read_hr
on public.employee_self_service_details for select to authenticated
using (public.smarthr_is_hr_reviewer());

-- Existing private document bucket must already exist. Keep employee-specific
-- upload restrictions intact; this only adds read access for authorized HR.
drop policy if exists smarthr_hr_read_employee_photos on storage.objects;
create policy smarthr_hr_read_employee_photos
on storage.objects for select to authenticated
using (
  bucket_id = 'employee-private-documents'
  and public.smarthr_is_hr_reviewer()
);
