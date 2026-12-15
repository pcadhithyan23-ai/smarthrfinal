-- SmartHr v0.7.5 - Phase 115: a new recurring shift replaces the old dated assignments
-- from its effective date onward. NOT EXECUTED by the author; staging first.
--
-- Problem: date-specific rows in shift_assignments win over the recurring shift, so
-- an old (e.g. night shift) dated assignment for today/future dates kept overriding
-- a newly assigned day shift. This trigger removes such rows for that employee from
-- max(effective_from, today in India) onward. Past dates are NOT touched, so shift
-- history used by earlier attendance reports and payroll is preserved.
-- Requires: public.employee_default_shifts(employee_id, effective_from),
--           public.shift_assignments(employee_id, work_date).

BEGIN;

CREATE OR REPLACE FUNCTION public.smarthr_default_shift_replaces_dated()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  DELETE FROM public.shift_assignments
   WHERE employee_id = NEW.employee_id
     AND work_date >= greatest(NEW.effective_from, (now() AT TIME ZONE 'Asia/Kolkata')::date);
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS trg_smarthr_default_shift_replaces_dated ON public.employee_default_shifts;
CREATE TRIGGER trg_smarthr_default_shift_replaces_dated
AFTER INSERT OR UPDATE OF shift_id, effective_from ON public.employee_default_shifts
FOR EACH ROW EXECUTE FUNCTION public.smarthr_default_shift_replaces_dated();

COMMIT;
