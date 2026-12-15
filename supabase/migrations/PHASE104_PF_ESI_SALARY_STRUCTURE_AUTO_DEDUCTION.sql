-- SmartHr Version 0.2 - Phase 104: configurable PF / ESI salary deductions
-- PF percentage base: monthly basic salary. ESI percentage base: gross at payroll generation.
-- This migration does not apply statutory rates; HR configures amount or percentage per employee.

ALTER TABLE public.salary_structures
  ADD COLUMN IF NOT EXISTS pf_mode text NOT NULL DEFAULT 'none',
  ADD COLUMN IF NOT EXISTS pf_value numeric(12,2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS esi_mode text NOT NULL DEFAULT 'none',
  ADD COLUMN IF NOT EXISTS esi_value numeric(12,2) NOT NULL DEFAULT 0;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname='salary_structures_pf_mode_check') THEN
    ALTER TABLE public.salary_structures ADD CONSTRAINT salary_structures_pf_mode_check CHECK (pf_mode IN ('none','amount','percentage'));
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname='salary_structures_esi_mode_check') THEN
    ALTER TABLE public.salary_structures ADD CONSTRAINT salary_structures_esi_mode_check CHECK (esi_mode IN ('none','amount','percentage'));
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname='salary_structures_pf_value_check') THEN
    ALTER TABLE public.salary_structures ADD CONSTRAINT salary_structures_pf_value_check CHECK (pf_value >= 0 AND (pf_mode <> 'percentage' OR pf_value <= 100));
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname='salary_structures_esi_value_check') THEN
    ALTER TABLE public.salary_structures ADD CONSTRAINT salary_structures_esi_value_check CHECK (esi_value >= 0 AND (esi_mode <> 'percentage' OR esi_value <= 100));
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.payroll_set_pf_esi_settings(
  p_employee uuid,
  p_pf_mode text,
  p_pf_value numeric,
  p_esi_mode text,
  p_esi_value numeric
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT public.has_hr_role() THEN RAISE EXCEPTION 'HR access required'; END IF;
  IF p_employee IS NULL OR p_pf_mode NOT IN ('none','amount','percentage')
     OR p_esi_mode NOT IN ('none','amount','percentage')
     OR p_pf_value IS NULL OR p_esi_value IS NULL
     OR p_pf_value < 0 OR p_esi_value < 0
     OR p_pf_value > 100000000 OR p_esi_value > 100000000
     OR (p_pf_mode='percentage' AND p_pf_value>100)
     OR (p_esi_mode='percentage' AND p_esi_value>100) THEN
    RAISE EXCEPTION 'Invalid PF / ESI settings';
  END IF;
  UPDATE public.salary_structures
  SET pf_mode=p_pf_mode, pf_value=p_pf_value,
      esi_mode=p_esi_mode, esi_value=p_esi_value, updated_at=now()
  WHERE employee_id=p_employee;
  IF NOT FOUND THEN RAISE EXCEPTION 'Salary structure not found'; END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.payroll_apply_pf_esi_on_insert()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_pf numeric(12,2) := 0;
  v_esi numeric(12,2) := 0;
  v_pf_mode text;
  v_pf_value numeric(12,2);
  v_esi_mode text;
  v_esi_value numeric(12,2);
BEGIN
  SELECT pf_mode,pf_value,esi_mode,esi_value
    INTO v_pf_mode,v_pf_value,v_esi_mode,v_esi_value
  FROM public.salary_structures WHERE employee_id=NEW.employee_id;

  IF v_pf_mode='amount' THEN v_pf := v_pf_value;
  ELSIF v_pf_mode='percentage' THEN v_pf := round(NEW.basic * v_pf_value / 100, 2);
  END IF;

  IF v_esi_mode='amount' THEN v_esi := v_esi_value;
  ELSIF v_esi_mode='percentage' THEN
    v_esi := round((NEW.basic + NEW.hra + NEW.allowances + NEW.overtime_pay) * v_esi_value / 100, 2);
  END IF;

  NEW.pf_deduction := v_pf;
  NEW.esi_deduction := v_esi;
  NEW.deductions := coalesce(NEW.deductions,0) + v_pf + v_esi;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_payroll_apply_pf_esi_on_insert ON public.payroll_items;
CREATE TRIGGER trg_payroll_apply_pf_esi_on_insert
BEFORE INSERT ON public.payroll_items
FOR EACH ROW EXECUTE FUNCTION public.payroll_apply_pf_esi_on_insert();

REVOKE ALL ON FUNCTION public.payroll_set_pf_esi_settings(uuid,text,numeric,text,numeric) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.payroll_set_pf_esi_settings(uuid,text,numeric,text,numeric) TO authenticated;
