-- 097 down: removes the two pilot flags. Not run.
--
-- With the rows gone, flag_enabled('wallet') and flag_enabled('direct_pay') answer false, and the web
-- reads a missing flag as false. That means the wallet would stay hidden after this down file runs.
-- To bring the wallet back, set the wallet flag to true instead of running this file.

BEGIN;

DELETE FROM public.feature_flags WHERE key IN ('wallet', 'direct_pay');

COMMIT;
