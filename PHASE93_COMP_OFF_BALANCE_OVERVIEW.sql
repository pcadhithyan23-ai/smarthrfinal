-- SmartHr Phase 93: HR Comp Off balance overview
-- Run after Phase 90, Phase 91 and Phase 92 migrations.

CREATE OR REPLACE FUNCTION public.smarthr_comp_off_balance_overview()
RETURNS TABLE (
  employee_id uuid,
  employee_name text,
  total_credits numeric,
  total_used numeric,
  manual_adjustments numeric,
  available_balance numeric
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

  RETURN QUERY
  WITH credit_totals AS (
    SELECT c.employee_id, COALESCE(SUM(c.credit_days), 0)::numeric AS total_credits
    FROM public.comp_off_credits c
    JOIN public.overtime_requests o ON o.id = c.overtime_request_id
    WHERE o.status = 'approved' AND o.settlement_type = 'comp_off'
    GROUP BY c.employee_id
  ), leave_totals AS (
    SELECT l.employee_id,
           COALESCE(SUM(l.end_date - l.start_date + 1), 0)::numeric AS total_used
    FROM public.leave_requests l
    WHERE l.leave_type = 'comp_off' AND l.status = 'approved'
    GROUP BY l.employee_id
  ), adjustment_totals AS (
    SELECT a.employee_id, COALESCE(SUM(a.adjustment_days), 0)::numeric AS manual_adjustments
    FROM public.comp_off_balance_adjustments a
    GROUP BY a.employee_id
  )
  SELECT p.id,
         COALESCE(p.full_name, 'Unnamed employee'),
         COALESCE(c.total_credits, 0),
         COALESCE(l.total_used, 0),
         COALESCE(a.manual_adjustments, 0),
         GREATEST(0, COALESCE(c.total_credits, 0) + COALESCE(a.manual_adjustments, 0) - COALESCE(l.total_used, 0))
  FROM public.profiles p
  LEFT JOIN credit_totals c ON c.employee_id = p.id
  LEFT JOIN leave_totals l ON l.employee_id = p.id
  LEFT JOIN adjustment_totals a ON a.employee_id = p.id
  ORDER BY p.full_name NULLS LAST;
END;
$function$;

REVOKE ALL ON FUNCTION public.smarthr_comp_off_balance_overview() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.smarthr_comp_off_balance_overview() TO authenticated;
