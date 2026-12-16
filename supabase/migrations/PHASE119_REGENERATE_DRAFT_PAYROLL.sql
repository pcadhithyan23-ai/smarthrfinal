-- SmartHr v0.8 - Phase 119: Safely regenerate an existing draft payroll run.
-- Run in Supabase SQL Editor. Refuses approved runs or runs with paid items.

BEGIN;

CREATE OR REPLACE FUNCTION public.payroll_regenerate_draft(p_month date)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_id uuid;
  v_status text;
BEGIN
  IF NOT public.has_hr_role() THEN
    RAISE EXCEPTION 'HR access required';
  END IF;
  IF p_month IS NULL OR p_month <> date_trunc('month', p_month)::date THEN
    RAISE EXCEPTION 'Use first day of month';
  END IF;

  SELECT id, status
    INTO v_id, v_status
    FROM public.payroll_runs
   WHERE pay_month = p_month
   FOR UPDATE;

  IF v_id IS NOT NULL THEN
    IF v_status <> 'draft' THEN
      RAISE EXCEPTION 'Only draft payroll can be regenerated (current status: %)', v_status;
    END IF;

    IF EXISTS (
      SELECT 1
        FROM public.payroll_payment_confirmations c
        JOIN public.payroll_items i ON i.id = c.item_id
       WHERE i.run_id = v_id
    ) THEN
      RAISE EXCEPTION 'Confirmed payments exist for this run; cannot regenerate';
    END IF;

    IF EXISTS (
      SELECT 1
        FROM public.payroll_extra_payments e
        JOIN public.payroll_items i ON i.id = e.item_id
       WHERE i.run_id = v_id
         AND e.status = 'Paid'
    ) THEN
      RAISE EXCEPTION 'Paid extra payments reference this run; cannot regenerate';
    END IF;

    -- Unlink With-salary extra payments so HR can re-link them after regeneration.
    UPDATE public.payroll_extra_payments
       SET item_id = NULL
     WHERE item_id IN (
       SELECT id FROM public.payroll_items WHERE run_id = v_id
     );

    DELETE FROM public.payroll_items
     WHERE run_id = v_id;

    UPDATE public.payroll_runs
       SET reviewed_at = NULL,
           reviewed_by = NULL
     WHERE id = v_id;
  END IF;

  RETURN public.payroll_generate(p_month);
END;
$function$;

REVOKE ALL ON FUNCTION public.payroll_regenerate_draft(date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.payroll_regenerate_draft(date) TO authenticated;

COMMIT;
