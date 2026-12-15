-- SmartHr v0.7 - Phase 114: salary increments with effective dates and history.
-- NOT EXECUTED by the author (no database available). Run on a staging copy first;
-- your project is PRODUCTION, so keep a text copy of the current definitions of
-- payroll_generate and payroll_set_salary (restoring them undoes the behaviour change).
-- Requires: public.salary_structures, public.profiles, public.payroll_runs,
-- public.has_hr_role(). Apply AFTER Phase 112 / 113 (it patches the live text).
--
-- Rules implemented
--  * Every salary amount change (basic, HRA, allowances, standard deductions) is a
--    VERSION with an effective date. The old salary stays in history.
--  * A payroll month uses the salary that applied on each day of that month. If an
--    increment starts mid-month the month is split by days (old salary for the days
--    before, new salary from the effective date). Attendance proration is unchanged.
--  * Re-opening an old month uses the salary of that time, never today's salary.
--  * salary_structures keeps the CURRENT salary (latest version already in effect),
--    so every other screen keeps working.
--  * Changes are refused from a month that already has an approved payroll.
--  * payroll_set_salary (used by the existing screens) now creates a version
--    effective from the first day of the current month, which is exactly the
--    effect it had on the current month before, while older months keep the old
--    salary. Identical values create no new version.
-- Not covered: daily-wage rates (employee_daily_wage) and OT rate / PF / ESI / TDS
-- settings stay "current value only".

BEGIN;

CREATE TABLE IF NOT EXISTS public.salary_structure_versions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  employee_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  effective_from date NOT NULL,
  basic numeric NOT NULL CHECK (basic >= 0),
  hra numeric NOT NULL CHECK (hra >= 0),
  allowances numeric NOT NULL CHECK (allowances >= 0),
  standard_deductions numeric NOT NULL CHECK (standard_deductions >= 0),
  note text,
  created_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid DEFAULT auth.uid(),
  UNIQUE (employee_id, effective_from)
);

ALTER TABLE public.salary_structure_versions ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS salary_structure_versions_hr_read ON public.salary_structure_versions;
CREATE POLICY salary_structure_versions_hr_read
  ON public.salary_structure_versions FOR SELECT TO authenticated
  USING (public.has_hr_role());
-- No write policy: rows are written only by the functions below.

-- Copies the latest version that is already in effect into salary_structures.
CREATE OR REPLACE FUNCTION public.payroll_apply_due_salary_versions()
RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_n integer;
BEGIN
  IF NOT public.has_hr_role() THEN RAISE EXCEPTION 'HR access required'; END IF;
  WITH latest AS (
    SELECT DISTINCT ON (v.employee_id) v.employee_id, v.basic, v.hra, v.allowances, v.standard_deductions
    FROM public.salary_structure_versions v
    WHERE v.effective_from <= (now() AT TIME ZONE 'Asia/Kolkata')::date
    ORDER BY v.employee_id, v.effective_from DESC
  ), upd AS (
    UPDATE public.salary_structures s
       SET basic = l.basic, hra = l.hra, allowances = l.allowances,
           standard_deductions = l.standard_deductions, updated_at = now()
      FROM latest l
     WHERE l.employee_id = s.employee_id
       AND (s.basic, s.hra, s.allowances, s.standard_deductions)
           IS DISTINCT FROM (l.basic, l.hra, l.allowances, l.standard_deductions)
    RETURNING 1
  )
  SELECT count(*) INTO v_n FROM upd;
  RETURN v_n;
END $$;
REVOKE ALL ON FUNCTION public.payroll_apply_due_salary_versions() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.payroll_apply_due_salary_versions() TO authenticated;

