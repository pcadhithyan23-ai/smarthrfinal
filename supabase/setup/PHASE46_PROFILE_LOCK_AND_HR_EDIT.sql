-- REVIEW BEFORE APPLYING IN SUPABASE SQL EDITOR. Requires Phase 19 + Phase 45.
-- Existing submissions are grandfathered as locked to avoid accidentally reopening edits.
alter table public.employee_self_service_details
  add column if not exists profile_submitted_at timestamptz;
update public.employee_self_service_details d
set profile_submitted_at = coalesce(d.updated_at, now())
where profile_submitted_at is null
  and exists (select 1 from public.employee_records r where r.user_id = d.user_id
    and (nullif(btrim(coalesce(r.phone,'')), '') is not null
      or nullif(btrim(coalesce(r.address,'')), '') is not null));

-- Submit contact and DOB exactly once; row lock protects concurrent requests.
create or replace function public.employee_submit_my_profile(
  p_phone text, p_address text, p_dob date)
returns void language plpgsql security definer set search_path = '' as $$
declare v_uid uuid := auth.uid(); v_submitted timestamptz;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  if nullif(btrim(p_phone),'') is null or nullif(btrim(p_address),'') is null
    or p_dob is null or p_dob > current_date or p_dob < date '1900-01-01'
    then raise exception 'Valid phone, address and date of birth are required'; end if;
  insert into public.employee_self_service_details(user_id) values (v_uid)
    on conflict (user_id) do nothing;
  select profile_submitted_at into v_submitted
    from public.employee_self_service_details where user_id=v_uid for update;
  if v_submitted is not null then
    raise exception 'Profile already submitted. Contact HR for changes';
  end if;
  update public.employee_records set phone=btrim(p_phone), address=btrim(p_address),
    date_of_birth=p_dob where user_id=v_uid;
  if not found then raise exception 'Employee record not found'; end if;
  update public.employee_self_service_details set profile_submitted_at=now(),
    updated_at=now() where user_id=v_uid;
end; $$;
revoke all on function public.employee_submit_my_profile(text,text,date) from public;
grant execute on function public.employee_submit_my_profile(text,text,date) to authenticated;

-- Prevent employee from adding identity fields after final profile submission.
-- Keep existing per-field identity RPC behavior for employees before final submission.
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
  select * into v_old from public.employee_self_service_details where user_id=v_uid for update;
  if v_old.profile_submitted_at is not null then
    raise exception 'Profile locked. Contact HR for changes'; end if;
  if (p_aadhaar is not null and nullif(v_old.aadhaar,'') is not null)
    or (p_pan is not null and nullif(v_old.pan,'') is not null)
    or (p_pf_number is not null and nullif(v_old.pf_number,'') is not null)
    or (p_esi_number is not null and nullif(v_old.esi_number,'') is not null)
    or (p_insurance_number is not null and nullif(v_old.insurance_number,'') is not null)
    or (p_photo_path is not null and nullif(v_old.photo_path,'') is not null)
    then raise exception 'Field already submitted. Contact HR'; end if;
  if p_aadhaar is not null and p_aadhaar !~ '^[0-9]{12}$' then raise exception 'Invalid Aadhaar'; end if;
  if p_pan is not null and upper(p_pan) !~ '^[A-Z]{5}[0-9]{4}[A-Z]$' then raise exception 'Invalid PAN'; end if;
  if p_photo_path is not null and p_photo_path !~ ('^' || v_uid::text || '/profile/[a-zA-Z0-9_-]+\.(jpg|jpeg|png)$')
    then raise exception 'Invalid photo path'; end if;
  update public.employee_self_service_details set
    aadhaar=coalesce(nullif(btrim(p_aadhaar),''),aadhaar),
    pan=coalesce(nullif(upper(btrim(p_pan)),''),pan),
    pf_number=coalesce(nullif(btrim(p_pf_number),''),pf_number),
    esi_number=coalesce(nullif(btrim(p_esi_number),''),esi_number),
    insurance_number=coalesce(nullif(btrim(p_insurance_number),''),insurance_number),
    photo_path=coalesce(p_photo_path,photo_path),updated_at=now() where user_id=v_uid;
end; $$;
revoke all on function public.employee_submit_my_identity(text,text,text,text,text,text) from public;
grant execute on function public.employee_submit_my_identity(text,text,text,text,text,text) to authenticated;

-- Restrict HR changes to authorized reviewers. Do not allow employee-side bypass.
create or replace function public.hr_update_employee_personal_details(
  p_user_id uuid, p_phone text, p_address text, p_aadhaar text, p_pan text,
  p_pf_number text, p_esi_number text, p_insurance_number text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.profiles p where p.id=auth.uid()
    and p.role in ('hr','super_admin') and p.status='active') then
    raise exception 'Not authorized'; end if;
  if p_aadhaar <> '' and p_aadhaar !~ '^[0-9]{12}$' then raise exception 'Invalid Aadhaar'; end if;
  if p_pan <> '' and upper(p_pan) !~ '^[A-Z]{5}[0-9]{4}[A-Z]$' then raise exception 'Invalid PAN'; end if;
  update public.employee_records set phone=nullif(btrim(p_phone),''),
    address=nullif(btrim(p_address),'') where user_id=p_user_id;
  if not found then raise exception 'Employee record not found'; end if;
  insert into public.employee_self_service_details(user_id) values(p_user_id)
    on conflict(user_id) do nothing;
  update public.employee_self_service_details set
    aadhaar=nullif(btrim(p_aadhaar),''), pan=nullif(upper(btrim(p_pan)),''),
    pf_number=nullif(btrim(p_pf_number),''), esi_number=nullif(btrim(p_esi_number),''),
    insurance_number=nullif(btrim(p_insurance_number),''), updated_at=now()
    where user_id=p_user_id;
end; $$;
revoke all on function public.hr_update_employee_personal_details(uuid,text,text,text,text,text,text,text) from public;
grant execute on function public.hr_update_employee_personal_details(uuid,text,text,text,text,text,text,text) to authenticated;

-- IMPORTANT: Revoke or restrict legacy employee_update_my_contact RPC separately,
-- otherwise it may allow employee edits despite the new UI lock. Inspect its definition
-- and existing role dependencies before revoking it in production.

-- Disable legacy direct employee contact update entry points to prevent bypass.
-- Review dependencies first; this revokes execute from all authenticated clients.
do $$
declare fn record;
begin
  for fn in
    select p.oid::regprocedure::text as signature
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname='employee_update_my_contact'
  loop
    execute format('revoke execute on function %s from public, authenticated', fn.signature);
  end loop;
end $$;
