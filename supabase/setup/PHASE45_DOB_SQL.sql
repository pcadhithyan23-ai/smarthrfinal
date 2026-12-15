-- Apply manually after review; requires existing employee_records and profiles.
ALTER TABLE public.employee_records
ADD COLUMN IF NOT EXISTS date_of_birth date;

CREATE OR REPLACE FUNCTION public.hr_set_employee_dob(p_user_id uuid, p_dob date)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = auth.uid()
     AND p.role IN ('hr','super_admin') AND p.status = 'active') THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  IF p_dob IS NULL OR p_dob > current_date OR p_dob < DATE '1900-01-01' THEN
    RAISE EXCEPTION 'Invalid date of birth';
  END IF;
  UPDATE public.employee_records SET date_of_birth = p_dob WHERE user_id = p_user_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Employee record not found'; END IF;
END; $$;
REVOKE ALL ON FUNCTION public.hr_set_employee_dob(uuid,date) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.hr_set_employee_dob(uuid,date) TO authenticated;
