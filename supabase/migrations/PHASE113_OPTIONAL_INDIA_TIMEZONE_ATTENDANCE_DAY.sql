-- SmartHr v0.6.2 - Phase 113 (OPTIONAL): count attendance days in Indian time.
-- NOT EXECUTED by the author. Apply only if all your employees work in India (IST),
-- and only AFTER Phase 112.
--
-- Problem: payroll_paid_day_preview and payroll_generate decide "which day is this
-- punch" using UTC. A punch before 05:30 IST (e.g. a 04:00 shift start or a night
-- shift) falls on the PREVIOUS UTC date, so one day can be counted absent and the
-- next present. This patches both live functions to use 'Asia/Kolkata'.
-- Matching is case-insensitive. Stops with an error (no change) if a function has
-- neither UTC nor Asia/Kolkata date logic.

BEGIN;

DO $$
DECLARE
  v_def text;
BEGIN
  v_def := pg_get_functiondef('public.payroll_paid_day_preview(date)'::regprocedure);
  IF v_def ~* 'at time zone ''UTC''' THEN
    EXECUTE regexp_replace(v_def, 'at time zone ''UTC''', 'AT TIME ZONE ''Asia/Kolkata''', 'gi');
    RAISE NOTICE 'payroll_paid_day_preview now uses Asia/Kolkata';
  ELSIF position('Asia/Kolkata' IN v_def) = 0 THEN
    RAISE EXCEPTION 'payroll_paid_day_preview has no UTC date logic to patch. Send its definition.';
  END IF;

  v_def := pg_get_functiondef('public.payroll_generate(date)'::regprocedure);
  IF v_def ~* 'at time zone ''UTC''' THEN
    EXECUTE regexp_replace(v_def, 'at time zone ''UTC''', 'AT TIME ZONE ''Asia/Kolkata''', 'gi');
    RAISE NOTICE 'payroll_generate now uses Asia/Kolkata';
  ELSIF position('Asia/Kolkata' IN v_def) = 0 THEN
    RAISE EXCEPTION 'payroll_generate has no UTC date logic to patch. Send its definition.';
  END IF;
END $$;

COMMIT;
