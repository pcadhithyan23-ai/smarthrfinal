-- SmartHr Phase 90: HR manual Comp Off balance adjustments
-- Run in Supabase SQL Editor after Phase 87/89 migrations.

CREATE TABLE IF NOT EXISTS public.comp_off_balance_adjustments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  employee_id uuid NOT NULL,
  adjustment_days numeric(5,2) NOT NULL CHECK (adjustment_days <> 0),
  reason text NOT NULL CHECK (length(trim(reason)) >= 3),
  adjusted_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_comp_off_adjustments_employee_created
  ON public.comp_off_balance_adjustments(employee_id, created_at DESC);

ALTER TABLE public.comp_off_balance_adjustments ENABLE ROW LEVEL SECURITY;
-- No direct client write/read policies. Access is through SECURITY DEFINER RPCs.

CREATE OR REPLACE FUNCTION public.smarthr_comp_off_balance(p_employee_id uuid)
RETURNS numeric
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_credits numeric;
  v_used numeric;
  v_adjustments numeric;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  IF auth.uid() <> p_employee_id AND NOT public.has_hr_role() THEN
    RAISE EXCEPTION 'Access denied';
  END IF;

  SELECT COALESCE(SUM(c.credit_days), 0)
    INTO v_credits
  FROM public.comp_off_credits c
  JOIN public.overtime_requests o ON o.id = c.overtime_request_id
  WHERE c.employee_id = p_employee_id
    AND o.status = 'approved'
    AND o.settlement_type = 'comp_off';

  SELECT COALESCE(SUM(l.end_date - l.start_date + 1), 0)
    INTO v_used
  FROM public.leave_requests l
  WHERE l.employee_id = p_employee_id
    AND l.leave_type = 'comp_off'
    AND l.status = 'approved';

  SELECT COALESCE(SUM(a.adjustment_days), 0)
    INTO v_adjustments
  FROM public.comp_off_balance_adjustments a
  WHERE a.employee_id = p_employee_id;

  RETURN GREATEST(0, v_credits + v_adjustments - v_used);
END;
$function$;

CREATE OR REPLACE FUNCTION public.smarthr_adjust_comp_off_balance(
  p_employee_id uuid,
  p_adjustment_days numeric,
  p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_current numeric;
  v_new numeric;
  v_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF NOT public.has_hr_role() THEN
    RAISE EXCEPTION 'HR access required';
  END IF;
  IF p_employee_id IS NULL OR p_adjustment_days IS NULL OR p_adjustment_days = 0 THEN
    RAISE EXCEPTION 'Employee and non-zero adjustment are required';
  END IF;
  IF p_adjustment_days * 2 <> trunc(p_adjustment_days * 2) THEN
    RAISE EXCEPTION 'Adjustment must be in 0.5-day increments';
  END IF;
  IF length(trim(COALESCE(p_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'Please provide an adjustment reason (3+ characters)';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(p_employee_id::text, 0));
  v_current := public.smarthr_comp_off_balance(p_employee_id);
  v_new := v_current + p_adjustment_days;
  IF v_new < 0 THEN
    RAISE EXCEPTION 'Adjustment would make Comp Off balance negative. Current balance: %', v_current;
  END IF;

  INSERT INTO public.comp_off_balance_adjustments
    (employee_id, adjustment_days, reason, adjusted_by)
  VALUES
    (p_employee_id, p_adjustment_days, trim(p_reason), auth.uid())
  RETURNING id INTO v_id;
  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.smarthr_comp_off_adjustment_history(p_employee_id uuid)
RETURNS TABLE (
  id uuid,
  employee_id uuid,
  adjustment_days numeric,
  reason text,
  adjusted_by uuid,
  adjusted_by_name text,
  created_at timestamptz
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF auth.uid() <> p_employee_id AND NOT public.has_hr_role() THEN
    RAISE EXCEPTION 'Access denied';
  END IF;
  RETURN QUERY
  SELECT a.id, a.employee_id, a.adjustment_days, a.reason, a.adjusted_by,
         COALESCE(p.full_name, 'HR user'), a.created_at
  FROM public.comp_off_balance_adjustments a
  LEFT JOIN public.profiles p ON p.id = a.adjusted_by
  WHERE a.employee_id = p_employee_id
  ORDER BY a.created_at DESC;
END;
$function$;

GRANT EXECUTE ON FUNCTION public.smarthr_comp_off_balance(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.smarthr_adjust_comp_off_balance(uuid,numeric,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.smarthr_comp_off_adjustment_history(uuid) TO authenticated;
