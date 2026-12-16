-- Phase 120: Additive security hardening (idempotent).
-- Safe to run multiple times; checks object existence before altering grants or policies.

DO $$
BEGIN
  IF to_regprocedure('public.payroll_month_unlock_status(date)') IS NOT NULL THEN
    EXECUTE 'REVOKE ALL ON FUNCTION public.payroll_month_unlock_status(date) FROM PUBLIC, anon';
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.payroll_month_unlock_status(date) TO authenticated';
  END IF;

  IF to_regprocedure('public.payroll_set_salary(uuid, numeric, numeric, numeric, numeric)') IS NOT NULL THEN
    EXECUTE 'REVOKE ALL ON FUNCTION public.payroll_set_salary(uuid, numeric, numeric, numeric, numeric) FROM PUBLIC, anon';
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.payroll_set_salary(uuid, numeric, numeric, numeric, numeric) TO authenticated';
  END IF;
END $$;

DO $$
BEGIN
  IF to_regclass('public.push_tokens') IS NOT NULL
     AND to_regclass('public.profiles') IS NOT NULL THEN
    EXECUTE $fn$
      CREATE OR REPLACE FUNCTION public.register_push_token(p_token text, p_platform text DEFAULT 'web')
      RETURNS void
      LANGUAGE plpgsql
      SECURITY DEFINER
      SET search_path TO ''
      AS $body$
      BEGIN
        IF auth.uid() IS NULL THEN
          RAISE EXCEPTION 'Login required';
        END IF;
        IF NOT EXISTS (
          SELECT 1
          FROM public.profiles p
          WHERE p.id = auth.uid() AND p.status = 'active'
        ) THEN
          RAISE EXCEPTION 'Active profile required';
        END IF;
        IF p_token IS NULL OR length(p_token) < 20 OR length(p_token) > 4096 THEN
          RAISE EXCEPTION 'Invalid token';
        END IF;
        INSERT INTO public.push_tokens(user_id, token, platform)
        VALUES (auth.uid(), p_token, left(coalesce(p_platform, 'web'), 20))
        ON CONFLICT (token) DO UPDATE
          SET user_id = auth.uid(),
              platform = excluded.platform,
              updated_at = now();
      END $body$;
    $fn$;
    EXECUTE 'REVOKE ALL ON FUNCTION public.register_push_token(text, text) FROM PUBLIC, anon';
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.register_push_token(text, text) TO authenticated';
  END IF;
END $$;

DO $$
BEGIN
  IF to_regclass('public.employee_self_service_details') IS NOT NULL
     AND to_regclass('public.profiles') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS employee_self_details_read_self ON public.employee_self_service_details';
    EXECUTE $pol$
      CREATE POLICY employee_self_details_read_self
      ON public.employee_self_service_details
      FOR SELECT
      TO authenticated
      USING (
        user_id = auth.uid()
        AND EXISTS (
          SELECT 1
          FROM public.profiles p
          WHERE p.id = auth.uid() AND p.status = 'active'
        )
      )
    $pol$;
  END IF;
END $$;
