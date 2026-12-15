-- 099: paying a booking from the wallet is refused while the wallet flag is off. Not applied anywhere yet.
--
-- docs/PILOT.md step 1, "off means hidden and refused". 097 added the wallet flag and the web hides every
-- wallet screen, but pay_booking_with_wallet could still be called directly by any signed-in user with a
-- balance. From this migration it refuses with 22023 "The wallet is off for now." while flag_enabled('wallet')
-- is false, before it looks at the booking or touches any money. A missing flag counts as off.
--
-- One check added at the top; the rest of the function is the live text of 15 Dec 2026, unchanged. Same
-- signature and grants (authenticated, service_role), so docs/KOTLIN-API.md stays valid. Turning the wallet
-- back on is one flag change, no migration.

begin;

CREATE OR REPLACE FUNCTION public.pay_booking_with_wallet(p_booking_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_me      UUID := public.current_app_user_id();
  v_b       public.bookings%ROWTYPE;
  v_amount  NUMERIC(10, 2);
  v_pct     NUMERIC;
  v_fee     NUMERIC(10, 2);
  v_payment UUID;
  v_ref     TEXT;
BEGIN
  IF NOT public.flag_enabled('wallet') THEN
    RAISE EXCEPTION 'The wallet is off for now.' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_b FROM public.bookings WHERE id = p_booking_id FOR UPDATE;
  IF NOT FOUND OR v_me IS NULL OR v_b.passenger_id <> v_me THEN
    RAISE EXCEPTION 'Not your booking' USING ERRCODE = '42501';
  END IF;
  IF v_b.status <> 'pending_payment' THEN
    RAISE EXCEPTION 'This booking is not waiting for payment' USING ERRCODE = '22023';
  END IF;
  IF v_b.expires_at IS NOT NULL AND v_b.expires_at < NOW() THEN
    RAISE EXCEPTION 'The hold on this seat has run out' USING ERRCODE = '22023';
  END IF;

  v_amount := v_b.total_price;
  v_pct := public.setting_numeric('platform_fee_percent', 12);
  v_fee := COALESCE(v_b.service_fee, ROUND(v_amount * v_pct / 100, 2));
  v_ref := COALESCE(v_b.booking_reference, LEFT(v_b.id::TEXT, 8));

  PERFORM public.debit_wallet(
    v_me, v_amount, 'escrow_hold', 'wallet:' || v_b.id::TEXT,
    'Fare held for booking ' || v_ref, v_b.id
  );

  INSERT INTO public.payments (
    booking_id, user_id, payer_id, amount, currency, method, status,
    escrow_status, platform_fee, driver_earning, fee_percent,
    held_at, paid_at, idempotency_key
  ) VALUES (
    v_b.id, v_me, v_me, v_amount, 'KES', 'wallet', 'completed',
    'held', v_fee, v_amount - v_fee, v_pct,
    NOW(), NOW(), 'wallet:' || v_b.id::TEXT
  )
  RETURNING id INTO v_payment;

  UPDATE public.bookings
     SET status = 'confirmed',
         payment_id = v_payment,
         expires_at = NULL,
         updated_at = NOW()
   WHERE id = v_b.id
     AND status = 'pending_payment';

  PERFORM public.increment_trip_count(v_b.passenger_id);
  PERFORM public.increment_trip_count(v_b.driver_id);

  INSERT INTO public.notifications (user_id, type, title, body, data) VALUES
    (v_b.passenger_id, 'payment_success', 'Seat confirmed',
     'KES ' || v_amount || ' held until your ride ends.',
     jsonb_build_object('booking_id', v_b.id, 'payment_id', v_payment)),
    (v_b.driver_id, 'payment_success', 'Seat paid',
     'Fare held until the ride ends.',
     jsonb_build_object('booking_id', v_b.id, 'payment_id', v_payment));

  RETURN v_payment;
END;
$function$;

commit;
