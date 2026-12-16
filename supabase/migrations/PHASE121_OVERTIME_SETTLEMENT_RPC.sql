-- Phase 121: Atomic OT approval + optional Comp Off settlement RPC.
-- Fixes 42501 / RLS permission errors from direct client UPDATE on public.overtime_requests.

CREATE OR REPLACE FUNCTION public.review_overtime_with_settlement(
  p_id uuid,
  p_approve boolean,
  p_settlement_type text DEFAULT 'none',
  p_comp_off_credit_days numeric DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_settlement text;
  v_credit numeric(5,2);
BEGIN
  IF NOT public.has_hr_role() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  IF p_approve THEN
    v_settlement := lower(coalesce(nullif(trim(p_settlement_type), ''), 'none'));
    IF v_settlement NOT IN ('none', 'comp_off') THEN
      RAISE EXCEPTION 'Invalid OT settlement type';
    END IF;
    IF v_settlement = 'comp_off' THEN
      IF p_comp_off_credit_days IS NULL
         OR p_comp_off_credit_days NOT IN (0.5, 1.0) THEN
        RAISE EXCEPTION 'Select 0.5 or 1.0 Comp Off day before approval';
      END IF;
      v_credit := round(p_comp_off_credit_days, 2);
    ELSE
      v_credit := NULL;
    END IF;
  ELSE
    v_settlement := NULL;
    v_credit := NULL;
  END IF;

  UPDATE public.overtime_requests
  SET status = CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END,
      reviewer_id = auth.uid(),
      reviewed_at = now(),
      settlement_type = v_settlement,
      comp_off_credit_days = v_credit
  WHERE id = p_id
    AND status = 'pending'
    AND employee_id <> auth.uid();

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Request not available';
  END IF;
END;
$function$;

REVOKE ALL ON FUNCTION public.review_overtime_with_settlement(uuid, boolean, text, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.review_overtime_with_settlement(uuid, boolean, text, numeric) TO authenticated;