CREATE OR REPLACE FUNCTION public.payroll_schedule_salary_change(
  p_employee uuid, p_effective_from date,
  p_basic numeric, p_hra numeric, p_allowances numeric, p_deductions numeric,
  p_note text DEFAULT NULL
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_cur record;
  v_app record;
  v_has_cur boolean;
  v_has_app boolean;
BEGIN
  IF NOT public.has_hr_role() THEN RAISE EXCEPTION 'HR access required'; END IF;
  IF p_employee IS NULL OR NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = p_employee AND status = 'active') THEN
    RAISE EXCEPTION 'Active employee required';
  END IF;
  IF p_effective_from IS NULL THEN RAISE EXCEPTION 'Effective date is required'; END IF;
  IF p_effective_from < date '2000-01-02' OR p_effective_from > (current_date + interval '5 years')::date THEN
    RAISE EXCEPTION 'Effective date is out of range';
  END IF;
  IF p_basic IS NULL OR p_hra IS NULL OR p_allowances IS NULL OR p_deductions IS NULL
     OR least(p_basic, p_hra, p_allowances, p_deductions) < 0
     OR greatest(p_basic, p_hra, p_allowances, p_deductions) > 100000000 THEN
    RAISE EXCEPTION 'Invalid salary amounts';
  END IF;
  IF EXISTS (SELECT 1 FROM public.payroll_runs
              WHERE status = 'approved' AND pay_month >= date_trunc('month', p_effective_from)::date) THEN
    RAISE EXCEPTION 'Payroll from that month is already approved. Choose an effective date after the last approved payroll month.';
  END IF;

  SELECT * INTO v_cur FROM public.salary_structures WHERE employee_id = p_employee;
  v_has_cur := FOUND;

  -- Keep today's salary as the opening version the first time history is created.
  IF v_has_cur AND NOT EXISTS (SELECT 1 FROM public.salary_structure_versions WHERE employee_id = p_employee) THEN
    INSERT INTO public.salary_structure_versions(employee_id, effective_from, basic, hra, allowances, standard_deductions, note)
    VALUES (p_employee, date '2000-01-01', v_cur.basic, v_cur.hra, v_cur.allowances, v_cur.standard_deductions,
            'Opening salary before version history');
  END IF;

  -- Nothing to do when the values already apply on that date.
  SELECT * INTO v_app FROM public.salary_structure_versions
   WHERE employee_id = p_employee AND effective_from <= p_effective_from
   ORDER BY effective_from DESC LIMIT 1;
  v_has_app := FOUND;
  IF v_has_app THEN
    IF (v_app.basic, v_app.hra, v_app.allowances, v_app.standard_deductions)
       IS NOT DISTINCT FROM (p_basic, p_hra, p_allowances, p_deductions) THEN RETURN; END IF;
  ELSIF v_has_cur THEN
    IF (v_cur.basic, v_cur.hra, v_cur.allowances, v_cur.standard_deductions)
       IS NOT DISTINCT FROM (p_basic, p_hra, p_allowances, p_deductions) THEN RETURN; END IF;
  END IF;

  INSERT INTO public.salary_structure_versions(employee_id, effective_from, basic, hra, allowances, standard_deductions, note)
  VALUES (p_employee, p_effective_from, p_basic, p_hra, p_allowances, p_deductions, p_note)
  ON CONFLICT (employee_id, effective_from) DO UPDATE
    SET basic = excluded.basic, hra = excluded.hra, allowances = excluded.allowances,
        standard_deductions = excluded.standard_deductions, note = excluded.note,
        created_at = now(), created_by = auth.uid();

  -- Make sure a salary_structures row exists for the other settings screens.
  INSERT INTO public.salary_structures(employee_id, basic, hra, allowances, standard_deductions)
  VALUES (p_employee, p_basic, p_hra, p_allowances, p_deductions)
  ON CONFLICT (employee_id) DO NOTHING;

  PERFORM public.payroll_apply_due_salary_versions();
