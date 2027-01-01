-- =============================================================================
-- CH-009.6.6.1  Recovery backup — Manual Talent Verification
--
-- Captured from the LIVE deployed database (read-only MCP) on 2026-12-27,
-- BEFORE migration 20261229_add_manual_talent_verification.sql.
--
-- PRE-MIGRATION STATE (verified live)
--   public.protect_profile_system_fields()
--     owner        : postgres
--     security     : SECURITY INVOKER (prosecdef = false)
--     language     : plpgsql, volatile, returns trigger
--     proconfig    : {search_path=""}
--     proacl       : {=X/postgres,postgres=X/postgres,anon=X/postgres,
--                     authenticated=X/postgres,service_role=X/postgres}
--     md5(pg_get_functiondef, raw live text incl. CRLF body) =
--                    5533301a9409c55e74dfeb976f52ab2e
--     md5(replace(pg_get_functiondef, E'\r', '')) (LF-normalized) =
--                    b4538d402c367259367e77b16842b4ee
--   CH-009.6.6.1 migrated md5(replace(pg_get_functiondef, E'\r', '')) =
--                    3a2261ab0cf24bcf594e87d5f134a763
--   Trigger public.profiles.protect_profile_system_fields_trigger
--     BEFORE INSERT OR UPDATE ON public.profiles FOR EACH ROW
--     EXECUTE FUNCTION protect_profile_system_fields()   (enabled 'O')
--   public.set_talent_verification_status(uuid,text) : did NOT exist.
--   public.search_talents : exactly one overload (not touched by CH-009.6.6.1).
--
-- WHAT THIS SCRIPT DOES (single atomic transaction, no CASCADE)
--   1. Preflight: running as postgres; trigger function present; the RPC (if
--      present) has no dependent objects and is not referenced by other
--      function bodies.
--   2. DROP FUNCTION public.set_talent_verification_status(uuid, text)
--      (plain DROP; fails instead of cascading if anything depends on it).
--   3. Restore the ORIGINAL protect_profile_system_fields() body
--      (CREATE OR REPLACE preserves owner, ACL and trigger binding).
--   4. Post-recovery assertions, then PostgREST schema reload.
--
-- NOTES
--   * Verification statuses already written through the RPC are DATA and are
--     intentionally NOT reverted. Review them manually if required.
--   * Do not run this script unless a rollback of CH-009.6.6.1 is required.
--     It is safe to run on a database where the migration was never applied.
-- =============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Preflight
-- ---------------------------------------------------------------------------
DO $recovery_preflight$
DECLARE
    v_trig_fn oid;
    v_lf_md5  text;
    v_rpc     oid;
    v_cnt     integer;
BEGIN
    IF current_user <> 'postgres' THEN
        RAISE EXCEPTION 'Recovery preflight: must run as postgres (found %)', current_user;
    END IF;

    v_trig_fn := pg_catalog.to_regprocedure('public.protect_profile_system_fields()');
    IF v_trig_fn IS NULL THEN
        RAISE EXCEPTION 'Recovery preflight: public.protect_profile_system_fields() not found';
    END IF;

    -- Refuse to overwrite an unexpected newer trigger function definition.
    -- Accept ONLY the exact CH-009.6.6.1 migrated definition or the exact
    -- pre-CH-009.6.6.1 original definition (both LF-normalized).
    v_lf_md5 := pg_catalog.md5(pg_catalog.replace(pg_catalog.pg_get_functiondef(v_trig_fn), E'\r', ''));
    IF v_lf_md5 NOT IN (
        '3a2261ab0cf24bcf594e87d5f134a763', -- exact CH-009.6.6.1 migrated definition
        'b4538d402c367259367e77b16842b4ee'  -- exact original pre-CH-009.6.6.1 definition
    ) THEN
        RAISE EXCEPTION
            'Recovery preflight: refusing to overwrite unrecognized protect_profile_system_fields() definition (LF MD5 %)',
            v_lf_md5;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_trigger t
                    WHERE t.tgrelid = 'public.profiles'::pg_catalog.regclass
                      AND t.tgname = 'protect_profile_system_fields_trigger'
                      AND NOT t.tgisinternal) THEN
        RAISE EXCEPTION 'Recovery preflight: protect_profile_system_fields_trigger not found';
    END IF;

    v_rpc := pg_catalog.to_regprocedure('public.set_talent_verification_status(uuid,text)');
    IF v_rpc IS NOT NULL THEN
        -- Objects that depend on the RPC (policies, views, grants of other objects, ...).
        SELECT pg_catalog.count(*) INTO v_cnt
          FROM pg_catalog.pg_depend d
         WHERE d.refobjid = v_rpc
           AND d.deptype IN ('n', 'a')
           AND d.objid <> v_rpc;
        IF v_cnt > 0 THEN
            RAISE EXCEPTION 'Recovery preflight: % catalog object(s) depend on the RPC; refusing to drop', v_cnt;
        END IF;

        -- Other SQL/plpgsql functions that mention the RPC by name.
        SELECT pg_catalog.count(*) INTO v_cnt
          FROM pg_catalog.pg_proc p
         WHERE p.oid <> v_rpc
           AND p.prosrc LIKE '%set_talent_verification_status%';
        IF v_cnt > 0 THEN
            RAISE EXCEPTION 'Recovery preflight: % other function(s) reference the RPC; refusing to drop', v_cnt;
        END IF;
    END IF;
