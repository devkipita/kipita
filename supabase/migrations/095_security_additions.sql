-- 095: security fix, step 1 of 2. Safe to apply at any time: it adds things and closes holes nobody
-- uses, and nothing the web app does today stops working. Step 2 (096) is the lock-down and must only
-- be applied after the web change that goes with it is live.
--
-- Found on 10 Dec (a logged-out visitor could read every car's number plate):
--
-- 1. my_vehicles(): the signed-in driver's own cars, with plates. The web reads the garage through it
--    once 096 stops the table from handing out plates.
-- 2. trip_vehicle_plates(trip ids): the plate of a ride's car, only to the ride's driver, an admin, or a
--    passenger whose seat is paid (confirmed, under way or completed). Nobody else gets one.
-- 3. record_admin_action: audit rows can only be written by the server and by the functions that call
--    it (they run as the owner). Before this a logged-out visitor could write audit rows.
-- 4. ensure_referral_code: a signed-in caller always gets their own code, never another user's.
-- 5. confirm_send_handover: no caller (or a ride with no driver) no longer skips the "only the driver"
--    check. Send is off and has no shipments, so nothing was hit.
-- 6. refund_requests: the admin policy asks is_admin() instead of reading users.is_admin, so it keeps
--    working when 096 hides that column.
-- 7. Every SECURITY DEFINER function gets a fixed search_path (six had none).

BEGIN;

-- ── 1. The driver's own cars ─────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.my_vehicles()
RETURNS SETOF public.vehicles
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT v.*
    FROM public.vehicles v
   WHERE v.driver_id = public.current_app_user_id()
   ORDER BY v.created_at DESC;
$function$;

REVOKE ALL ON FUNCTION public.my_vehicles() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_vehicles() TO authenticated, service_role;

-- ── 2. The plate of a ride's car, to the people who need it ──────────────────
CREATE OR REPLACE FUNCTION public.trip_vehicle_plates(p_trip_ids uuid[])
RETURNS TABLE (trip_id uuid, plate_number text)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT t.id, v.plate_number
    FROM public.trips t
    JOIN public.vehicles v ON v.id = t.vehicle_id
   WHERE t.id = ANY (p_trip_ids[1:50])
     AND (
           t.driver_id = public.current_app_user_id()
        OR public.is_admin()
        OR EXISTS (
             SELECT 1
               FROM public.bookings b
              WHERE b.trip_id = t.id
                AND b.passenger_id = public.current_app_user_id()
                AND b.status IN ('confirmed', 'in_progress', 'completed')
           )
     );
$function$;

REVOKE ALL ON FUNCTION public.trip_vehicle_plates(uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.trip_vehicle_plates(uuid[]) TO authenticated, service_role;

-- ── 3. Audit rows: server and owner-run functions only ───────────────────────
REVOKE ALL ON FUNCTION public.record_admin_action(TEXT, TEXT, TEXT, JSONB) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_admin_action(TEXT, TEXT, TEXT, JSONB) TO service_role;

-- ── 4. Referral code: a signed-in caller gets their own ──────────────────────
CREATE OR REPLACE FUNCTION public.ensure_referral_code(p_user_id uuid DEFAULT NULL::uuid)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_user_id UUID;
  v_code    TEXT;
  v_base    TEXT;
  v_try     INT := 0;
BEGIN
  -- Only the server (no signed-in user) may name another user; anyone signed in gets their own.
  IF auth.uid() IS NULL THEN
    v_user_id := COALESCE(p_user_id, public.current_app_user_id());
  ELSE
    v_user_id := public.current_app_user_id();
  END IF;
  IF v_user_id IS NULL THEN RETURN NULL; END IF;

  SELECT code INTO v_code FROM public.referral_codes WHERE user_id = v_user_id;
  IF v_code IS NOT NULL THEN RETURN v_code; END IF;

  SELECT UPPER(REGEXP_REPLACE(COALESCE(NULLIF(SPLIT_PART(full_name, ' ', 1), ''), 'RIDER'), '[^A-Za-z]', '', 'g'))
    INTO v_base
    FROM public.users WHERE id = v_user_id;

  v_base := SUBSTRING(COALESCE(NULLIF(v_base, ''), 'RIDER') FROM 1 FOR 6);

  LOOP
    v_try := v_try + 1;
    v_code := v_base || SUBSTRING(UPPER(REPLACE(gen_random_uuid()::TEXT, '-', '')) FROM 1 FOR 4);

    BEGIN
      INSERT INTO public.referral_codes (user_id, code) VALUES (v_user_id, v_code);
      RETURN v_code;
    EXCEPTION
      WHEN unique_violation THEN
        SELECT code INTO v_code FROM public.referral_codes WHERE user_id = v_user_id;
        IF v_code IS NOT NULL THEN RETURN v_code; END IF;
        IF v_try > 8 THEN RAISE EXCEPTION 'could not allocate referral code'; END IF;
    END;
  END LOOP;
END;
$function$;

-- ── 5. Send handover: no caller, no handover ─────────────────────────────────
CREATE OR REPLACE FUNCTION public.confirm_send_handover(p_booking_id uuid, p_code text, p_leg text)
RETURNS SETOF public.send_bookings
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_me  UUID;
  v_row public.send_bookings%ROWTYPE;
BEGIN
  v_me := public.current_app_user_id();

  SELECT b.* INTO v_row FROM public.send_bookings b
   WHERE b.id = p_booking_id FOR UPDATE;

  IF v_row.id IS NULL THEN
    RAISE EXCEPTION 'Shipment not found' USING ERRCODE = 'P0002';
  END IF;

  IF v_me IS NULL OR v_row.driver_id IS DISTINCT FROM v_me THEN
    RAISE EXCEPTION 'Only the driver can confirm a handover' USING ERRCODE = '42501';
  END IF;

  IF p_leg = 'pickup' THEN
    IF v_row.pickup_code <> btrim(p_code) THEN
      RAISE EXCEPTION 'That pickup code does not match' USING ERRCODE = '22023';
    END IF;
    UPDATE public.send_bookings b
       SET status = 'in_transit', collected_at = NOW(), updated_at = NOW()
     WHERE b.id = p_booking_id RETURNING * INTO v_row;

  ELSIF p_leg = 'delivery' THEN
    IF v_row.delivery_code <> btrim(p_code) THEN
      RAISE EXCEPTION 'That delivery code does not match' USING ERRCODE = '22023';
    END IF;
    IF v_row.collected_at IS NULL THEN
      RAISE EXCEPTION 'This parcel has not been collected yet' USING ERRCODE = '22023';
    END IF;
    UPDATE public.send_bookings b
       SET status = 'delivered', delivered_at = NOW(), updated_at = NOW()
     WHERE b.id = p_booking_id RETURNING * INTO v_row;

  ELSE
    RAISE EXCEPTION 'Unknown handover leg' USING ERRCODE = '22023';
  END IF;

  RETURN NEXT v_row;
END;
$function$;

-- ── 6. Refund policy: ask is_admin(), not the column ─────────────────────────
DROP POLICY IF EXISTS "Admins read refunds" ON public.refund_requests;
CREATE POLICY "Admins read refunds" ON public.refund_requests
  FOR SELECT USING (public.is_admin());

-- ── 7. Fixed search_path on every SECURITY DEFINER function ──────────────────
DO $$
DECLARE
  r RECORD;
BEGIN
  FOR r IN
    SELECT p.oid::regprocedure AS sig
      FROM pg_proc p
      JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public'
       AND p.prosecdef
       AND NOT EXISTS (
             SELECT 1 FROM unnest(COALESCE(p.proconfig, '{}'::text[])) c
              WHERE c LIKE 'search_path=%'
           )
  LOOP
    EXECUTE format('ALTER FUNCTION %s SET search_path TO ''public''', r.sig);
  END LOOP;
END $$;

COMMIT;
