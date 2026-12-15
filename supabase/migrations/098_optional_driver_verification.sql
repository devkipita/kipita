-- 098: optional driver verification. Not applied anywhere yet. From docs/drafts/pilot-safety/03.
--
-- docs/PILOT.md step 2. A driver no longer has to be verified to post a ride. A confirmed phone number is
-- still required. Verification stays as an optional seal that riders can filter for.
--
-- 1. publish_trip: the three driver_profiles checks (no application, rejected, still in review) are gone.
--    The phone check, seat and fare limits and the departure-in-the-past check stay. Status is always 'posted'.
--    Same signature, so docs/KOTLIN-API.md stays valid; the grant (authenticated, service_role) is unchanged.
-- 2. trips insert policy: "Trips published by verified drivers" is replaced by "Trips published by drivers":
--    own rides only, with a confirmed phone. The web posts through this policy (createTripAction).
--
-- Left alone on purpose: the awaiting_approval status, the publish_before_approval flag and the
-- driver_profiles table. They stay in the schema, unused.
--
-- Numbered 098, not 099: this is applied before direct pay, which docs/PILOT.md names 098 and which becomes 100 (099 is the wallet payment gate).

begin;

create or replace function public.publish_trip(
  p_from_location text,
  p_to_location text,
  p_departure_date date,
  p_departure_time time without time zone,
  p_seats_total integer,
  p_price_per_seat numeric,
  p_preferences jsonb default '{}'::jsonb,
  p_vehicle_id uuid default null::uuid,
  p_pickup_point text default null::text,
  p_dropoff_point text default null::text
)
returns setof trips
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_me uuid;
  v_trip public.trips%rowtype;
begin
  v_me := public.current_app_user_id();
  if v_me is null then
    raise exception 'Not signed in' using errcode = '28000';
  end if;

  if not public.my_phone_verified() then
    raise exception 'Confirm your phone number first.' using errcode = '42501';
  end if;

  if p_seats_total < 1 or p_seats_total > 8 then
    raise exception 'Seats must be between 1 and 8' using errcode = '22023';
  end if;

  if p_price_per_seat <= 0 then
    raise exception 'Fare must be greater than zero' using errcode = '22023';
  end if;

  if public.trip_departs_at(p_departure_date, p_departure_time) < now() then
    raise exception 'That departure is in the past' using errcode = '22023';
  end if;

  insert into public.trips (
    driver_id, vehicle_id, from_location, to_location,
    departure_date, departure_time, seats_total, seats_available,
    price_per_seat, preferences, pickup_point, dropoff_point, status
  ) values (
    v_me, p_vehicle_id, btrim(p_from_location), btrim(p_to_location),
    p_departure_date, p_departure_time, p_seats_total, p_seats_total,
    p_price_per_seat, coalesce(p_preferences, '{}'::jsonb), p_pickup_point, p_dropoff_point, 'posted'
  )
  returning * into v_trip;

  return next v_trip;
end;
$function$;

drop policy "Trips published by verified drivers" on public.trips;

create policy "Trips published by drivers" on public.trips
  for insert
  with check (driver_id = public.current_app_user_id() and public.my_phone_verified());

commit;
