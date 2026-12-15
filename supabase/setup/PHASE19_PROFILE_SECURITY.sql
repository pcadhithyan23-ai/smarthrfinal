-- SmartHr: Run manually in Supabase SQL editor after reviewing existing policies.
-- No existing employee_records or profiles columns are modified.
create table if not exists public.employee_self_service_details (
  user_id uuid primary key references auth.users(id) on delete cascade,
  aadhaar text, pan text, pf_number text, esi_number text,
  insurance_number text, photo_path text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint aadhaar_format check (aadhaar is null or aadhaar ~ '^[0-9]{12}$'),
  constraint pan_format check (pan is null or pan ~ '^[A-Z]{5}[0-9]{4}[A-Z]$')
);
alter table public.employee_self_service_details enable row level security;
revoke all on public.employee_self_service_details from anon, authenticated;
grant select on public.employee_self_service_details to authenticated;
drop policy if exists employee_self_details_read_self on public.employee_self_service_details;
create policy employee_self_details_read_self on public.employee_self_service_details
  for select to authenticated using (user_id = auth.uid());
-- SECURITY DEFINER function locks each nonempty field after its first submission.
create or replace function public.employee_submit_my_identity(
  p_aadhaar text default null, p_pan text default null,
  p_pf_number text default null, p_esi_number text default null,
  p_insurance_number text default null, p_photo_path text default null
) returns void language plpgsql security definer set search_path = '' as $$
declare v_uid uuid := auth.uid(); v_old public.employee_self_service_details%rowtype;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  insert into public.employee_self_service_details(user_id) values(v_uid)
    on conflict(user_id) do nothing;
  select * into v_old from public.employee_self_service_details
    where user_id = v_uid for update;
  if (p_aadhaar is not null and nullif(v_old.aadhaar,'') is not null)
    or (p_pan is not null and nullif(v_old.pan,'') is not null)
    or (p_pf_number is not null and nullif(v_old.pf_number,'') is not null)
    or (p_esi_number is not null and nullif(v_old.esi_number,'') is not null)
    or (p_insurance_number is not null and nullif(v_old.insurance_number,'') is not null)
    or (p_photo_path is not null and nullif(v_old.photo_path,'') is not null)
  then raise exception 'Submitted fields are locked. Contact HR for corrections'; end if;
  if p_photo_path is not null and (p_photo_path !~ ('^' || v_uid::text || '/profile/[a-zA-Z0-9_-]+\.(jpg|jpeg|png)$')) then
    raise exception 'Invalid profile photo path';
  end if;
  update public.employee_self_service_details set
    aadhaar = coalesce(nullif(btrim(p_aadhaar),''), aadhaar),
    pan = coalesce(nullif(upper(btrim(p_pan)),''), pan),
    pf_number = coalesce(nullif(btrim(p_pf_number),''), pf_number),
    esi_number = coalesce(nullif(btrim(p_esi_number),''), esi_number),
    insurance_number = coalesce(nullif(btrim(p_insurance_number),''), insurance_number),
    photo_path = coalesce(p_photo_path, photo_path), updated_at = now()
    where user_id = v_uid;
end $$;
revoke all on function public.employee_submit_my_identity(text,text,text,text,text,text) from public;
grant execute on function public.employee_submit_my_identity(text,text,text,text,text,text) to authenticated;
-- Existing 'employee-private-documents' storage bucket must have an authenticated
-- INSERT policy restricting object names to auth.uid() || '/profile/'.
-- Do not create broad bucket write access. Admin correction requires a separate audited workflow.
