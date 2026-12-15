-- SmartHr v0.4 Phase 108: employee-wise fixed/percentage TDS settings.
-- Percentage base is gross earnings at payroll item creation. HR must configure
-- the approved rate; this migration does not infer or prescribe tax law/rates.
BEGIN;
ALTER TABLE public.salary_structures
  ADD COLUMN IF NOT EXISTS tds_mode text NOT NULL DEFAULT 'none',
  ADD COLUMN IF NOT EXISTS tds_value numeric(12,2) NOT NULL DEFAULT 0;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname='salary_structures_tds_mode_check') THEN
    ALTER TABLE public.salary_structures ADD CONSTRAINT salary_structures_tds_mode_check CHECK (tds_mode IN ('none','amount','percentage'));
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname='salary_structures_tds_value_check') THEN
    ALTER TABLE public.salary_structures ADD CONSTRAINT salary_structures_tds_value_check CHECK (tds_value >= 0 AND (tds_mode <> 'percentage' OR tds_value <= 100));
  END IF;
END $$;
CREATE OR REPLACE FUNCTION public.payroll_set_tax_settings(p_employee uuid,p_tds_mode text,p_tds_value numeric)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT public.has_hr_role() THEN RAISE EXCEPTION 'HR access required'; END IF;
  IF p_employee IS NULL OR p_tds_mode NOT IN ('none','amount','percentage') OR p_tds_value IS NULL OR p_tds_value < 0 OR p_tds_value > 100000000 OR (p_tds_mode='percentage' AND p_tds_value>100) THEN
    RAISE EXCEPTION 'Invalid tax settings';
  END IF;
  UPDATE public.salary_structures SET tds_mode=p_tds_mode,tds_value=p_tds_value,updated_at=now() WHERE employee_id=p_employee;
  IF NOT FOUND THEN RAISE EXCEPTION 'Salary structure not found'; END IF;
END; $$;
CREATE OR REPLACE FUNCTION public.payroll_apply_tds_on_insert()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_mode text; v_value numeric(12,2); v_tds numeric(12,2):=0; v_base numeric(14,2):=0;
BEGIN
  SELECT tds_mode,tds_value INTO v_mode,v_value FROM public.salary_structures WHERE employee_id=NEW.employee_id;
  v_base:=greatest(0,coalesce(NEW.basic,0)+coalesce(NEW.hra,0)+coalesce(NEW.allowances,0)+coalesce(NEW.overtime_pay,0)+coalesce(NEW.bonus,0)+coalesce(NEW.incentive,0)+coalesce(NEW.arrears,0));
  IF v_mode='amount' THEN v_tds:=coalesce(v_value,0);
  ELSIF v_mode='percentage' THEN v_tds:=round(v_base*coalesce(v_value,0)/100,2); END IF;
  NEW.tds_deduction:=v_tds;
  NEW.deductions:=coalesce(NEW.deductions,0)+v_tds;
  RETURN NEW;
END; $$;
DROP TRIGGER IF EXISTS trg_payroll_apply_tds_on_insert ON public.payroll_items;
CREATE TRIGGER trg_payroll_apply_tds_on_insert BEFORE INSERT ON public.payroll_items FOR EACH ROW EXECUTE FUNCTION public.payroll_apply_tds_on_insert();
REVOKE ALL ON FUNCTION public.payroll_set_tax_settings(uuid,text,numeric) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.payroll_set_tax_settings(uuid,text,numeric) TO authenticated;
COMMIT;
