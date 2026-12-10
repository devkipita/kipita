-- 096 down: opens public access back up to how it was on 10 Dec, before the fix.
--
-- What comes back: every car's plate, registration and insurance details readable by any visitor, every
-- user's date of birth, gender and admin flag readable by any visitor, ride requests readable by any
-- visitor, visitor write rights on every table, and visitor rights to run the functions listed below.
-- Not run. Table and column rights come back as "all", which is how Supabase created them; if any table
-- had a narrower right before, it is not restored.

BEGIN;

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON TABLES TO anon;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON FUNCTIONS TO anon;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON SEQUENCES TO anon;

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
       AND p.proname = ANY (ARRAY[
             'admin_audit_log', 'admin_overview', 'admin_payments', 'admin_reports',
             'admin_set_report_status', 'admin_set_user_status', 'admin_trip', 'admin_trips',
             'admin_users', 'claim_referral', 'confirm_send_handover', 'create_send_request',
             'driver_applications', 'ensure_referral_code', 'list_return_capacity',
             'pending_driver_applications', 'publish_trip', 'record_admin_action',
             'referral_summary', 'rls_auto_enable', 'set_driver_approval', 'set_flag',
             'set_setting', 'submit_driver_kyc', 'wallet_summary',
             'bookings_set_price', 'broadcast_new_request', 'broadcast_new_trip',
             'handle_new_user', 'handle_new_user_wallet', 'notify_driver_trip_posted',
             'push_notification_on_insert', 'sync_alert_confirmation_counts',
             'sync_auth_user_profile', 'sync_trusted_reporter', 'touch_case_on_message',
             'update_alert_comment_count', 'update_alert_reaction_count',
             'update_conversation_last_message', 'update_user_rating'
           ])
  LOOP
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO anon', r.sig);
  END LOOP;
END $$;

GRANT INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO anon;
GRANT TRUNCATE, REFERENCES, TRIGGER ON ALL TABLES IN SCHEMA public TO anon, authenticated;

DROP POLICY IF EXISTS "Requests readable by signed-in users" ON public.ride_requests;
CREATE POLICY "Requests readable" ON public.ride_requests FOR SELECT USING (true);
GRANT SELECT ON public.ride_requests TO anon;

GRANT SELECT (date_of_birth, gender, is_admin) ON public.users TO anon, authenticated;

GRANT SELECT ON public.vehicles TO anon, authenticated;

COMMIT;
