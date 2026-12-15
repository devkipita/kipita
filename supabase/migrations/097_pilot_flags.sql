-- 097: pilot flags. Not applied anywhere yet.
--
-- docs/PILOT.md step 1. Two switches, both read by SQL through flag_enabled() and by the web through
-- the feature_flags table, never through an environment variable.
--
--   wallet     false  The wallet, top-up, withdrawal, referral credit and invite friends are switched off.
--                     The tables, functions and edge functions stay; the web hides every entry and the
--                     topup-wallet and withdraw-wallet edge functions answer 403.
--   direct_pay true   A rider pays the driver directly. Kipita takes no payment and holds no money. The
--                     web never offers the wallet in the pay screen while this is on.
--
-- Rows only. No table, column, policy or function changes, so nothing here widens access.
-- ON CONFLICT DO NOTHING: if an admin already set either flag, that choice stands.

BEGIN;

INSERT INTO public.feature_flags (key, enabled, label) VALUES
  ('wallet',     FALSE, 'Wallet, top-up, withdrawal and invite friends'),
  ('direct_pay', TRUE,  'Riders pay the driver directly')
ON CONFLICT (key) DO NOTHING;

COMMIT;