END
$recovery_preflight$;

-- ---------------------------------------------------------------------------
-- 2. Remove the new verification RPC (no CASCADE)
-- ---------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.set_talent_verification_status(uuid, text);

-- ---------------------------------------------------------------------------
-- 3. Restore the ORIGINAL protect_profile_system_fields() definition
--    (exact original, whitespace-normalised to LF).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.protect_profile_system_fields()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
    -- Trusted database and backend operations.
    IF current_user = 'service_role'
       OR (
           current_user IN ('postgres', 'supabase_auth_admin')
           AND auth.uid() IS NULL
       )
    THEN
        RETURN NEW;
    END IF;

    -- Protect system fields during profile creation.
    IF TG_OP = 'INSERT' THEN
        IF NEW.verification_status IS DISTINCT FROM 'unverified'
           OR NEW.rating IS DISTINCT FROM 0.0
           OR NEW.credits IS DISTINCT FROM 0
           OR NEW.submitted IS DISTINCT FROM 0
        THEN
            RAISE EXCEPTION
                'System-managed profile fields cannot be assigned by the client'
                USING ERRCODE = '42501';
        END IF;
    END IF;

    -- Prevent unauthorized changes to existing values.
    IF TG_OP = 'UPDATE' THEN
        IF NEW.verification_status IS DISTINCT FROM OLD.verification_status
           OR NEW.rating IS DISTINCT FROM OLD.rating
           OR NEW.credits IS DISTINCT FROM OLD.credits
           OR NEW.submitted IS DISTINCT FROM OLD.submitted
        THEN
            RAISE EXCEPTION
                'System-managed profile fields cannot be modified by the client'
                USING ERRCODE = '42501';
        END IF;
    END IF;

    RETURN NEW;
END;
$function$;

-- Explicitly re-assert original ownership and privileges (idempotent).
ALTER FUNCTION public.protect_profile_system_fields() OWNER TO postgres;
GRANT EXECUTE ON FUNCTION public.protect_profile_system_fields() TO PUBLIC, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 4. Post-recovery assertions
-- ---------------------------------------------------------------------------
DO $recovery_postcheck$
DECLARE
    v_proc pg_catalog.pg_proc%ROWTYPE;
    v_acl  text[];
BEGIN
    IF pg_catalog.to_regprocedure('public.set_talent_verification_status(uuid,text)') IS NOT NULL THEN
        RAISE EXCEPTION 'Recovery postcheck: RPC still exists';
    END IF;

    SELECT * INTO v_proc FROM pg_catalog.pg_proc
     WHERE oid = pg_catalog.to_regprocedure('public.protect_profile_system_fields()');

    IF v_proc.prosecdef
       OR pg_catalog.pg_get_userbyid(v_proc.proowner) <> 'postgres'
       OR v_proc.proconfig IS DISTINCT FROM ARRAY['search_path=""']::text[]
       OR v_proc.prorettype <> 'pg_catalog.trigger'::pg_catalog.regtype
       OR pg_catalog.md5(pg_catalog.replace(pg_catalog.pg_get_functiondef(v_proc.oid), E'\r', ''))
          IS DISTINCT FROM 'b4538d402c367259367e77b16842b4ee'
       OR pg_catalog.md5(pg_catalog.replace(v_proc.prosrc, E'\r', ''))
          IS DISTINCT FROM '6568f51f9b6ed05d8fdc4c85dadfdf7e' THEN
        RAISE EXCEPTION 'Recovery postcheck: protect_profile_system_fields() does not match the exact original definition';
    END IF;

    SELECT pg_catalog.array_agg(g ORDER BY g COLLATE "C")
      INTO v_acl
      FROM (
          SELECT DISTINCT
                 (CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE pg_catalog.pg_get_userbyid(a.grantee)::text END)::text AS g
            FROM pg_catalog.aclexplode(v_proc.proacl) a
           WHERE a.privilege_type = 'EXECUTE'
      ) grantees;
    IF v_acl IS DISTINCT FROM ARRAY['PUBLIC','anon','authenticated','postgres','service_role']::text[] THEN
        RAISE EXCEPTION 'Recovery postcheck: unexpected EXECUTE grantees on trigger function: %', v_acl;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_trigger t
                    WHERE t.tgrelid = 'public.profiles'::pg_catalog.regclass
                      AND t.tgname = 'protect_profile_system_fields_trigger'
                      AND t.tgenabled = 'O'
                      AND t.tgfoid = v_proc.oid) THEN
        RAISE EXCEPTION 'Recovery postcheck: system-fields trigger missing, disabled or rebound';
    END IF;

    IF (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc p
         WHERE p.pronamespace = 'public'::pg_catalog.regnamespace AND p.proname = 'search_talents') <> 1 THEN
        RAISE EXCEPTION 'Recovery postcheck: unexpected search_talents overload count';
    END IF;
END
$recovery_postcheck$;

NOTIFY pgrst, 'reload schema';

COMMIT;
