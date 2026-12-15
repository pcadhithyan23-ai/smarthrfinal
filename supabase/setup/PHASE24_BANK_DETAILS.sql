-- Phase 24: Run after existing employee_self_service_details setup.
-- Back up production before applying. No existing data is removed.
ALTER TABLE public.employee_self_service_details
 ADD COLUMN IF NOT EXISTS bank_name text,
 ADD COLUMN IF NOT EXISTS bank_holder text,
 ADD COLUMN IF NOT EXISTS bank_account text,
 ADD COLUMN IF NOT EXISTS bank_ifsc text,
 ADD COLUMN IF NOT EXISTS bank_branch text;

CREATE OR REPLACE FUNCTION public.hr_update_employee_bank_details(
 p_user_id uuid, p_bank_name text, p_bank_holder text,
 p_bank_account text, p_bank_ifsc text, p_bank_branch text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
 IF NOT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id=auth.uid()
   AND p.role IN ('hr','super_admin') AND p.status='active') THEN
  RAISE EXCEPTION 'Not authorized';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM public.employee_records WHERE user_id=p_user_id) THEN
  RAISE EXCEPTION 'Employee record not found';
 END IF;
 IF nullif(btrim(p_bank_account),'') IS NOT NULL
    AND btrim(p_bank_account) !~ '^[0-9]{6,20}$' THEN
  RAISE EXCEPTION 'Bank account must contain 6 to 20 digits';
 END IF;
 IF nullif(btrim(p_bank_ifsc),'') IS NOT NULL
    AND upper(btrim(p_bank_ifsc)) !~ '^[A-Z]{4}0[A-Z0-9]{6}$' THEN
  RAISE EXCEPTION 'Invalid IFSC';
 END IF;
 INSERT INTO public.employee_self_service_details(user_id) VALUES (p_user_id)
 ON CONFLICT(user_id) DO NOTHING;
 UPDATE public.employee_self_service_details SET
  bank_name=nullif(btrim(p_bank_name),''),
  bank_holder=nullif(btrim(p_bank_holder),''),
  bank_account=nullif(btrim(p_bank_account),''),
  bank_ifsc=nullif(upper(btrim(p_bank_ifsc)),''),
  bank_branch=nullif(btrim(p_bank_branch),''), updated_at=now()
 WHERE user_id=p_user_id;
END; $$;
REVOKE ALL ON FUNCTION public.hr_update_employee_bank_details(uuid,text,text,text,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.hr_update_employee_bank_details(uuid,text,text,text,text,text) TO authenticated;
