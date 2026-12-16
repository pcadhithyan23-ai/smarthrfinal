-- Phase 123: Critical SQL bug fixes and Phase 122 consistency patches.
-- Safe and idempotent to run in Supabase SQL Editor on top of Phase 122.

BEGIN;

-- 1. Fix set_employee_default_shift:
-- Phase 110's trg_smarthr_default_shift_history trigger automatically logs
-- replaced recurring assignments into employee_default_shift_history using
-- (employee_id, shift_id, effective_from, replaced_at, replaced_by).
-- Remove the invalid explicit INSERT referencing non-existent changed_by column.
CREATE OR REPLACE FUNCTION public.set_employee_default_shift(
  p_employee uuid,
  p_shift uuid,
  p_effective_from date
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF NOT public.has_module_access('Shifts') THEN
    RAISE EXCEPTION 'HR/Admin required';
  END IF;
  IF p_effective_from IS NULL OR p_shift IS NULL OR NOT EXISTS(SELECT 1 FROM public.shift_templates WHERE id = p_shift) THEN
    RAISE EXCEPTION 'Invalid shift';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM public.profiles WHERE id = p_employee AND status = 'active') THEN
    RAISE EXCEPTION 'Employee inactive';
  END IF;
  INSERT INTO public.employee_default_shifts(employee_id, shift_id, effective_from, changed_by)
  VALUES(p_employee, p_shift, p_effective_from, auth.uid())
  ON CONFLICT(employee_id) DO UPDATE
    SET shift_id = excluded.shift_id,
        effective_from = excluded.effective_from,
        changed_by = auth.uid(),
        changed_at = now();
  INSERT INTO public.audit_events(actor_id, action, target_user_id, details)
  VALUES(auth.uid(), 'default_shift_changed', p_employee,
    jsonb_build_object('shift_id', p_shift, 'effective_from', p_effective_from));
END;
$function$;

