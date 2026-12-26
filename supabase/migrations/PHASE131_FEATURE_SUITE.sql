-- SmartHr Phase 131: Comprehensive Feature Suite
-- Covers:
--   1. Draft Payroll Item Full Edit RPC (`payroll_edit_draft_item`)
--   2. HR Directory Email Lookup RPC (`hr_list_employee_emails`) & HR private details read alignment
--   3. Leave Type Annual Quotas (`leave_type_policy.annual_quota`, `my_leave_balance_summary`, `hr_set_leave_quota`)
--   4. Company Policies & Onboarding (`company_policies`, `company_policy_acknowledgements`, Storage bucket, RPCs)
--   5. Shift Swap Workflow (`shift_swap_requests`, `request_shift_swap`, `review_shift_swap`)
--   6. Dynamic Server-Controlled Feature Tags (`app_feature_tags`, `admin_set_feature_tag`)
--   7. Scheduled Auto-Reports & Alert Digests (`hr_auto_report_settings`, `hr_save_auto_report_settings`, `hr_daily_digest_summary`)
--
-- Idempotent and safe to run repeatedly in Supabase SQL Editor.

BEGIN;

-- =====================================================================
-- 1. Draft Payroll Full Item Editor RPC
-- =====================================================================

CREATE OR REPLACE FUNCTION public.payroll_edit_draft_item(
  p_item uuid,
  p_basic numeric,
  p_hra numeric,
  p_allowances numeric,
  p_bonus numeric,
  p_incentive numeric,
  p_arrears numeric,
  p_overtime numeric,
  p_pf numeric,
  p_esi numeric,
  p_pt numeric,
  p_tds numeric,
  p_other numeric,
  p_reason text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_item public.payroll_items%ROWTYPE;
  v_run_status text;
  v_pay_month date;
  v_total_ded numeric(14,2);
  v_clean_reason text := nullif(btrim(coalesce(p_reason, '')), '');
BEGIN
  IF NOT public.has_hr_role() THEN
    RAISE EXCEPTION 'HR access required';
  END IF;

  IF p_item IS NULL
     OR p_basic IS NULL OR p_hra IS NULL OR p_allowances IS NULL
     OR p_bonus IS NULL OR p_incentive IS NULL OR p_arrears IS NULL OR p_overtime IS NULL
     OR p_pf IS NULL OR p_esi IS NULL OR p_pt IS NULL OR p_tds IS NULL OR p_other IS NULL
     OR least(p_basic, p_hra, p_allowances, p_bonus, p_incentive, p_arrears, p_overtime,
              p_pf, p_esi, p_pt, p_tds, p_other) < 0
     OR greatest(p_basic, p_hra, p_allowances, p_bonus, p_incentive, p_arrears, p_overtime,
                 p_pf, p_esi, p_pt, p_tds, p_other) > 100000000 THEN
    RAISE EXCEPTION 'Enter valid non-negative salary component amounts';
  END IF;

  SELECT i.*
    INTO v_item
    FROM public.payroll_items i
   WHERE i.id = p_item
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Payroll item not found';
  END IF;

  SELECT r.status, r.pay_month
    INTO v_run_status, v_pay_month
    FROM public.payroll_runs r
   WHERE r.id = v_item.run_id
   FOR UPDATE;

  IF v_run_status <> 'draft' THEN
    RAISE EXCEPTION 'Only draft payroll items can be edited';
  END IF;

  v_total_ded := round(
    p_pf + p_esi + p_pt + p_tds + p_other
    + coalesce(v_item.advance_deduction, 0)
    + coalesce(v_item.loan_deduction, 0),
    2
  );

  UPDATE public.payroll_items
     SET basic = round(p_basic, 2),
         hra = round(p_hra, 2),
         allowances = round(p_allowances, 2),
         bonus = round(p_bonus, 2),
         incentive = round(p_incentive, 2),
         arrears = round(p_arrears, 2),
         overtime_pay = round(p_overtime, 2),
         pf_deduction = round(p_pf, 2),
         esi_deduction = round(p_esi, 2),
         pt_deduction = round(p_pt, 2),
         tds_deduction = round(p_tds, 2),
         other_deduction = round(p_other, 2),
         deductions = v_total_ded
   WHERE id = p_item;

  UPDATE public.payroll_runs
     SET reviewed_at = NULL,
         reviewed_by = NULL
   WHERE id = v_item.run_id
     AND status = 'draft';

  INSERT INTO public.audit_events (actor_id, action, target_user_id, details)
  VALUES (
    auth.uid(),
    'payroll_draft_item_edited',
    v_item.employee_id,
    pg_catalog.jsonb_build_object(
      'item_id', p_item,
      'run_id', v_item.run_id,
      'pay_month', v_pay_month,
      'old_net', v_item.net,
      'basic', round(p_basic, 2),
      'hra', round(p_hra, 2),
      'allowances', round(p_allowances, 2),
      'bonus', round(p_bonus, 2),
      'incentive', round(p_incentive, 2),
      'arrears', round(p_arrears, 2),
      'overtime_pay', round(p_overtime, 2),
      'total_deductions', v_total_ded,
      'reason', v_clean_reason,
      'status', 'success'
    )
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.payroll_edit_draft_item(uuid,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.payroll_edit_draft_item(uuid,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,text) TO authenticated;

-- =====================================================================
-- 2. HR Directory Emails & Private Details RLS Alignment
-- =====================================================================

CREATE OR REPLACE FUNCTION public.hr_list_employee_emails()
RETURNS TABLE (
  user_id uuid,
  email text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF auth.uid() IS NULL OR NOT public.has_any_module_access(ARRAY['Employees', 'HR Letters', 'Payroll', 'Announcements & Events', 'Reports']) THEN
    RAISE EXCEPTION 'HR or Admin access required';
  END IF;

  RETURN QUERY
  SELECT u.id AS user_id, u.email::text AS email
  FROM auth.users u
  JOIN public.profiles p ON p.id = u.id
  WHERE u.email IS NOT NULL;
END;
$function$;

REVOKE ALL ON FUNCTION public.hr_list_employee_emails() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.hr_list_employee_emails() TO authenticated;

DO $$
BEGIN
  IF to_regclass('public.employee_self_service_details') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS employee_self_details_read_hr ON public.employee_self_service_details';
    EXECUTE $pol$
      CREATE POLICY employee_self_details_read_hr
      ON public.employee_self_service_details
      FOR SELECT
      TO authenticated
      USING (
        public.has_any_module_access(ARRAY['Employees', 'Payroll', 'HR Letters', 'Reports'])
      )
    $pol$;
  END IF;
END $$;

-- =====================================================================
-- 3. Leave Quotas & Balance Summary
-- =====================================================================

DO $$
BEGIN
  IF to_regclass('public.leave_type_policy') IS NOT NULL THEN
    ALTER TABLE public.leave_type_policy
      ADD COLUMN IF NOT EXISTS annual_quota numeric(5,1) NOT NULL DEFAULT 12.0;

    UPDATE public.leave_type_policy
       SET annual_quota = CASE leave_type
         WHEN 'casual' THEN 12.0
         WHEN 'sick' THEN 12.0
         WHEN 'earned' THEN 15.0
         WHEN 'unpaid' THEN 0.0
         ELSE annual_quota
       END
     WHERE annual_quota = 12.0 AND leave_type IN ('earned', 'unpaid');
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.hr_set_leave_quota(
  p_leave_type text,
  p_annual_quota numeric
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF NOT public.has_module_access('Leave') THEN
    RAISE EXCEPTION 'Leave module permission required';
  END IF;
  IF p_leave_type NOT IN ('casual', 'sick', 'earned', 'unpaid') THEN
    RAISE EXCEPTION 'Invalid leave type';
  END IF;
  IF p_annual_quota IS NULL OR p_annual_quota < 0 OR p_annual_quota > 365 THEN
    RAISE EXCEPTION 'Annual quota must be between 0 and 365 days';
  END IF;

  INSERT INTO public.leave_type_policy (leave_type, is_paid, annual_quota)
  VALUES (p_leave_type, p_leave_type <> 'unpaid', round(p_annual_quota, 1))
  ON CONFLICT (leave_type) DO UPDATE
    SET annual_quota = round(p_annual_quota, 1);

  INSERT INTO public.audit_events (actor_id, action, details)
  VALUES (
    auth.uid(),
    'leave_quota_updated',
    pg_catalog.jsonb_build_object(
      'leave_type', p_leave_type,
      'annual_quota', round(p_annual_quota, 1),
      'status', 'success'
    )
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.my_leave_balance_summary(
  p_year integer DEFAULT NULL
)
RETURNS TABLE (
  leave_type text,
  is_paid boolean,
  annual_quota numeric,
  used_days numeric,
  pending_days numeric,
  remaining_days numeric
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_yr integer := coalesce(p_year, extract(year FROM (now() AT TIME ZONE 'Asia/Kolkata'))::integer);
  v_year_start date := make_date(v_yr, 1, 1);
  v_year_end date := make_date(v_yr, 12, 31);
BEGIN
  IF v_uid IS NULL OR NOT public.is_active_member() THEN
    RAISE EXCEPTION 'Active member required';
  END IF;

  RETURN QUERY
  WITH base_types AS (
    SELECT t.leave_type,
           coalesce(p.is_paid, t.default_paid) AS is_paid,
           coalesce(p.annual_quota, t.default_quota) AS quota
    FROM (
      VALUES
        ('casual'::text, true, 12.0::numeric),
        ('sick'::text, true, 12.0::numeric),
        ('earned'::text, true, 15.0::numeric),
        ('unpaid'::text, false, 0.0::numeric)
    ) AS t(leave_type, default_paid, default_quota)
    LEFT JOIN public.leave_type_policy p ON p.leave_type = t.leave_type
  ),
  agg AS (
    SELECT l.leave_type,
           coalesce(sum(
             CASE WHEN l.status = 'approved' THEN
               CASE WHEN coalesce(l.day_fraction, 1.00) = 0.50 THEN 0.50::numeric
                    ELSE (least(l.end_date, v_year_end) - greatest(l.start_date, v_year_start) + 1)::numeric
               END
             ELSE 0::numeric END
           ), 0::numeric) AS used_days,
           coalesce(sum(
             CASE WHEN l.status = 'pending' THEN
               CASE WHEN coalesce(l.day_fraction, 1.00) = 0.50 THEN 0.50::numeric
                    ELSE (least(l.end_date, v_year_end) - greatest(l.start_date, v_year_start) + 1)::numeric
               END
             ELSE 0::numeric END
           ), 0::numeric) AS pending_days
      FROM public.leave_requests l
     WHERE l.employee_id = v_uid
       AND l.status IN ('approved', 'pending')
       AND l.start_date <= v_year_end
       AND l.end_date >= v_year_start
     GROUP BY l.leave_type
  )
  SELECT b.leave_type,
         b.is_paid,
         b.quota AS annual_quota,
         coalesce(a.used_days, 0::numeric) AS used_days,
         coalesce(a.pending_days, 0::numeric) AS pending_days,
         CASE WHEN b.quota > 0
              THEN greatest(0::numeric, b.quota - coalesce(a.used_days, 0::numeric))
              ELSE 0::numeric
         END AS remaining_days
  FROM base_types b
  LEFT JOIN agg a ON a.leave_type = b.leave_type
  ORDER BY CASE b.leave_type
    WHEN 'casual' THEN 1
    WHEN 'sick' THEN 2
    WHEN 'earned' THEN 3
    ELSE 4
  END;
END;
$function$;

REVOKE ALL ON FUNCTION public.hr_set_leave_quota(text, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.hr_set_leave_quota(text, numeric) TO authenticated;
REVOKE ALL ON FUNCTION public.my_leave_balance_summary(integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_leave_balance_summary(integer) TO authenticated;

-- =====================================================================
-- 4. Company Policies & Acknowledgements + Storage Bucket
-- =====================================================================

CREATE TABLE IF NOT EXISTS public.company_policies (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title text NOT NULL,
  category text NOT NULL DEFAULT 'General',
  summary text NOT NULL DEFAULT '',
  content_body text NOT NULL DEFAULT '',
  storage_path text,
  file_name text,
  is_mandatory boolean NOT NULL DEFAULT true,
  is_published boolean NOT NULL DEFAULT true,
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.company_policy_acknowledgements (
  policy_id uuid NOT NULL REFERENCES public.company_policies(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  acknowledged_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (policy_id, user_id)
);

ALTER TABLE public.company_policies ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.company_policy_acknowledgements ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.company_policies FROM anon, authenticated;
GRANT SELECT ON public.company_policies TO authenticated;
REVOKE ALL ON public.company_policy_acknowledgements FROM anon, authenticated;
GRANT SELECT ON public.company_policy_acknowledgements TO authenticated;

DROP POLICY IF EXISTS company_policies_read ON public.company_policies;
CREATE POLICY company_policies_read
ON public.company_policies
FOR SELECT
TO authenticated
USING (
  (is_published = true AND public.is_active_member())
  OR public.has_any_module_access(ARRAY['Employees', 'Announcements & Events'])
);

DROP POLICY IF EXISTS policy_ack_read ON public.company_policy_acknowledgements;
CREATE POLICY policy_ack_read
ON public.company_policy_acknowledgements
FOR SELECT
TO authenticated
USING (
  user_id = (SELECT auth.uid())
  OR public.has_any_module_access(ARRAY['Employees', 'Announcements & Events', 'Reports'])
);

DO $$
BEGIN
  INSERT INTO storage.buckets (id, name, public)
  VALUES ('company-policies', 'company-policies', false)
  ON CONFLICT (id) DO NOTHING;
EXCEPTION WHEN OTHERS THEN
  NULL;
END $$;

DO $$
BEGIN
  DROP POLICY IF EXISTS company_policies_storage_read ON storage.objects;
  CREATE POLICY company_policies_storage_read
  ON storage.objects
  FOR SELECT
  TO authenticated
  USING (bucket_id = 'company-policies' AND public.is_active_member());

  DROP POLICY IF EXISTS company_policies_storage_write ON storage.objects;
  CREATE POLICY company_policies_storage_write
  ON storage.objects
  FOR INSERT
  TO authenticated
  WITH CHECK (
    bucket_id = 'company-policies'
    AND public.has_any_module_access(ARRAY['Employees', 'Announcements & Events'])
  );

  DROP POLICY IF EXISTS company_policies_storage_delete ON storage.objects;
  CREATE POLICY company_policies_storage_delete
  ON storage.objects
  FOR DELETE
  TO authenticated
  USING (
    bucket_id = 'company-policies'
    AND public.has_any_module_access(ARRAY['Employees', 'Announcements & Events'])
  );
EXCEPTION WHEN OTHERS THEN
  NULL;
END $$;

CREATE OR REPLACE FUNCTION public.hr_upsert_company_policy(
  p_id uuid,
  p_title text,
  p_category text,
  p_summary text,
  p_content_body text,
  p_storage_path text DEFAULT NULL,
  p_file_name text DEFAULT NULL,
  p_is_mandatory boolean DEFAULT true,
  p_is_published boolean DEFAULT true
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_id uuid;
  v_title text := btrim(coalesce(p_title, ''));
BEGIN
  IF NOT public.has_any_module_access(ARRAY['Employees', 'Announcements & Events']) THEN
    RAISE EXCEPTION 'HR or Admin permission required';
  END IF;
  IF length(v_title) < 2 OR length(v_title) > 150 THEN
    RAISE EXCEPTION 'Policy title must be 2 to 150 characters';
  END IF;

  IF p_id IS NULL THEN
    INSERT INTO public.company_policies (
      title, category, summary, content_body, storage_path, file_name,
      is_mandatory, is_published, created_by, updated_at
    )
    VALUES (
      v_title,
      coalesce(nullif(btrim(p_category), ''), 'General'),
      btrim(coalesce(p_summary, '')),
      btrim(coalesce(p_content_body, '')),
      nullif(btrim(coalesce(p_storage_path, '')), ''),
      nullif(btrim(coalesce(p_file_name, '')), ''),
      coalesce(p_is_mandatory, true),
      coalesce(p_is_published, true),
      auth.uid(),
      now()
    )
    RETURNING id INTO v_id;
  ELSE
    UPDATE public.company_policies
       SET title = v_title,
           category = coalesce(nullif(btrim(p_category), ''), 'General'),
           summary = btrim(coalesce(p_summary, '')),
           content_body = btrim(coalesce(p_content_body, '')),
           storage_path = coalesce(nullif(btrim(coalesce(p_storage_path, '')), ''), storage_path),
           file_name = coalesce(nullif(btrim(coalesce(p_file_name, '')), ''), file_name),
           is_mandatory = coalesce(p_is_mandatory, true),
           is_published = coalesce(p_is_published, true),
           updated_at = now()
     WHERE id = p_id
     RETURNING id INTO v_id;
    IF v_id IS NULL THEN
      RAISE EXCEPTION 'Policy not found';
    END IF;
  END IF;

  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.hr_delete_company_policy(p_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF NOT public.has_any_module_access(ARRAY['Employees', 'Announcements & Events']) THEN
    RAISE EXCEPTION 'HR or Admin permission required';
  END IF;
  DELETE FROM public.company_policies WHERE id = p_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Policy not found'; END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.acknowledge_company_policy(p_policy_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF NOT public.is_active_member() THEN
    RAISE EXCEPTION 'Active account required';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.company_policies WHERE id = p_policy_id AND is_published = true) THEN
    RAISE EXCEPTION 'Published policy not found';
  END IF;
  INSERT INTO public.company_policy_acknowledgements (policy_id, user_id, acknowledged_at)
  VALUES (p_policy_id, auth.uid(), now())
  ON CONFLICT (policy_id, user_id) DO NOTHING;
END;
$function$;

REVOKE ALL ON FUNCTION public.hr_upsert_company_policy(uuid,text,text,text,text,text,text,boolean,boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.hr_upsert_company_policy(uuid,text,text,text,text,text,text,boolean,boolean) TO authenticated;
REVOKE ALL ON FUNCTION public.hr_delete_company_policy(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.hr_delete_company_policy(uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.acknowledge_company_policy(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.acknowledge_company_policy(uuid) TO authenticated;

-- =====================================================================
-- 5. Shift Swap Requests & Approvals
-- =====================================================================

CREATE TABLE IF NOT EXISTS public.shift_swap_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  requester_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  target_employee_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  work_date date NOT NULL,
  reason text NOT NULL,
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected')),
  reviewed_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  reviewed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.shift_swap_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.shift_swap_requests FROM anon, authenticated;
GRANT SELECT ON public.shift_swap_requests TO authenticated;

DROP POLICY IF EXISTS shift_swap_read ON public.shift_swap_requests;
CREATE POLICY shift_swap_read
ON public.shift_swap_requests
FOR SELECT
TO authenticated
USING (
  requester_id = (SELECT auth.uid())
  OR target_employee_id = (SELECT auth.uid())
  OR public.has_module_access('Shifts')
);

CREATE OR REPLACE FUNCTION public.smarthr_effective_shift_for_date(
  p_employee_id uuid,
  p_date date
)
RETURNS uuid
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_shift_id uuid;
BEGIN
  SELECT sa.shift_id INTO v_shift_id
  FROM public.shift_assignments sa
  WHERE sa.employee_id = p_employee_id AND sa.work_date = p_date
  LIMIT 1;
  IF v_shift_id IS NOT NULL THEN RETURN v_shift_id; END IF;

  IF to_regclass('public.employee_default_shift_history') IS NOT NULL THEN
    EXECUTE $q$
      SELECT s.shift_id
      FROM (
        SELECT eds.shift_id, eds.effective_from, 1 AS rnk, null::timestamptz AS ts
          FROM public.employee_default_shifts eds
         WHERE eds.employee_id = $1 AND eds.effective_from <= $2
        UNION ALL
        SELECT h.shift_id, h.effective_from, 0 AS rnk,
               coalesce(
                 (to_jsonb(h) ->> 'replaced_at')::timestamptz,
                 (to_jsonb(h) ->> 'changed_at')::timestamptz
               ) AS ts
          FROM public.employee_default_shift_history h
         WHERE h.employee_id = $1 AND h.effective_from <= $2
      ) s
      ORDER BY s.effective_from DESC, s.rnk DESC, s.ts DESC NULLS LAST
      LIMIT 1
    $q$
      INTO v_shift_id
      USING p_employee_id, p_date;
  ELSE
    SELECT eds.shift_id INTO v_shift_id
    FROM public.employee_default_shifts eds
    WHERE eds.employee_id = p_employee_id AND eds.effective_from <= p_date
    ORDER BY eds.effective_from DESC
    LIMIT 1;
  END IF;

  RETURN v_shift_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.request_shift_swap(
  p_target_employee_id uuid,
  p_work_date date,
  p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_id uuid;
  v_today_ist date := (now() AT TIME ZONE 'Asia/Kolkata')::date;
BEGIN
  IF v_uid IS NULL OR NOT public.is_active_member() THEN
    RAISE EXCEPTION 'Active member required';
  END IF;
  IF p_target_employee_id IS NULL OR p_target_employee_id = v_uid THEN
    RAISE EXCEPTION 'Choose another active colleague to swap shifts with';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = p_target_employee_id AND status = 'active') THEN
    RAISE EXCEPTION 'Target employee is not active';
  END IF;
  IF p_work_date IS NULL OR p_work_date < v_today_ist OR p_work_date > (v_today_ist + 90) THEN
    RAISE EXCEPTION 'Choose today or an upcoming date within 90 days';
  END IF;
  IF length(btrim(coalesce(p_reason, ''))) NOT BETWEEN 3 AND 500 THEN
    RAISE EXCEPTION 'Reason must contain 3 to 500 characters';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.shift_swap_requests s
     WHERE s.requester_id = v_uid AND s.work_date = p_work_date AND s.status = 'pending'
  ) THEN
    RAISE EXCEPTION 'You already have a pending shift swap request for this date';
  END IF;

  INSERT INTO public.shift_swap_requests (requester_id, target_employee_id, work_date, reason)
  VALUES (v_uid, p_target_employee_id, p_work_date, btrim(p_reason))
  RETURNING id INTO v_id;

  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.review_shift_swap(
  p_request_id uuid,
  p_approve boolean
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_req public.shift_swap_requests%ROWTYPE;
  v_req_shift uuid;
  v_tgt_shift uuid;
BEGIN
  IF NOT public.has_module_access('Shifts') THEN
    RAISE EXCEPTION 'Shifts module permission required';
  END IF;

  SELECT * INTO v_req FROM public.shift_swap_requests WHERE id = p_request_id FOR UPDATE;
  IF NOT FOUND OR v_req.status <> 'pending' THEN
    RAISE EXCEPTION 'Shift swap request unavailable or already reviewed';
  END IF;
  IF v_req.requester_id = auth.uid() THEN
    RAISE EXCEPTION 'You cannot review your own shift swap request';
  END IF;

  IF p_approve THEN
    v_req_shift := public.smarthr_effective_shift_for_date(v_req.requester_id, v_req.work_date);
    v_tgt_shift := public.smarthr_effective_shift_for_date(v_req.target_employee_id, v_req.work_date);

    IF v_req_shift IS NULL OR v_tgt_shift IS NULL THEN
      RAISE EXCEPTION 'Both employees must have an assigned shift on that date before swapping';
    END IF;
    IF v_req_shift = v_tgt_shift THEN
      RAISE EXCEPTION 'Both employees already have the same shift on that date';
    END IF;

    INSERT INTO public.shift_assignments (employee_id, shift_id, work_date)
    VALUES (v_req.requester_id, v_tgt_shift, v_req.work_date)
    ON CONFLICT (employee_id, work_date) DO UPDATE
      SET shift_id = excluded.shift_id;

    INSERT INTO public.shift_assignments (employee_id, shift_id, work_date)
    VALUES (v_req.target_employee_id, v_req_shift, v_req.work_date)
    ON CONFLICT (employee_id, work_date) DO UPDATE
      SET shift_id = excluded.shift_id;

    IF EXISTS (
      SELECT 1
        FROM information_schema.columns
       WHERE table_schema = 'public'
         AND table_name = 'shift_assignments'
         AND column_name = 'assigned_at'
    ) THEN
      EXECUTE 'UPDATE public.shift_assignments SET assigned_at = now() WHERE work_date = $1 AND employee_id IN ($2, $3)'
        USING v_req.work_date, v_req.requester_id, v_req.target_employee_id;
    END IF;
  END IF;

  UPDATE public.shift_swap_requests
     SET status = CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END,
         reviewed_by = auth.uid(),
         reviewed_at = now()
   WHERE id = p_request_id;

  IF to_regclass('public.smarthr_notifications') IS NOT NULL THEN
    INSERT INTO public.smarthr_notifications (recipient_id, title, body, event_type)
    VALUES
      (
        v_req.requester_id,
        'Shift swap ' || CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END,
        'Your shift swap request for ' || v_req.work_date::text || ' was ' ||
          CASE WHEN p_approve THEN 'approved.' ELSE 'rejected.' END,
        'shift_swap'
      ),
      (
        v_req.target_employee_id,
        'Shift swap ' || CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END,
        'Shift swap scheduled on ' || v_req.work_date::text || ' was ' ||
          CASE WHEN p_approve THEN 'approved.' ELSE 'rejected.' END,
        'shift_swap'
      );
  END IF;

  INSERT INTO public.audit_events (actor_id, action, target_user_id, details)
  VALUES (
    auth.uid(),
    CASE WHEN p_approve THEN 'shift_swap_approved' ELSE 'shift_swap_rejected' END,
    v_req.requester_id,
    pg_catalog.jsonb_build_object(
      'request_id', p_request_id,
      'target_employee_id', v_req.target_employee_id,
      'work_date', v_req.work_date,
      'status', CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END
    )
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.smarthr_effective_shift_for_date(uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.smarthr_effective_shift_for_date(uuid, date) TO authenticated;
REVOKE ALL ON FUNCTION public.request_shift_swap(uuid, date, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.request_shift_swap(uuid, date, text) TO authenticated;
REVOKE ALL ON FUNCTION public.review_shift_swap(uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.review_shift_swap(uuid, boolean) TO authenticated;

-- =====================================================================
-- 6. Server-Controlled NEW Feature Tags
-- =====================================================================

CREATE TABLE IF NOT EXISTS public.app_feature_tags (
  option_key text PRIMARY KEY,
  enabled boolean NOT NULL DEFAULT true,
  update_id text NOT NULL,
  duration_hours integer NOT NULL DEFAULT 24 CHECK (duration_hours BETWEEN 1 AND 720),
  updated_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.app_feature_tags ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.app_feature_tags FROM anon, authenticated;
GRANT SELECT ON public.app_feature_tags TO authenticated;

DROP POLICY IF EXISTS app_feature_tags_read ON public.app_feature_tags;
CREATE POLICY app_feature_tags_read
ON public.app_feature_tags
FOR SELECT
TO authenticated
USING (public.is_active_member());

CREATE OR REPLACE FUNCTION public.admin_set_feature_tag(
  p_option_key text,
  p_enabled boolean,
  p_update_id text DEFAULT NULL,
  p_duration_hours integer DEFAULT 24
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_key text := btrim(coalesce(p_option_key, ''));
  v_uid_tag text := coalesce(nullif(btrim(p_update_id), ''), to_char(now(), 'YYYY-MM-DD-HH24MI'));
BEGIN
  IF NOT public.is_super_admin() THEN
    RAISE EXCEPTION 'Super Admin permission required';
  END IF;
  IF length(v_key) < 2 OR length(v_key) > 60 THEN
    RAISE EXCEPTION 'Invalid feature key';
  END IF;
  IF coalesce(p_duration_hours, 24) NOT BETWEEN 1 AND 720 THEN
    RAISE EXCEPTION 'Duration hours must be between 1 and 720';
  END IF;

  INSERT INTO public.app_feature_tags (option_key, enabled, update_id, duration_hours, updated_by, updated_at)
  VALUES (v_key, coalesce(p_enabled, true), v_uid_tag, coalesce(p_duration_hours, 24), auth.uid(), now())
  ON CONFLICT (option_key) DO UPDATE
    SET enabled = excluded.enabled,
        update_id = excluded.update_id,
        duration_hours = excluded.duration_hours,
        updated_by = auth.uid(),
        updated_at = now();
END;
$function$;

REVOKE ALL ON FUNCTION public.admin_set_feature_tag(text, boolean, text, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_set_feature_tag(text, boolean, text, integer) TO authenticated;

-- =====================================================================
-- 7. Scheduled Auto-Reports & Daily Digest Alerts
-- =====================================================================

CREATE TABLE IF NOT EXISTS public.hr_auto_report_settings (
  id integer PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  daily_absent_enabled boolean NOT NULL DEFAULT true,
  pending_approvals_enabled boolean NOT NULL DEFAULT true,
  send_email boolean NOT NULL DEFAULT true,
  send_push boolean NOT NULL DEFAULT true,
  schedule_hour_ist integer NOT NULL DEFAULT 10 CHECK (schedule_hour_ist BETWEEN 0 AND 23),
  recipient_emails text[] NOT NULL DEFAULT '{}'::text[],
  last_sent_at timestamptz,
  updated_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  updated_at timestamptz NOT NULL DEFAULT now()
);

INSERT INTO public.hr_auto_report_settings (id) VALUES (1) ON CONFLICT (id) DO NOTHING;

ALTER TABLE public.hr_auto_report_settings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.hr_auto_report_settings FROM anon, authenticated;
GRANT SELECT ON public.hr_auto_report_settings TO authenticated;

DROP POLICY IF EXISTS auto_report_settings_read ON public.hr_auto_report_settings;
CREATE POLICY auto_report_settings_read
ON public.hr_auto_report_settings
FOR SELECT
TO authenticated
USING (public.has_any_module_access(ARRAY['Reports', 'Attendance Management', 'Payroll']));

CREATE OR REPLACE FUNCTION public.hr_save_auto_report_settings(
  p_daily_absent boolean,
  p_pending_approvals boolean,
  p_send_email boolean,
  p_send_push boolean,
  p_schedule_hour_ist integer,
  p_recipient_emails text[]
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_emails text[];
BEGIN
  IF NOT public.has_any_module_access(ARRAY['Reports', 'Attendance Management']) THEN
    RAISE EXCEPTION 'Reports or Attendance permission required';
  END IF;
  IF coalesce(p_schedule_hour_ist, 10) NOT BETWEEN 0 AND 23 THEN
    RAISE EXCEPTION 'Schedule hour must be 0-23 (IST)';
  END IF;

  SELECT coalesce(array_agg(DISTINCT lower(btrim(e))) FILTER (WHERE btrim(e) <> ''), '{}'::text[])
    INTO v_emails
    FROM unnest(coalesce(p_recipient_emails, '{}'::text[])) AS e;

  INSERT INTO public.hr_auto_report_settings (
    id, daily_absent_enabled, pending_approvals_enabled, send_email,
    send_push, schedule_hour_ist, recipient_emails, updated_by, updated_at
  )
  VALUES (
    1, coalesce(p_daily_absent, true), coalesce(p_pending_approvals, true),
    coalesce(p_send_email, true), coalesce(p_send_push, true),
    coalesce(p_schedule_hour_ist, 10), v_emails, auth.uid(), now()
  )
  ON CONFLICT (id) DO UPDATE
    SET daily_absent_enabled = excluded.daily_absent_enabled,
        pending_approvals_enabled = excluded.pending_approvals_enabled,
        send_email = excluded.send_email,
        send_push = excluded.send_push,
        schedule_hour_ist = excluded.schedule_hour_ist,
        recipient_emails = excluded.recipient_emails,
        updated_by = auth.uid(),
        updated_at = now();
END;
$function$;

CREATE OR REPLACE FUNCTION public.hr_daily_digest_summary(p_date date DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_date date := coalesce(p_date, (now() AT TIME ZONE 'Asia/Kolkata')::date);
  v_active_count integer := 0;
  v_punched_count integer := 0;
  v_pending_users integer := 0;
  v_pending_leaves integer := 0;
  v_pending_ot integer := 0;
  v_pending_corr integer := 0;
  v_pending_swaps integer := 0;
  v_leave_count integer := 0;
BEGIN
  IF NOT public.has_any_module_access(ARRAY['Reports', 'Attendance Management', 'Payroll']) THEN
    RAISE EXCEPTION 'Reports or HR permission required';
  END IF;

  SELECT count(*) INTO v_active_count FROM public.profiles WHERE status = 'active';
  SELECT count(*) INTO v_pending_users FROM public.profiles WHERE status = 'pending';

  SELECT count(DISTINCT user_id) INTO v_punched_count
  FROM public.attendance_sessions
  WHERE (clock_in AT TIME ZONE 'Asia/Kolkata')::date = v_date;

  SELECT count(DISTINCT employee_id) INTO v_leave_count
  FROM public.leave_requests
  WHERE status = 'approved' AND start_date <= v_date AND end_date >= v_date;

  SELECT count(*) INTO v_pending_leaves FROM public.leave_requests WHERE status = 'pending';
  SELECT count(*) INTO v_pending_ot FROM public.overtime_requests WHERE status = 'pending';
  SELECT count(*) INTO v_pending_corr FROM public.attendance_corrections WHERE status = 'pending';
  SELECT count(*) INTO v_pending_swaps FROM public.shift_swap_requests WHERE status = 'pending';

  RETURN pg_catalog.jsonb_build_object(
    'date', v_date::text,
    'active_employees', v_active_count,
    'punched_in', v_punched_count,
    'on_approved_leave', v_leave_count,
    'pending_users', v_pending_users,
    'pending_leaves', v_pending_leaves,
    'pending_ot', v_pending_ot,
    'pending_corrections', v_pending_corr,
    'pending_shift_swaps', v_pending_swaps
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.hr_save_auto_report_settings(boolean,boolean,boolean,boolean,integer,text[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.hr_save_auto_report_settings(boolean,boolean,boolean,boolean,integer,text[]) TO authenticated;
REVOKE ALL ON FUNCTION public.hr_daily_digest_summary(date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.hr_daily_digest_summary(date) TO authenticated;

COMMIT;
