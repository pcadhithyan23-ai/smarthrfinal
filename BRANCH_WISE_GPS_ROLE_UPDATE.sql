-- SmartHr: Branch-wise GPS geofence with role-based bypass
-- Apply this file in Supabase SQL Editor.
-- Privileged roles may punch from any location.
-- Employees are geofenced only when BOTH assigned-branch coordinates are configured.
-- If branch GPS coordinates are NULL (not configured), employee punch is allowed anywhere.
-- Admin/HR/Manager/Super Admin bypass branch geofencing; device GPS is still required.

CREATE OR REPLACE FUNCTION public.gps_clock_in(
  p_latitude double precision,
  p_longitude double precision,
  p_accuracy_m double precision
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_id uuid;
  v_user uuid := auth.uid();
  v_role text;
  v_branch_id uuid;
  v_branch_lat double precision;
  v_branch_lon double precision;
  v_radius integer;
  v_distance double precision;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  SELECT p.role
    INTO v_role
    FROM public.profiles p
   WHERE p.id = v_user AND p.status = 'active';

  IF v_role IS NULL THEN
    RAISE EXCEPTION 'Account is not active';
  END IF;

  IF p_latitude IS NULL OR p_longitude IS NULL OR p_accuracy_m IS NULL
     OR p_latitude NOT BETWEEN -90 AND 90
     OR p_longitude NOT BETWEEN -180 AND 180
     OR p_accuracy_m <= 0 OR p_accuracy_m > 150 THEN
    RAISE EXCEPTION 'Invalid or insufficiently accurate GPS location';
  END IF;

  IF v_role NOT IN ('super_admin', 'admin', 'hr', 'manager') THEN
    IF v_role <> 'employee' THEN
      RAISE EXCEPTION 'Your role is not allowed to punch attendance';
    END IF;

    SELECT er.branch_id
      INTO v_branch_id
      FROM public.employee_records er
     WHERE er.user_id = v_user;

    IF v_branch_id IS NOT NULL THEN
      SELECT b.latitude, b.longitude, b.geofence_radius_m
        INTO v_branch_lat, v_branch_lon, v_radius
        FROM public.branches b
       WHERE b.id = v_branch_id AND b.active = true;

      -- No branch GPS coordinates configured: allow employee punch from any location.
      -- Enforce the geofence only after BOTH branch coordinates are configured.
      IF v_branch_lat IS NOT NULL AND v_branch_lon IS NOT NULL THEN
        IF v_radius IS NULL OR v_radius <= 0 THEN
          RAISE EXCEPTION 'Assigned branch GPS radius must be greater than zero';
        END IF;

        v_distance := 6371000 * acos(
          greatest(-1::double precision, least(1::double precision,
            sin(radians(p_latitude)) * sin(radians(v_branch_lat)) +
            cos(radians(p_latitude)) * cos(radians(v_branch_lat)) *
            cos(radians(p_longitude - v_branch_lon))
          ))
        );

        IF v_distance > v_radius THEN
          RAISE EXCEPTION 'You are outside your assigned branch geofence (%.0f m away; allowed % m)',
            v_distance, v_radius;
        END IF;
      END IF;
    END IF;
  END IF;

  INSERT INTO public.attendance_sessions
    (user_id, clock_in_latitude, clock_in_longitude, clock_in_accuracy_m)
  VALUES
    (v_user, p_latitude, p_longitude, p_accuracy_m)
  RETURNING id INTO v_id;

  RETURN v_id;
EXCEPTION
  WHEN unique_violation THEN
    RAISE EXCEPTION 'You are already clocked in';
END;
$function$;


CREATE OR REPLACE FUNCTION public.gps_clock_out(
  p_latitude double precision,
  p_longitude double precision,
  p_accuracy_m double precision
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_id uuid;
  v_user uuid := auth.uid();
  v_role text;
  v_branch_id uuid;
  v_branch_lat double precision;
  v_branch_lon double precision;
  v_radius integer;
  v_distance double precision;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  SELECT p.role
    INTO v_role
    FROM public.profiles p
   WHERE p.id = v_user AND p.status = 'active';

  IF v_role IS NULL THEN
    RAISE EXCEPTION 'Account is not active';
  END IF;

  IF p_latitude IS NULL OR p_longitude IS NULL OR p_accuracy_m IS NULL
     OR p_latitude NOT BETWEEN -90 AND 90
     OR p_longitude NOT BETWEEN -180 AND 180
     OR p_accuracy_m <= 0 OR p_accuracy_m > 150 THEN
    RAISE EXCEPTION 'Invalid or insufficiently accurate GPS location';
  END IF;

  IF v_role NOT IN ('super_admin', 'admin', 'hr', 'manager') THEN
    IF v_role <> 'employee' THEN
      RAISE EXCEPTION 'Your role is not allowed to punch attendance';
    END IF;

    SELECT er.branch_id
      INTO v_branch_id
      FROM public.employee_records er
     WHERE er.user_id = v_user;

    IF v_branch_id IS NOT NULL THEN
      SELECT b.latitude, b.longitude, b.geofence_radius_m
        INTO v_branch_lat, v_branch_lon, v_radius
        FROM public.branches b
       WHERE b.id = v_branch_id AND b.active = true;

      -- No branch GPS coordinates configured: allow employee punch from any location.
      -- Enforce the geofence only after BOTH branch coordinates are configured.
      IF v_branch_lat IS NOT NULL AND v_branch_lon IS NOT NULL THEN
        IF v_radius IS NULL OR v_radius <= 0 THEN
          RAISE EXCEPTION 'Assigned branch GPS radius must be greater than zero';
        END IF;

        v_distance := 6371000 * acos(
          greatest(-1::double precision, least(1::double precision,
            sin(radians(p_latitude)) * sin(radians(v_branch_lat)) +
            cos(radians(p_latitude)) * cos(radians(v_branch_lat)) *
            cos(radians(p_longitude - v_branch_lon))
          ))
        );

        IF v_distance > v_radius THEN
          RAISE EXCEPTION 'You are outside your assigned branch geofence (%.0f m away; allowed % m)',
            v_distance, v_radius;
        END IF;
      END IF;
    END IF;
  END IF;

  UPDATE public.attendance_sessions
     SET clock_out = now(),
         clock_out_latitude = p_latitude,
         clock_out_longitude = p_longitude,
         clock_out_accuracy_m = p_accuracy_m
   WHERE user_id = v_user AND clock_out IS NULL
   RETURNING id INTO v_id;

  IF v_id IS NULL THEN
    RAISE EXCEPTION 'No open attendance session';
  END IF;

  RETURN v_id;
END;
$function$;