-- 2. Fix hr_review_attendance_exception:
-- Allow reviewing exceptions on dates covered by a recurring shift
-- (employee_default_shifts or employee_default_shift_history), not only
-- one-off shift_assignments rows.
CREATE OR REPLACE FUNCTION public.hr_review_attendance_exception(
  p_employee_id uuid,
  p_work_date date,
  p_decision text,
  p_note text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_has_shift boolean := false;
BEGIN
  IF NOT public.has_any_module_access(ARRAY['Attendance Management', 'Reports']) THEN
    RAISE EXCEPTION 'HR/Admin role required';
  END IF;
  IF p_employee_id IS NULL OR NOT EXISTS(
    SELECT 1 FROM public.profiles WHERE id = p_employee_id
  ) THEN RAISE EXCEPTION 'Employee not found'; END IF;
  IF p_work_date IS NULL OR p_work_date > current_date THEN
    RAISE EXCEPTION 'Invalid review date'; END IF;
  IF p_decision NOT IN ('approved','rejected') THEN
    RAISE EXCEPTION 'Invalid decision'; END IF;
  IF char_length(trim(coalesce(p_note,''))) NOT BETWEEN 5 AND 500 THEN
    RAISE EXCEPTION 'Review note must be 5-500 characters'; END IF;

  v_has_shift := EXISTS (
    SELECT 1 FROM public.shift_assignments
    WHERE employee_id = p_employee_id AND work_date = p_work_date
  ) OR EXISTS (
    SELECT 1 FROM public.employee_default_shifts
    WHERE employee_id = p_employee_id AND effective_from <= p_work_date
  );

  IF NOT v_has_shift AND to_regclass('public.employee_default_shift_history') IS NOT NULL THEN
    EXECUTE 'SELECT EXISTS (SELECT 1 FROM public.employee_default_shift_history WHERE employee_id = $1 AND effective_from <= $2)'
      INTO v_has_shift
      USING p_employee_id, p_work_date;
  END IF;

  IF NOT v_has_shift THEN
    RAISE EXCEPTION 'No assigned shift for review date';
  END IF;

  INSERT INTO public.attendance_exception_reviews
    (employee_id, work_date, decision, note, reviewed_by, reviewed_at)
  VALUES (p_employee_id, p_work_date, p_decision, trim(p_note), auth.uid(), now())
  ON CONFLICT (employee_id, work_date) DO UPDATE SET
    decision = excluded.decision,
    note = excluded.note,
    reviewed_by = excluded.reviewed_by,
    reviewed_at = now();
END;
$function$;

-- 3. Fix extra_link_to_salary & extra_action:
-- Use Payroll module permission instead of hr_letters_admin() ('HR Letters'),
-- and keep extra_action('link') typed via extra_link_to_salary().
DO $$
BEGIN
  IF to_regclass('public.payroll_extra_payments') IS NOT NULL THEN
    EXECUTE $fn$
      CREATE OR REPLACE FUNCTION public.extra_link_to_salary(p_id uuid)
      RETURNS void
      LANGUAGE plpgsql
      SECURITY DEFINER
      SET search_path TO 'public', 'pg_temp'
      AS $inner$
      DECLARE
        e public.payroll_extra_payments%ROWTYPE;
        v_item_id uuid;
        v_run_status text;
      BEGIN
        IF NOT public.has_module_access('Payroll') THEN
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
      $inner$;
    $fn$;

    EXECUTE 'REVOKE ALL ON FUNCTION public.extra_link_to_salary(uuid) FROM PUBLIC, anon';
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.extra_link_to_salary(uuid) TO authenticated';

    EXECUTE $fn$
      CREATE OR REPLACE FUNCTION public.extra_action(
        p_id uuid,
        p_action text,
        p_reference text DEFAULT NULL
      )
      RETURNS void
      LANGUAGE plpgsql
      SECURITY DEFINER
      SET search_path TO 'public', 'pg_temp'
      AS $inner$
      DECLARE
        e public.payroll_extra_payments%ROWTYPE;
      BEGIN
        IF NOT public.has_module_access('Payroll') THEN RAISE EXCEPTION 'Not authorized'; END IF;
        IF p_action = 'link' THEN
          PERFORM public.extra_link_to_salary(p_id);
          RETURN;
        END IF;

        SELECT * INTO STRICT e FROM public.payroll_extra_payments WHERE id = p_id FOR UPDATE;
        IF p_action = 'approve' AND e.status = 'Pending' THEN
          UPDATE public.payroll_extra_payments SET status = 'Approved' WHERE id = p_id;
        ELSIF p_action = 'pay' AND e.status = 'Approved' AND e.mode = 'Separate' AND length(trim(coalesce(p_reference,''))) > 0 THEN
          UPDATE public.payroll_extra_payments SET status = 'Paid', paid_at = now(), payment_reference = p_reference WHERE id = p_id;
          INSERT INTO public.smarthr_notifications(recipient_id, title, body, event_type)
          VALUES(e.employee_id, e.kind || ' payment', 'Your payment has been confirmed. Open My Payslips.', 'payroll_extra');
        ELSE
          RAISE EXCEPTION 'Action not available';
        END IF;
      END;
      $inner$;
    $fn$;

    EXECUTE 'REVOKE ALL ON FUNCTION public.extra_action(uuid,text,text) FROM PUBLIC, anon';
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.extra_action(uuid,text,text) TO authenticated';
  END IF;
END $$;

-- 4. Fix payroll_mark_reviewed:
-- Match generated column definition `net = GREATEST(0::numeric, gross - deductions)`
-- so heavy LOP / high-deduction employees do not falsely fail review gate.
CREATE OR REPLACE FUNCTION public.payroll_mark_reviewed(p_run uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $body$
DECLARE
  v_count integer;
BEGIN
  IF NOT public.has_hr_role() THEN RAISE EXCEPTION 'HR access required'; END IF;
  SELECT count(*) INTO v_count FROM public.payroll_items WHERE run_id = p_run;
  IF v_count = 0 THEN RAISE EXCEPTION 'No employee salaries to review'; END IF;
  IF EXISTS (
    SELECT 1 FROM public.payroll_items
    WHERE run_id = p_run
      AND (
        gross IS NULL
        OR net IS NULL
        OR deductions IS NULL
        OR net < 0
        OR gross < 0
        OR abs(GREATEST(0::numeric, gross - deductions) - net) > 0.02
      )
  ) THEN
    RAISE EXCEPTION 'Resolve salary calculation discrepancies before review';
  END IF;
  UPDATE public.payroll_runs
  SET reviewed_at = now(), reviewed_by = auth.uid()
  WHERE id = p_run AND status = 'draft';
  IF NOT FOUND THEN RAISE EXCEPTION 'Only draft payroll can be reviewed'; END IF;
END;
$body$;

REVOKE ALL ON FUNCTION public.payroll_mark_reviewed(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.payroll_mark_reviewed(uuid) TO authenticated;

-- 5. Fix salary_structure_versions RLS so employees can view accurate
-- pre-increment fixed/LOP figures on historical payslips and Managers with
-- Payroll/Reports access can also read them.
DO $$
BEGIN
  IF to_regclass('public.salary_structure_versions') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS salary_structure_versions_hr_read ON public.salary_structure_versions';
    EXECUTE $pol$
      CREATE POLICY salary_structure_versions_hr_read
      ON public.salary_structure_versions FOR SELECT TO authenticated
      USING (public.has_any_module_access(ARRAY['Payroll','Reports']) OR employee_id = (SELECT auth.uid()))
    $pol$;
  END IF;
END $$;

COMMIT;
