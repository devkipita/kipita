-- 098 down: puts back the verification check on publishing, exactly as it was live on 15 Dec 2026. Not run.
--
-- After this runs a driver with no application, a rejected driver, or one still in review (while
-- publish_before_approval is off) cannot post a ride again, in publish_trip and in the trips insert rule.
-- Rides already posted by unverified drivers stay as they are.

begin;

create or replace function public.publish_trip(p_from_location text, p_to_location text, p_departure_date date, p_departure_time time without time zone, p_seats_total integer, p_price_per_seat numeric, p_preferences jsonb DEFAULT '{}'::jsonb, p_vehicle_id uuid DEFAULT NULL::uuid, p_pickup_point text DEFAULT NULL::text, p_dropoff_point text DEFAULT NULL::text)
 RETURNS SETOF trips
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_me   UUID;
  v_kyc  public.kyc_status;
  v_trip public.trips%ROWTYPE;
BEGIN
  v_me := public.current_app_user_id();
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Not signed in' USING ERRCODE = '28000';
  END IF;

  SELECT d.approval_status INTO v_kyc
    FROM public.driver_profiles d WHERE d.user_id = v_me;

  IF v_kyc IS NULL OR v_kyc = 'not_submitted' THEN
    RAISE EXCEPTION 'Finish driver verification first' USING ERRCODE = '42501';
  END IF;

  IF v_kyc = 'rejected' THEN
    RAISE EXCEPTION 'Your driver application was not approved' USING ERRCODE = '42501';
  END IF;

  IF v_kyc <> 'approved' AND NOT public.flag_enabled('publish_before_approval') THEN
    RAISE EXCEPTION 'Your driver application is still being reviewed'
      USING ERRCODE = '42501';
  END IF;

  IF NOT public.my_phone_verified() THEN
    RAISE EXCEPTION 'Confirm your phone number first.' USING ERRCODE = '42501';
  END IF;

  IF p_seats_total < 1 OR p_seats_total > 8 THEN
    RAISE EXCEPTION 'Seats must be between 1 and 8' USING ERRCODE = '22023';
  END IF;

  IF p_price_per_seat <= 0 THEN
    RAISE EXCEPTION 'Fare must be greater than zero' USING ERRCODE = '22023';
  END IF;

  IF public.trip_departs_at(p_departure_date, p_departure_time) < NOW() THEN
    RAISE EXCEPTION 'That departure is in the past' USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.trips (
    driver_id, vehicle_id, from_location, to_location,
    departure_date, departure_time, seats_total, seats_available,
    price_per_seat, preferences, pickup_point, dropoff_point, status
  ) VALUES (
    v_me, p_vehicle_id, btrim(p_from_location), btrim(p_to_location),
    p_departure_date, p_departure_time, p_seats_total, p_seats_total,
    p_price_per_seat, COALESCE(p_preferences, '{}'::jsonb),
    p_pickup_point, p_dropoff_point, 'posted'
  )
  RETURNING * INTO v_trip;

  RETURN NEXT v_trip;
END;
$function$;

drop policy "Trips published by drivers" on public.trips;

create policy "Trips published by verified drivers" on public.trips
  for insert
  with check (
    driver_id = public.current_app_user_id()
    and exists (
      select 1 from public.driver_profiles d
      where d.user_id = public.current_app_user_id()
        and (d.approval_status = 'approved'
             or (d.approval_status = 'pending'
                 and (trips.status = 'awaiting_approval' or public.flag_enabled('publish_before_approval'))))
    )
    and public.my_phone_verified()
  );

commit;
