-- SmartHr Phase 130: Fix ambiguous ORDER BY created_at in admin_manual_correction_history RPC
-- Safe & idempotent: run once in Supabase SQL Editor.

BEGIN;

CREATE OR REPLACE FUNCTION public.admin_manual_correction_history(
  p_employee_id uuid DEFAULT NULL,
  p_limit integer DEFAULT 150
)
RETURNS TABLE (
  id text,
  employee_id uuid,
  employee_name text,
  session_id uuid,
  actor_id uuid,
  actor_name text,
  action text,
  old_clock_in timestamptz,
  old_clock_out timestamptz,
  new_clock_in timestamptz,
  new_clock_out timestamptz,
  reason text,
  created_at timestamptz
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF auth.uid() IS NULL OR NOT public.has_module_access('Attendance Management') THEN
    RAISE EXCEPTION 'Only authorized HR, Manager, or Super Admin can view manual correction history';
  END IF;

  RETURN QUERY
  SELECT
    q.id,
    q.employee_id,
    q.employee_name,
    q.session_id,
    q.actor_id,
    q.actor_name,
    q.action,
    q.old_clock_in,
    q.old_clock_out,
    q.new_clock_in,
    q.new_clock_out,
    q.reason,
    q.created_at
  FROM (
    SELECT
      coalesce(to_jsonb(h) ->> 'id', concat(h.employee_id::text, '_', coalesce(h.session_id::text, ''), '_', coalesce(h.new_clock_in::text, ''))) AS id,
      h.employee_id,
      coalesce(emp.full_name, 'Employee') AS employee_name,
      h.session_id,
      h.actor_id,
      coalesce(act.full_name, 'Admin') AS actor_name,
      h.action,
      h.old_clock_in,
      h.old_clock_out,
      h.new_clock_in,
      h.new_clock_out,
      h.reason,
      coalesce(
        (to_jsonb(h) ->> 'created_at')::timestamptz,
        (to_jsonb(h) ->> 'changed_at')::timestamptz,
        (to_jsonb(h) ->> 'adjusted_at')::timestamptz
      ) AS created_at
    FROM public.attendance_manual_change_history h
    LEFT JOIN public.profiles emp ON emp.id = h.employee_id
    LEFT JOIN public.profiles act ON act.id = h.actor_id
    WHERE (p_employee_id IS NULL OR h.employee_id = p_employee_id)
  ) q
  ORDER BY q.created_at DESC NULLS LAST
  LIMIT least(greatest(coalesce(p_limit, 150), 1), 300);
END;
$function$;

REVOKE ALL ON FUNCTION public.admin_manual_correction_history(uuid, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.admin_manual_correction_history(uuid, integer) TO authenticated;

COMMIT;
