-- SmartHr Phase 98: typed Bonus / Incentive / Arrears payroll integration
-- Run once in Supabase SQL Editor as postgres. Transactional; no rows are deleted.
BEGIN;

CREATE TABLE IF NOT EXISTS public.smarthr_schema_migrations (
  version text PRIMARY KEY,
  applied_at timestamptz NOT NULL DEFAULT now()
);

DO $phase98$
DECLARE
  v_bad record;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.smarthr_schema_migrations WHERE version = '98_typed_payroll_components'
  ) THEN
    LOCK TABLE public.payroll_items IN ACCESS EXCLUSIVE MODE;
    LOCK TABLE public.payroll_extra_payments IN SHARE ROW EXCLUSIVE MODE;

    -- Prevent a destructive historical reclassification. Legacy Incentive/Arrears
    -- were previously folded into bonus by extra_action(). Reconstruct only from
    -- linked With salary records, and abort if the old bonus total cannot cover it.
    SELECT p.id, p.bonus,
           COALESCE(SUM(e.amount) FILTER (WHERE e.kind IN ('Incentive','Arrears')), 0) AS typed_legacy
      INTO v_bad
      FROM public.payroll_items p
      JOIN public.payroll_extra_payments e
        ON e.item_id = p.id
       AND e.mode = 'With salary'
       AND e.status <> 'Cancelled'
       AND e.kind IN ('Incentive','Arrears')
     GROUP BY p.id, p.bonus
    HAVING COALESCE(p.bonus, 0) < COALESCE(SUM(e.amount), 0)
     LIMIT 1;
    IF FOUND THEN
      RAISE EXCEPTION 'Phase 98 stopped: payroll item % bonus (%) is lower than linked Incentive/Arrears total (%). Reconcile this record manually before migration.', v_bad.id, v_bad.bonus, v_bad.typed_legacy;
    END IF;

    ALTER TABLE public.payroll_items
      ADD COLUMN IF NOT EXISTS incentive numeric NOT NULL DEFAULT 0,
      ADD COLUMN IF NOT EXISTS arrears numeric NOT NULL DEFAULT 0;

    -- Preserve each payroll item's total gross by moving only traceable linked
    -- legacy Incentive/Arrears amounts out of bonus into their own columns.
    UPDATE public.payroll_items p
       SET incentive = x.incentive_amount,
           arrears = x.arrears_amount,
           bonus = COALESCE(p.bonus, 0) - x.incentive_amount - x.arrears_amount
      FROM (
        SELECT e.item_id,
               COALESCE(SUM(e.amount) FILTER (WHERE e.kind = 'Incentive'), 0) AS incentive_amount,
               COALESCE(SUM(e.amount) FILTER (WHERE e.kind = 'Arrears'), 0) AS arrears_amount
          FROM public.payroll_extra_payments e
         WHERE e.item_id IS NOT NULL
           AND e.mode = 'With salary'
           AND e.status <> 'Cancelled'
           AND e.kind IN ('Incentive','Arrears')
         GROUP BY e.item_id
      ) x
     WHERE p.id = x.item_id;

    -- Generated columns have no dependent views/functions per the dependency
    -- audit supplied for this project. DROP without CASCADE intentionally fails
    -- if an unexpected dependency exists.
    ALTER TABLE public.payroll_items DROP COLUMN gross;
    ALTER TABLE public.payroll_items DROP COLUMN net;
    ALTER TABLE public.payroll_items
      ADD COLUMN gross numeric GENERATED ALWAYS AS
        (basic + hra + allowances + bonus + incentive + arrears + overtime_pay) STORED,
      ADD COLUMN net numeric GENERATED ALWAYS AS
        (GREATEST(0::numeric, basic + hra + allowances + bonus + incentive + arrears + overtime_pay - deductions)) STORED;

    INSERT INTO public.smarthr_schema_migrations(version)
      VALUES ('98_typed_payroll_components');
  END IF;
END;
$phase98$;

DO $constraints$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'payroll_items_incentive_nonnegative') THEN
    ALTER TABLE public.payroll_items ADD CONSTRAINT payroll_items_incentive_nonnegative CHECK (incentive >= 0);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'payroll_items_arrears_nonnegative') THEN
    ALTER TABLE public.payroll_items ADD CONSTRAINT payroll_items_arrears_nonnegative CHECK (arrears >= 0);
  END IF;
END;
$constraints$;

