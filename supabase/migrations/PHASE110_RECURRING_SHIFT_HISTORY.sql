-- SmartHr v0.6 - Phase 110: recurring shift history.
-- NOT EXECUTED by the author (no database was available). Apply on a backed-up
-- staging Supabase project first, then production.
--
-- Why: employee_default_shifts keeps ONE current row per employee, so replacing
-- a recurring shift lost the previous shift. Reports for earlier dates then
-- showed "Unassigned". This migration is additive: it keeps every replaced or
-- deleted recurring assignment in employee_default_shift_history. The Flutter
-- shift resolver (smarthr_shift_resolver.dart) reads current + history rows and
-- picks the latest effective_from on or before each date. If this migration is
-- not applied the app still works, using only the current recurring shift.
--
-- Requires: public.employee_default_shifts(employee_id, shift_id, effective_from)
-- and public.has_hr_role() (both already used by earlier migrations / the app).

BEGIN;

DO $$
BEGIN
  IF to_regclass('public.employee_default_shifts') IS NULL THEN
    RAISE EXCEPTION 'public.employee_default_shifts was not found. Apply the base schema first.';
  END IF;

  IF to_regclass('public.employee_default_shift_history') IS NULL THEN
    -- Column types are cloned from the live table so no type is assumed here.
    CREATE TABLE public.employee_default_shift_history AS
      SELECT employee_id, shift_id, effective_from
      FROM public.employee_default_shifts
      WHERE false;
    ALTER TABLE public.employee_default_shift_history
      ADD COLUMN id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
      ADD COLUMN replaced_at timestamptz NOT NULL DEFAULT now(),
      ADD COLUMN replaced_by uuid DEFAULT auth.uid();
    CREATE INDEX employee_default_shift_history_employee_idx
      ON public.employee_default_shift_history (employee_id, effective_from);
  END IF;
END $$;

ALTER TABLE public.employee_default_shift_history ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS employee_default_shift_history_read ON public.employee_default_shift_history;
CREATE POLICY employee_default_shift_history_read
  ON public.employee_default_shift_history FOR SELECT TO authenticated
  USING (public.has_hr_role() OR employee_id = (SELECT auth.uid()));
-- No INSERT/UPDATE/DELETE policy: rows are written only by the trigger below.

CREATE OR REPLACE FUNCTION public.smarthr_log_default_shift_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF TG_OP = 'DELETE'
     OR (TG_OP = 'UPDATE' AND (OLD.shift_id IS DISTINCT FROM NEW.shift_id
                               OR OLD.effective_from IS DISTINCT FROM NEW.effective_from)) THEN
    INSERT INTO public.employee_default_shift_history (employee_id, shift_id, effective_from)
    VALUES (OLD.employee_id, OLD.shift_id, OLD.effective_from);
  END IF;
  RETURN COALESCE(NEW, OLD);
END;
$function$;

DROP TRIGGER IF EXISTS trg_smarthr_default_shift_history ON public.employee_default_shifts;
CREATE TRIGGER trg_smarthr_default_shift_history
AFTER UPDATE OR DELETE ON public.employee_default_shifts
FOR EACH ROW EXECUTE FUNCTION public.smarthr_log_default_shift_change();

COMMIT;