END $$;
REVOKE ALL ON FUNCTION public.payroll_schedule_salary_change(uuid,date,numeric,numeric,numeric,numeric,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.payroll_schedule_salary_change(uuid,date,numeric,numeric,numeric,numeric,text) TO authenticated;

-- Existing screens keep calling payroll_set_salary: it now records a version
-- effective from the first day of the current month (Indian date).
CREATE OR REPLACE FUNCTION public.payroll_set_salary(
  p_employee uuid, p_basic numeric, p_hra numeric, p_allowances numeric, p_deductions numeric
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT public.has_hr_role() THEN RAISE EXCEPTION 'HR access required'; END IF;
  PERFORM public.payroll_schedule_salary_change(
    p_employee,
    date_trunc('month', (now() AT TIME ZONE 'Asia/Kolkata'))::date,
    p_basic, p_hra, p_allowances, p_deductions, 'Salary updated');
END $$;

-- Patch the LIVE payroll_generate so each month uses the salary of that time.
DO $$
DECLARE
  v_def text;
  v_new text;
  v_before text;
  v_sv text := $sv$LEFT JOIN LATERAL (
    SELECT
      sum(t.basic * t.days)::numeric / nullif(sum(t.days), 0) AS basic,
      sum(t.hra * t.days)::numeric / nullif(sum(t.days), 0) AS hra,
      sum(t.allowances * t.days)::numeric / nullif(sum(t.days), 0) AS allowances,
      sum(t.standard_deductions * t.days)::numeric / nullif(sum(t.days), 0) AS standard_deductions
    FROM (
      SELECT v.basic, v.hra, v.allowances, v.standard_deductions,
        (least(coalesce(lead(v.effective_from) OVER (ORDER BY v.effective_from) - 1,
                        (p_month + interval '1 month - 1 day')::date),
               (p_month + interval '1 month - 1 day')::date)
         - greatest(v.effective_from, p_month) + 1) AS days
      FROM public.salary_structure_versions v
      WHERE v.employee_id = s.employee_id
    ) t
    WHERE t.days > 0
  ) sv ON true
  CROSS JOIN LATERAL (
    SELECT CASE$sv$;
BEGIN
  v_def := pg_get_functiondef('public.payroll_generate(date)'::regprocedure);
  IF position('sv.basic' IN v_def) > 0 THEN
    RAISE NOTICE 'payroll_generate already uses salary versions';
    RETURN;
  END IF;

  v_new := v_def;
  -- (a) salary amounts: version of the month, fallback to the current row
  v_before := v_new;
  v_new := regexp_replace(v_new, 'round\(s\.basic\s*\*\s*factor\.ratio,\s*2\)',
                          'round(coalesce(sv.basic, s.basic) * factor.ratio, 2)');
  IF v_new = v_before THEN RAISE EXCEPTION 'payroll_generate: basic expression not found. Send the definition before patching.'; END IF;
  v_before := v_new;
  v_new := regexp_replace(v_new, 'round\(s\.hra\s*\*\s*factor\.ratio,\s*2\)',
                          'round(coalesce(sv.hra, s.hra) * factor.ratio, 2)');
  IF v_new = v_before THEN RAISE EXCEPTION 'payroll_generate: HRA expression not found. Send the definition before patching.'; END IF;
  v_before := v_new;
  v_new := regexp_replace(v_new, 'round\(s\.allowances\s*\*\s*factor\.ratio,\s*2\)',
                          'round(coalesce(sv.allowances, s.allowances) * factor.ratio, 2)');
  IF v_new = v_before THEN RAISE EXCEPTION 'payroll_generate: allowances expression not found. Send the definition before patching.'; END IF;
  -- (b) standard deductions inside the deductions total
  v_before := v_new;
  v_new := regexp_replace(v_new, 's\.standard_deductions(\s*\+\s*coalesce\(adv\.amount,\s*0\))',
                          'coalesce(sv.standard_deductions, s.standard_deductions)\1');
  IF v_new = v_before THEN RAISE EXCEPTION 'payroll_generate: deductions total not found. Send the definition before patching.'; END IF;
  -- (c) standard deductions stored as other_deduction
  v_before := v_new;
  v_new := regexp_replace(v_new,
    'coalesce\(adv\.amount,\s*0\),(\s*)s\.standard_deductions,(\s*)coalesce\(loan\.total,\s*0\)',
    'coalesce(adv.amount, 0),\1coalesce(sv.standard_deductions, s.standard_deductions),\2coalesce(loan.total, 0)');
  IF v_new = v_before THEN RAISE EXCEPTION 'payroll_generate: other_deduction column not found. Send the definition before patching.'; END IF;
  -- (d) the salary-of-that-month join, placed before the proration factor join
  v_before := v_new;
  v_new := regexp_replace(v_new, 'CROSS JOIN LATERAL \(\s*SELECT CASE', v_sv);
  IF v_new = v_before THEN RAISE EXCEPTION 'payroll_generate: join position not found. Send the definition before patching.'; END IF;
  -- (e) bring salary_structures up to date before generating
  v_before := v_new;
  v_new := regexp_replace(v_new, 'INSERT INTO public\.payroll_runs\(pay_month,\s*created_by\)',
    E'PERFORM public.payroll_apply_due_salary_versions();\n  INSERT INTO public.payroll_runs(pay_month, created_by)');
  IF v_new = v_before THEN RAISE EXCEPTION 'payroll_generate: payroll_runs insert not found. Send the definition before patching.'; END IF;

  EXECUTE v_new;
  RAISE NOTICE 'payroll_generate now uses the salary applicable in each month';
END $$;

COMMIT;
