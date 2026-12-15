-- Run once in Supabase SQL Editor, after reviewing your production policies.
-- Soft-removal preserves payroll/attendance history and employee references.
-- Only active super_admin users can invoke this function.
create or replace function public.admin_remove_employee_access(p_employee_id uuid)
returns void
language plpgsql
security definer
set search_path = public, auth
as $$
begin
  if auth.uid() is null or not exists (
    select 1 from public.profiles
    where id = auth.uid() and role = 'super_admin' and status = 'active'
  ) then
    raise exception 'Only an active Super Admin may remove employee access';
  end if;
  if p_employee_id = auth.uid() then
    raise exception 'You cannot remove your own account';
  end if;
  if not exists (select 1 from public.profiles where id = p_employee_id) then
    raise exception 'Employee not found';
  end if;
  if exists (select 1 from public.profiles where id = p_employee_id and role = 'super_admin') then
    raise exception 'Super Admin accounts cannot be removed using this action';
  end if;

  update public.profiles set status = 'removed' where id = p_employee_id;
  -- GoTrue ban: prevents subsequent authentication and token refresh.
  update auth.users
    set banned_until = 'infinity'::timestamptz,
        updated_at = now()
    where id = p_employee_id;
  -- Existing refresh tokens are invalidated. Already issued access JWTs may
  -- remain valid until expiry unless RLS also checks active profile status.
  delete from auth.refresh_tokens where user_id = p_employee_id::text;
end;
$$;
revoke all on function public.admin_remove_employee_access(uuid) from public, anon;
grant execute on function public.admin_remove_employee_access(uuid) to authenticated;
