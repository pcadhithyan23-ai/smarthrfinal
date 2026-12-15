-- SmartHr Phase 91: Comp Off ledger and HR reporting
-- Run after PHASE90_COMP_OFF_MANUAL_ADJUSTMENT.sql.

CREATE OR REPLACE FUNCTION public.smarthr_comp_off_ledger(
  p_start_date date DEFAULT NULL,
  p_end_date date DEFAULT NULL,
  p_employee_id uuid DEFAULT NULL
)
RETURNS TABLE (
  event_id text,
  employee_id uuid,
  employee_name text,
  event_type text,
  days numeric,
  event_date date,
  reason text,
  actor_name text,
  created_at timestamptz
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF NOT public.has_hr_role() THEN
    RAISE EXCEPTION 'HR access required';
  END IF;
  IF p_start_date IS NOT NULL AND p_end_date IS NOT NULL AND p_end_date < p_start_date THEN
    RAISE EXCEPTION 'End date cannot be before start date';
  END IF;

  RETURN QUERY
  SELECT q.event_id, q.employee_id, q.employee_name, q.event_type,
         q.days, q.event_date, q.reason, q.actor_name, q.created_at
  FROM (
    SELECT ('OT-' || c.id::text) AS event_id,
           c.employee_id,
           COALESCE(ep.full_name, 'Employee') AS employee_name,
           'Credit'::text AS event_type,
           c.credit_days AS days,
           o.work_date AS event_date,
           COALESCE(o.reason, 'Approved OT settled as Comp Off') AS reason,
           COALESCE(ap.full_name, 'System') AS actor_name,
           c.created_at
    FROM public.comp_off_credits c
    JOIN public.overtime_requests o ON o.id = c.overtime_request_id
    LEFT JOIN public.profiles ep ON ep.id = c.employee_id
    LEFT JOIN public.profiles ap ON ap.id = o.reviewer_id
    WHERE o.status = 'approved' AND o.settlement_type = 'comp_off'

    UNION ALL

    SELECT ('ADJ-' || a.id::text),
           a.employee_id,
           COALESCE(ep.full_name, 'Employee'),
           CASE WHEN a.adjustment_days > 0 THEN 'Manual credit' ELSE 'Manual deduction' END,
           a.adjustment_days,
           a.created_at::date,
           a.reason,
           COALESCE(ap.full_name, 'HR user'),
           a.created_at
    FROM public.comp_off_balance_adjustments a
    LEFT JOIN public.profiles ep ON ep.id = a.employee_id
    LEFT JOIN public.profiles ap ON ap.id = a.adjusted_by

    UNION ALL

    SELECT ('LEAVE-' || l.id::text),
           l.employee_id,
           COALESCE(ep.full_name, 'Employee'),
           'Used'::text,
           -((l.end_date - l.start_date + 1)::numeric),
           l.start_date,
           COALESCE(l.reason, 'Approved Comp Off leave'),
           COALESCE(ap.full_name, 'HR user'),
           COALESCE(l.reviewed_at, l.created_at)
    FROM public.leave_requests l
    LEFT JOIN public.profiles ep ON ep.id = l.employee_id
    LEFT JOIN public.profiles ap ON ap.id = l.reviewed_by
    WHERE l.leave_type = 'comp_off' AND l.status = 'approved'
  ) q
  WHERE (p_employee_id IS NULL OR q.employee_id = p_employee_id)
    AND (p_start_date IS NULL OR q.event_date >= p_start_date)
    AND (p_end_date IS NULL OR q.event_date <= p_end_date)
  ORDER BY q.created_at DESC;
END;
$function$;

REVOKE ALL ON FUNCTION public.smarthr_comp_off_ledger(date,date,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.smarthr_comp_off_ledger(date,date,uuid) TO authenticated;