-- Typed manual payroll adjustment. Existing payroll_adjust() remains available
-- for compatibility with older clients; the current SmartHr UI uses this RPC.
CREATE OR REPLACE FUNCTION public.payroll_adjust_typed(
  p_item uuid,
  p_bonus numeric,
  p_incentive numeric,
  p_arrears numeric,
  p_overtime numeric,
  p_deductions numeric
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_run_status text;
BEGIN
  IF NOT public.has_hr_role() THEN
    RAISE EXCEPTION 'HR access required';
  END IF;
  IF p_item IS NULL OR p_bonus IS NULL OR p_incentive IS NULL OR p_arrears IS NULL
     OR p_overtime IS NULL OR p_deductions IS NULL
     OR p_bonus < 0 OR p_incentive < 0 OR p_arrears < 0
     OR p_overtime < 0 OR p_deductions < 0
     OR p_bonus > 100000000 OR p_incentive > 100000000
     OR p_arrears > 100000000 OR p_overtime > 100000000
     OR p_deductions > 100000000 THEN
    RAISE EXCEPTION 'Invalid payroll amounts';
  END IF;

  SELECT r.status INTO v_run_status
    FROM public.payroll_items i
    JOIN public.payroll_runs r ON r.id = i.run_id
   WHERE i.id = p_item
   FOR UPDATE OF i, r;
  IF NOT FOUND THEN RAISE EXCEPTION 'Payroll item not found'; END IF;
  IF v_run_status <> 'draft' THEN RAISE EXCEPTION 'Only draft payroll can be adjusted'; END IF;

  UPDATE public.payroll_items
     SET bonus = p_bonus,
         incentive = p_incentive,
         arrears = p_arrears,
         overtime_pay = p_overtime,
         deductions = p_deductions
   WHERE id = p_item;
END;
$function$;

-- Safe, typed, idempotent link for approved With salary extra payments.
-- Separate payments are never included in payroll. The extra row is locked and
-- item_id is assigned only after a successful update of the draft payroll item.
CREATE OR REPLACE FUNCTION public.extra_link_to_salary(p_id uuid)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  e public.payroll_extra_payments%ROWTYPE;
  v_item_id uuid;
  v_run_status text;
BEGIN
  IF NOT public.hr_letters_admin() THEN
    RAISE EXCEPTION 'HR access required';
  END IF;

  SELECT * INTO e
    FROM public.payroll_extra_payments
   WHERE id = p_id
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Extra payment not found'; END IF;
  IF e.status <> 'Approved' OR e.mode <> 'With salary' THEN
    RAISE EXCEPTION 'Only approved With salary payments can be linked';
  END IF;
  IF e.item_id IS NOT NULL THEN
    RAISE EXCEPTION 'This extra payment is already linked to payroll';
  END IF;
  IF e.kind NOT IN ('Bonus','Incentive','Arrears') THEN
    RAISE EXCEPTION 'Unsupported extra payment type';
  END IF;

  SELECT i.id, r.status INTO v_item_id, v_run_status
    FROM public.payroll_items i
    JOIN public.payroll_runs r ON r.id = i.run_id
   WHERE i.employee_id = e.employee_id
     AND r.pay_month = date_trunc('month', e.period)::date
     AND r.status = 'draft'
   ORDER BY r.created_at DESC
   LIMIT 1
   FOR UPDATE OF i, r;
  IF NOT FOUND THEN RAISE EXCEPTION 'Draft payroll item for this employee and month was not found'; END IF;
  IF v_run_status <> 'draft' THEN RAISE EXCEPTION 'Extra payment can only be linked to a draft payroll'; END IF;

  IF e.kind = 'Bonus' THEN
    UPDATE public.payroll_items SET bonus = bonus + e.amount WHERE id = v_item_id;
  ELSIF e.kind = 'Incentive' THEN
    UPDATE public.payroll_items SET incentive = incentive + e.amount WHERE id = v_item_id;
  ELSE
    UPDATE public.payroll_items SET arrears = arrears + e.amount WHERE id = v_item_id;
  END IF;

  UPDATE public.payroll_extra_payments SET item_id = v_item_id WHERE id = e.id;
END;
$function$;

REVOKE ALL ON FUNCTION public.payroll_adjust_typed(uuid,numeric,numeric,numeric,numeric,numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.payroll_adjust_typed(uuid,numeric,numeric,numeric,numeric,numeric) TO authenticated;
REVOKE ALL ON FUNCTION public.extra_link_to_salary(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.extra_link_to_salary(uuid) TO authenticated;

COMMIT;

-- Post-migration checks
SELECT column_name, data_type, is_generated, generation_expression
FROM information_schema.columns
WHERE table_schema='public' AND table_name='payroll_items'
  AND column_name IN ('bonus','incentive','arrears','gross','net')
ORDER BY ordinal_position;

SELECT kind, mode, status, COUNT(*) AS records, COALESCE(SUM(amount),0) AS amount
FROM public.payroll_extra_payments
GROUP BY kind, mode, status
ORDER BY kind, mode, status;
