-- 096: security fix, step 2 of 2. Apply only after 095 AND the web change that reads plates and the
-- admin flag through functions are live (the old web reads those columns directly and would break).
--
-- Found on 10 Dec: a logged-out visitor could read, through the public API, every car's number plate
-- and insurance and registration details, every user's date of birth, gender and admin flag, and the
-- ride requests. This closes that, and tightens what a logged-out visitor can touch.
--
-- 1. vehicles: plate, registration, insurance and inspection columns are no longer readable by anyone
--    through the table. The owner reads them with my_vehicles(); a ride's plate comes from
--    trip_vehicle_plates() (095).
-- 2. users: date of birth, gender and the admin flag are no longer readable by anyone through the
--    table. The owner reads their own with current_user_profile(); the admin check is is_admin().
-- 3. ride_requests: signed-in users only (a logged-out visitor has no driver view).
-- 4. Table rights: a visitor can no longer insert, update or delete anywhere except the waitlist
--    sign-up; nobody holds truncate, references or trigger rights through the API.
-- 5. Functions: a visitor can no longer run the admin, wallet, referral, publish or KYC functions.
--    A short list stays open to them because pages that load without sign-in call them.
-- 6. New tables and sequences are closed to visitors by default, so a forgotten grant fails closed. A
--    future table a visitor should see needs an explicit GRANT to anon.
--    New FUNCTIONS are not closed by this: PostgreSQL gives every new function EXECUTE to PUBLIC, which
--    includes visitors (checked in the 15 Dec test). A new function a visitor must not run needs
--    REVOKE EXECUTE ON FUNCTION ... FROM PUBLIC, anon in the migration that creates it.
--
-- New vehicles columns are not readable until granted: add a GRANT SELECT (column) when adding one.

BEGIN;

-- ── 1. Vehicles ──────────────────────────────────────────────────────────────
REVOKE SELECT ON public.vehicles FROM anon, authenticated;

DO $$
DECLARE
  v_cols TEXT;
BEGIN
  SELECT string_agg(quote_ident(column_name), ', ' ORDER BY ordinal_position)
    INTO v_cols
    FROM information_schema.columns
   WHERE table_schema = 'public'
     AND table_name = 'vehicles'
     AND column_name NOT IN ('plate_number', 'registration_number', 'insurance_number',
                             'insurance_expiry', 'inspection_expiry');
  EXECUTE format('GRANT SELECT (%s) ON public.vehicles TO anon, authenticated', v_cols);
END $$;

-- ── 2. Users ─────────────────────────────────────────────────────────────────
REVOKE SELECT (date_of_birth, gender, is_admin) ON public.users FROM anon, authenticated;

-- ── 3. Ride requests ─────────────────────────────────────────────────────────
DROP POLICY IF EXISTS "Requests readable" ON public.ride_requests;
CREATE POLICY "Requests readable by signed-in users" ON public.ride_requests
  FOR SELECT TO authenticated USING (true);
REVOKE SELECT ON public.ride_requests FROM anon;

-- ── 4. Table rights ──────────────────────────────────────────────────────────
REVOKE TRUNCATE, REFERENCES, TRIGGER ON ALL TABLES IN SCHEMA public FROM anon, authenticated;
REVOKE INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public FROM anon;
GRANT INSERT ON public.waitlist TO anon;

-- ── 5. Functions a visitor can run ───────────────────────────────────────────
-- Left open: these return nothing, false or a public number for a visitor, or are called by pages that
-- load without sign-in (feature flags, fare maths, alert view counts, search history).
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
       AND p.proname NOT IN (
             'is_admin', 'current_app_user_id', 'current_user_profile', 'my_phone_verified',
             'flag_enabled', 'fare_breakdown', 'service_fee_for',
             'record_alert_view', 'record_alert_impressions', 'record_route_interest'
           )
  LOOP
    EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC, anon', r.sig);
  END LOOP;
END $$;

-- ── 6. Closed by default for tables and sequences added later ────────────────
-- The functions line only removes the explicit anon grant; PUBLIC execute on new functions stays, so
-- every new function still needs its own REVOKE (see the header).
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON TABLES FROM anon;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON FUNCTIONS FROM anon;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON SEQUENCES FROM anon;

COMMIT;
