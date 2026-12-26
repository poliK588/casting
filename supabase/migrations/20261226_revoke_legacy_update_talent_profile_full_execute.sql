-- Security hardening: revoke EXECUTE on legacy public.update_talent_profile_full
-- Already applied and verified in live Supabase.
-- Guarded with to_regprocedure so fresh installations without the legacy function do not fail.

BEGIN;

DO $$
BEGIN
    IF to_regprocedure('public.update_talent_profile_full(uuid, jsonb, jsonb)') IS NOT NULL THEN
        REVOKE EXECUTE ON FUNCTION
            public.update_talent_profile_full(uuid, jsonb, jsonb)
        FROM PUBLIC, anon, authenticated, supabase_read_only_user;
    END IF;
END;
$$;

COMMIT;
