-- 095 down: puts back what 095 changed.
--
-- What comes back: audit rows writable by anyone (record_admin_action open to visitors and signed-in
-- users), the old ensure_referral_code and confirm_send_handover bodies, the refund policy that reads
-- users.is_admin, and the six functions without a fixed search_path. Not run.
-- Run 096_down first if 096 was applied: the web reads plates through the two functions dropped here.

BEGIN;

DROP FUNCTION IF EXISTS public.trip_vehicle_plates(uuid[]);
DROP FUNCTION IF EXISTS public.my_vehicles();

GRANT EXECUTE ON FUNCTION public.record_admin_action(TEXT, TEXT, TEXT, JSONB) TO anon, authenticated;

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
  v_user_id := COALESCE(p_user_id, public.current_app_user_id());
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

  IF v_row.driver_id <> v_me THEN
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

DROP POLICY IF EXISTS "Admins read refunds" ON public.refund_requests;
CREATE POLICY "Admins read refunds" ON public.refund_requests
  FOR SELECT USING (EXISTS (SELECT 1 FROM users WHERE users.auth_id = auth.uid() AND users.is_admin));

ALTER FUNCTION public.update_alert_comment_count() RESET search_path;
ALTER FUNCTION public.update_alert_reaction_count() RESET search_path;
ALTER FUNCTION public.update_conversation_last_message() RESET search_path;
ALTER FUNCTION public.update_user_rating() RESET search_path;
ALTER FUNCTION public.deduct_seats(uuid, integer) RESET search_path;
ALTER FUNCTION public.increment_trip_count(uuid) RESET search_path;

COMMIT;
