-- SmartHr Phase 92: Employee self-service Comp Off ledger
-- Run AFTER PHASE90_COMP_OFF_MANUAL_ADJUSTMENT.sql and PHASE91_COMP_OFF_HISTORY_REPORTS.sql.

CREATE OR REPLACE FUNCTION public.smarthr_my_comp_off_ledger()
RETURNS TABLE (
  event_id text,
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
DECLARE
  v_employee_id uuid := auth.uid();
BEGIN
  IF v_employee_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  RETURN QUERY
  SELECT q.event_id, q.event_type, q.days, q.event_date, q.reason, q.actor_name, q.created_at
  FROM (
    SELECT ('OT-' || c.id::text) AS event_id,
           'Credit'::text AS event_type,
           c.credit_days AS days,
           o.work_date AS event_date,
           COALESCE(o.reason, 'Approved OT settled as Comp Off') AS reason,
           COALESCE(ap.full_name, 'HR') AS actor_name,
           c.created_at
    FROM public.comp_off_credits c
    JOIN public.overtime_requests o ON o.id = c.overtime_request_id
    LEFT JOIN public.profiles ap ON ap.id = o.reviewer_id
    WHERE c.employee_id = v_employee_id
      AND o.status = 'approved'
      AND o.settlement_type = 'comp_off'

    UNION ALL

    SELECT ('ADJ-' || a.id::text),
           CASE WHEN a.adjustment_days > 0 THEN 'Manual credit' ELSE 'Manual deduction' END,
           a.adjustment_days,
           a.created_at::date,
           a.reason,
           COALESCE(ap.full_name, 'HR'),
           a.created_at
    FROM public.comp_off_balance_adjustments a
    LEFT JOIN public.profiles ap ON ap.id = a.adjusted_by
    WHERE a.employee_id = v_employee_id

    UNION ALL

    SELECT ('LEAVE-' || l.id::text),
           'Used'::text,
           -((l.end_date - l.start_date + 1)::numeric),
           l.start_date,
           COALESCE(l.reason, 'Approved Comp Off leave'),
           COALESCE(ap.full_name, 'HR'),
           COALESCE(l.reviewed_at, l.created_at)
    FROM public.leave_requests l
    LEFT JOIN public.profiles ap ON ap.id = l.reviewed_by
    WHERE l.employee_id = v_employee_id
      AND l.leave_type = 'comp_off'
      AND l.status = 'approved'
  ) q
  ORDER BY q.created_at DESC;
END;
$function$;

REVOKE ALL ON FUNCTION public.smarthr_my_comp_off_ledger() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.smarthr_my_comp_off_ledger() TO authenticated;
