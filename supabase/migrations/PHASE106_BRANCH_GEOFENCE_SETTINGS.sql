-- SmartHr v0.4: branch geofence configuration.
-- This migration is additive and matches the branch fields referenced by
-- BRANCH_WISE_GPS_ROLE_UPDATE.sql. Review against the live schema before apply.

ALTER TABLE public.branches
  ADD COLUMN IF NOT EXISTS latitude double precision,
  ADD COLUMN IF NOT EXISTS longitude double precision,
  ADD COLUMN IF NOT EXISTS geofence_radius_m integer;

ALTER TABLE public.branches
  DROP CONSTRAINT IF EXISTS branches_geofence_coordinates_pair_check;
ALTER TABLE public.branches
  ADD CONSTRAINT branches_geofence_coordinates_pair_check
  CHECK ((latitude IS NULL AND longitude IS NULL) OR
         (latitude BETWEEN -90 AND 90 AND longitude BETWEEN -180 AND 180));
ALTER TABLE public.branches
  DROP CONSTRAINT IF EXISTS branches_geofence_radius_positive_check;
ALTER TABLE public.branches
  ADD CONSTRAINT branches_geofence_radius_positive_check
  CHECK ((latitude IS NULL AND longitude IS NULL) OR geofence_radius_m > 0);

CREATE OR REPLACE FUNCTION public.hr_save_branch_geofence(
  p_id uuid,
  p_latitude double precision,
  p_longitude double precision,
  p_radius_m integer
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_role text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  SELECT p.role INTO v_role
    FROM public.profiles p
   WHERE p.id = auth.uid() AND p.status = 'active';

  IF v_role IS NULL OR v_role NOT IN ('super_admin', 'admin', 'hr') THEN
    RAISE EXCEPTION 'You are not allowed to change branch GPS settings';
  END IF;

  IF p_id IS NULL THEN
    RAISE EXCEPTION 'Branch ID is required';
  END IF;

  IF (p_latitude IS NULL) <> (p_longitude IS NULL) THEN
    RAISE EXCEPTION 'Latitude and longitude must both be configured';
  END IF;

  IF p_latitude IS NOT NULL AND
     (p_latitude NOT BETWEEN -90 AND 90 OR p_longitude NOT BETWEEN -180 AND 180) THEN
    RAISE EXCEPTION 'Latitude or longitude is outside the valid range';
  END IF;

  IF p_latitude IS NOT NULL AND (p_radius_m IS NULL OR p_radius_m <= 0) THEN
    RAISE EXCEPTION 'Geofence radius must be greater than zero';
  END IF;

  IF p_latitude IS NULL AND p_radius_m IS NOT NULL AND p_radius_m <= 0 THEN
    RAISE EXCEPTION 'Geofence radius must be greater than zero when supplied';
  END IF;

  UPDATE public.branches
     SET latitude = p_latitude,
         longitude = p_longitude,
         geofence_radius_m = CASE WHEN p_latitude IS NULL THEN NULL ELSE p_radius_m END
   WHERE id = p_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Branch not found';
  END IF;
END;
$function$;

REVOKE ALL ON FUNCTION public.hr_save_branch_geofence(uuid, double precision, double precision, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.hr_save_branch_geofence(uuid, double precision, double precision, integer) TO authenticated;
