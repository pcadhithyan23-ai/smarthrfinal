-- SmartHr v0.6 - Phase 111: employer ESI contribution, stored separately from the
-- employee ESI deduction.
-- NOT EXECUTED by the author (no database was available). Apply on a backed-up
-- staging Supabase project first. UI for these fields is NOT wired in v0.6.
--
-- Employee ESI keeps working exactly as in Phase 104 (deducted from net pay).
-- Employer ESI is calculated on the same wage base but is NEVER deducted from
-- the employee's net salary; it is only stored on the payroll item.
-- No statutory rate or wage ceiling is applied here: HR configures an amount or
-- percentage per employee, as for PF/ESI in Phase 104. Not a compliance approval.

BEGIN;

ALTER TABLE public.salary_structures
  ADD COLUMN IF NOT EXISTS employer_esi_mode text NOT NULL DEFAULT 'none',
  ADD COLUMN IF NOT EXISTS employer_esi_value numeric(12,2) NOT NULL DEFAULT 0;

ALTER TABLE public.payroll_items
  ADD COLUMN IF NOT EXISTS employer_esi_contribution numeric(12,2) NOT NULL DEFAULT 0;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname='salary_structures_employer_esi_mode_check') THEN
    ALTER TABLE public.salary_structures ADD CONSTRAINT salary_structures_employer_esi_mode_check
      CHECK (employer_esi_mode IN ('none','amount','percentage'));
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname='salary_structures_employer_esi_value_check') THEN
    ALTER TABLE public.salary_structures ADD CONSTRAINT salary_structures_employer_esi_value_check
      CHECK (employer_esi_value >= 0 AND (employer_esi_mode <> 'percentage' OR employer_esi_value <= 100));
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.payroll_set_employer_esi_settings(
  p_employee uuid, p_mode text, p_value numeric
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT public.has_hr_role() THEN RAISE EXCEPTION 'HR access required'; END IF;
  IF p_employee IS NULL OR p_mode NOT IN ('none','amount','percentage')
     OR p_value IS NULL OR p_value < 0 OR p_value > 100000000
     OR (p_mode='percentage' AND p_value>100) THEN
    RAISE EXCEPTION 'Invalid employer ESI settings';
  END IF;
  UPDATE public.salary_structures
     SET employer_esi_mode=p_mode, employer_esi_value=p_value, updated_at=now()
   WHERE employee_id=p_employee;
  IF NOT FOUND THEN RAISE EXCEPTION 'Salary structure not found'; END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.payroll_set_employer_esi_settings(uuid,text,numeric) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.payroll_set_employer_esi_settings(uuid,text,numeric) TO authenticated;

-- Phase 104 trigger function, extended. PF and employee ESI logic is unchanged.
CREATE OR REPLACE FUNCTION public.payroll_apply_pf_esi_on_insert()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_pf numeric(12,2) := 0;
  v_esi numeric(12,2) := 0;
  v_er_esi numeric(12,2) := 0;
  v_pf_mode text;
  v_pf_value numeric(12,2);
  v_esi_mode text;
  v_esi_value numeric(12,2);
  v_er_mode text;
  v_er_value numeric(12,2);
  v_esi_base numeric(12,2);
BEGIN
  SELECT pf_mode,pf_value,esi_mode,esi_value,employer_esi_mode,employer_esi_value
    INTO v_pf_mode,v_pf_value,v_esi_mode,v_esi_value,v_er_mode,v_er_value
  FROM public.salary_structures WHERE employee_id=NEW.employee_id;

  v_esi_base := NEW.basic + NEW.hra + NEW.allowances + NEW.overtime_pay;

  IF v_pf_mode='amount' THEN v_pf := v_pf_value;
  ELSIF v_pf_mode='percentage' THEN v_pf := round(NEW.basic * v_pf_value / 100, 2);
  END IF;

  IF v_esi_mode='amount' THEN v_esi := v_esi_value;
  ELSIF v_esi_mode='percentage' THEN v_esi := round(v_esi_base * v_esi_value / 100, 2);
  END IF;

  IF v_er_mode='amount' THEN v_er_esi := v_er_value;
  ELSIF v_er_mode='percentage' THEN v_er_esi := round(v_esi_base * v_er_value / 100, 2);
  END IF;

  NEW.pf_deduction := v_pf;
  NEW.esi_deduction := v_esi;
  NEW.employer_esi_contribution := v_er_esi;   -- employer cost only; not part of deductions
  NEW.deductions := coalesce(NEW.deductions,0) + v_pf + v_esi;
  RETURN NEW;
END;
$$;

COMMIT;
