-- =============================================================================
-- CH-009.6.6.1  Manual Talent Verification — Backend
--
-- Adds public.set_talent_verification_status(uuid, text), the ONLY supported
-- path for an administrator to verify / revoke a talent, and narrowly extends
-- public.protect_profile_system_fields() so that this one RPC (and nothing
-- else reachable by clients) may change profiles.verification_status.
--
-- NOT YET DEPLOYED. Review supabase/tests/talent_verification_dry_run.sql first.
-- Recovery: supabase/backups/talent_verification_before_CH00966.sql
--
-- SECURITY DESIGN (summary; see report for full discussion)
--   The trigger permits a verification_status change only when the explicit
--   conjunction evaluates strictly to TRUE (FALSE and NULL both fail closed):
--     1. current_user = 'postgres'
--          -> true only inside a SECURITY DEFINER function owned by postgres.
--             Client sessions run as authenticated/anon, and SET ROLE to
--             postgres is impossible for them. Direct PostgREST UPDATEs
--             (including by an Admin) therefore always fail this test.
--     2. auth.uid() IS NOT NULL AND (public.is_admin() IS TRUE)
--          -> the end user behind the request is a real authenticated admin.
--     3. NEW.verification_status IS NOT NULL AND IN ('verified','unverified'),
--        same non-null row id, OLD.role = 'talent', OLD.auth_id <> auth.uid().
--     4. pg_catalog.pg_trigger_depth() = 1 and transaction-local binding token
--        app.verification_rpc equals '<profile id>:<new status>', set by the
--        RPC immediately before its single UPDATE and cleared right after.
--        This is defence in depth (it stops any OTHER postgres-owned SECURITY
--        DEFINER function that might update profiles on behalf of an admin);
--        it is NOT the sole authorization — conditions 1-3 are required too.
--   rating, credits, submitted remain unconditionally protected for clients;
--   role remains protected by protect_profile_role_trigger (unchanged).
--
-- Dependencies: public.is_admin(), public.profile_private_info,
--               public.media, public.profiles.
-- Does NOT touch: search_talents, talent_search_contract, talent_base,
--                 RLS policies, table grants, triggers (definitions), data.
-- =============================================================================

BEGIN;

-- >>> MIGRATION BODY START (reproduced verbatim by supabase/tests/talent_verification_dry_run.sql)

-- ---------------------------------------------------------------------------
-- 1. Preflight: validate deployed objects BEFORE any change
-- ---------------------------------------------------------------------------
DO $preflight$
DECLARE
    v_proc            pg_catalog.pg_proc%ROWTYPE;
    v_funcdef_raw_md5 text;
    v_funcdef_lf_md5  text;
    v_cnt             integer;
    v_dist            text;
BEGIN
    IF current_user <> 'postgres' THEN
        RAISE EXCEPTION 'CH-009.6.6.1 preflight: must run as postgres (found %), because the RPC owner must be postgres', current_user;
    END IF;

    -- Target RPC must not exist yet.
    IF pg_catalog.to_regprocedure('public.set_talent_verification_status(uuid,text)') IS NOT NULL THEN
        RAISE EXCEPTION 'CH-009.6.6.1 preflight: public.set_talent_verification_status(uuid,text) already exists';
    END IF;

    -- public.is_admin() must be the verified SECURITY DEFINER helper.
    SELECT * INTO v_proc FROM pg_catalog.pg_proc
     WHERE oid = pg_catalog.to_regprocedure('public.is_admin()');
    IF NOT FOUND OR NOT v_proc.prosecdef
       OR pg_catalog.pg_get_userbyid(v_proc.proowner) <> 'postgres'
       OR v_proc.prosrc NOT LIKE '%p.role = ''admin''%' THEN
        RAISE EXCEPTION 'CH-009.6.6.1 preflight: public.is_admin() does not match the verified definition';
    END IF;

    -- protect_profile_system_fields() must match the exact verified ORIGINAL
    -- definition (live raw CRLF MD5 5533301a9409c55e74dfeb976f52ab2e;
    -- LF-normalized pg_get_functiondef MD5 b4538d402c367259367e77b16842b4ee).
    SELECT * INTO v_proc FROM pg_catalog.pg_proc
     WHERE oid = pg_catalog.to_regprocedure('public.protect_profile_system_fields()');
    IF NOT FOUND THEN
        RAISE EXCEPTION 'CH-009.6.6.1 preflight: public.protect_profile_system_fields() not found';
    END IF;
    v_funcdef_raw_md5 := pg_catalog.md5(pg_catalog.pg_get_functiondef(v_proc.oid));
    v_funcdef_lf_md5  := pg_catalog.md5(pg_catalog.replace(pg_catalog.pg_get_functiondef(v_proc.oid), E'\r', ''));
    IF pg_catalog.pg_get_userbyid(v_proc.proowner) <> 'postgres'
       OR v_proc.prosecdef
       OR v_proc.proconfig IS DISTINCT FROM ARRAY['search_path=""']::text[]
       OR v_proc.prorettype <> 'pg_catalog.trigger'::pg_catalog.regtype
       OR v_funcdef_raw_md5 NOT IN (
           '5533301a9409c55e74dfeb976f52ab2e',
           'b4538d402c367259367e77b16842b4ee'
       )
       OR v_funcdef_lf_md5 IS DISTINCT FROM 'b4538d402c367259367e77b16842b4ee' THEN
        RAISE EXCEPTION
            'CH-009.6.6.1 preflight: protect_profile_system_fields() does not match the exact original definition (raw MD5 %, LF MD5 %)',
            v_funcdef_raw_md5, v_funcdef_lf_md5;
    END IF;

    -- Exactly one enabled system-fields trigger on public.profiles.
    SELECT count(*) INTO v_cnt
      FROM pg_catalog.pg_trigger t
     WHERE t.tgrelid = 'public.profiles'::pg_catalog.regclass
       AND NOT t.tgisinternal
       AND t.tgname = 'protect_profile_system_fields_trigger'
       AND t.tgenabled = 'O'
       AND t.tgfoid = v_proc.oid;
    IF v_cnt <> 1 THEN
        RAISE EXCEPTION 'CH-009.6.6.1 preflight: protect_profile_system_fields_trigger missing, disabled or rebound';
    END IF;

    -- Required columns.
    SELECT count(*) INTO v_cnt
      FROM pg_catalog.pg_attribute a
     WHERE a.attnum > 0 AND NOT a.attisdropped
       AND (
            (a.attrelid = 'public.profiles'::pg_catalog.regclass AND
                (a.attname, pg_catalog.format_type(a.atttypid, a.atttypmod)) IN
                (('id','uuid'),('auth_id','uuid'),('role','text'),('verification_status','text'),
                 ('first_name','text'),('last_name','text'),('birth_date','date'),
                 ('gender','text'),('city','text')))
         OR (a.attrelid = 'public.profile_private_info'::pg_catalog.regclass AND
                (a.attname, pg_catalog.format_type(a.atttypid, a.atttypmod)) IN
                (('auth_id','uuid'),('phone','text')))
         OR (a.attrelid = 'public.media'::pg_catalog.regclass AND
                (a.attname, pg_catalog.format_type(a.atttypid, a.atttypmod)) IN
                (('profile_id','uuid'),('type','text'),('media_context','text'),
                 ('status','text'),('deleted_at','timestamp with time zone')))
       );
    IF v_cnt <> 16 THEN
        RAISE EXCEPTION 'CH-009.6.6.1 preflight: expected column set not found (matched % of 16)', v_cnt;
    END IF;

    -- search_talents must exist exactly once (it is never modified here).
    SELECT count(*) INTO v_cnt FROM pg_catalog.pg_proc
     WHERE pronamespace = 'public'::pg_catalog.regnamespace AND proname = 'search_talents';
    IF v_cnt <> 1 THEN
        RAISE EXCEPTION 'CH-009.6.6.1 preflight: expected exactly one search_talents overload, found %', v_cnt;
    END IF;

    -- Capture invariants for post-migration assertions (transaction-local).
    PERFORM pg_catalog.set_config('ch00966.search_md5',
        (SELECT pg_catalog.md5(pg_catalog.pg_get_functiondef(p.oid)) FROM pg_catalog.pg_proc p
          WHERE p.pronamespace = 'public'::pg_catalog.regnamespace AND p.proname = 'search_talents'), true);
    PERFORM pg_catalog.set_config('ch00966.profiles_acl',
        (SELECT COALESCE(c.relacl::text, '') FROM pg_catalog.pg_class c WHERE c.oid = 'public.profiles'::pg_catalog.regclass), true);
    PERFORM pg_catalog.set_config('ch00966.profiles_policies',
        (SELECT COALESCE(pg_catalog.string_agg(pol.polname || ':' || pol.polcmd::text || ':' ||
                COALESCE(pg_catalog.pg_get_expr(pol.polqual, pol.polrelid), '') || ':' ||
                COALESCE(pg_catalog.pg_get_expr(pol.polwithcheck, pol.polrelid), ''), '|' ORDER BY pol.polname), '')
           FROM pg_catalog.pg_policy pol WHERE pol.polrelid = 'public.profiles'::pg_catalog.regclass), true);
    PERFORM pg_catalog.set_config('ch00966.role_trigger',
        (SELECT COALESCE(pg_catalog.pg_get_triggerdef(t.oid), '') FROM pg_catalog.pg_trigger t
          WHERE t.tgrelid = 'public.profiles'::pg_catalog.regclass AND t.tgname = 'protect_profile_role_trigger'), true);
    PERFORM pg_catalog.set_config('ch00966.system_trigger',
        (SELECT COALESCE(pg_catalog.pg_get_triggerdef(t.oid), '') FROM pg_catalog.pg_trigger t
          WHERE t.tgrelid = 'public.profiles'::pg_catalog.regclass AND t.tgname = 'protect_profile_system_fields_trigger'), true);
    PERFORM pg_catalog.set_config('ch00966.profile_cols',
        (SELECT pg_catalog.count(*)::text FROM pg_catalog.pg_attribute a
          WHERE a.attrelid = 'public.profiles'::pg_catalog.regclass AND a.attnum > 0 AND NOT a.attisdropped), true);
    PERFORM pg_catalog.set_config('ch00966.public_relations',
        (SELECT pg_catalog.count(*)::text FROM pg_catalog.pg_class c
          WHERE c.relnamespace = 'public'::pg_catalog.regnamespace AND c.relkind IN ('r','p','v','m')), true);
    SELECT COALESCE(pg_catalog.string_agg(s || '=' || n, ',' ORDER BY s), '') INTO v_dist
      FROM (SELECT COALESCE(verification_status, '<null>') AS s, pg_catalog.count(*) AS n
              FROM public.profiles GROUP BY 1) q;
    PERFORM pg_catalog.set_config('ch00966.verification_dist', v_dist, true);
END
$preflight$;

-- ---------------------------------------------------------------------------
-- 2. Narrow extension of the system-field protection trigger function.
--    Signature, language, SECURITY INVOKER, search_path and ACL are unchanged
--    (CREATE OR REPLACE preserves owner and privileges).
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

    IF TG_OP = 'UPDATE' THEN
        -- rating, credits and submitted: never changeable by clients.
        IF NEW.rating IS DISTINCT FROM OLD.rating
           OR NEW.credits IS DISTINCT FROM OLD.credits
           OR NEW.submitted IS DISTINCT FROM OLD.submitted
        THEN
            RAISE EXCEPTION
                'System-managed profile fields cannot be modified by the client'
                USING ERRCODE = '42501';
        END IF;

        -- verification_status: changeable ONLY through the bound admin
        -- verification path; fail closed on FALSE and NULL alike.
        IF NEW.verification_status IS DISTINCT FROM OLD.verification_status THEN
            IF (
                -- (1) executing inside a postgres-owned SECURITY DEFINER
                --     function; client sessions are authenticated/anon.
                current_user = 'postgres'
                -- (2) on behalf of a real, authenticated administrator.
                AND auth.uid() IS NOT NULL
                AND (public.is_admin() IS TRUE)
                -- (3) only the two supported statuses, same talent row, never self.
                AND NEW.verification_status IS NOT NULL
                AND NEW.verification_status IN ('verified', 'unverified')
                AND OLD.id IS NOT NULL
                AND NEW.id IS NOT NULL
                AND NEW.id = OLD.id
                AND OLD.role IS NOT NULL
                AND OLD.role = 'talent'
                AND OLD.auth_id IS NOT NULL
                AND OLD.auth_id <> auth.uid()
                -- (4) single-statement binding token set by the verification path.
                AND pg_catalog.pg_trigger_depth() = 1
                AND pg_catalog.current_setting('app.verification_rpc', true) IS NOT NULL
                AND pg_catalog.current_setting('app.verification_rpc', true)
                    = (OLD.id::text || ':' || NEW.verification_status)
            ) IS NOT TRUE THEN
                RAISE EXCEPTION
                    'System-managed profile fields cannot be modified by the client'
                    USING ERRCODE = '42501';
            END IF;
        END IF;
    END IF;

    RETURN NEW;
END;
$function$;

-- ---------------------------------------------------------------------------
-- 3. The verification RPC
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.set_talent_verification_status(
    p_profile_id uuid,
    p_status     text
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
    v_caller   uuid := auth.uid();
    v_target   record;
    v_missing  text[] := ARRAY[]::text[];
BEGIN
    -- Authentication and authorization.
    IF v_caller IS NULL THEN
        RAISE EXCEPTION 'Authentication required' USING ERRCODE = '28000';
    END IF;
    IF public.is_admin() IS NOT TRUE THEN
        RAISE EXCEPTION 'Administrator privileges required' USING ERRCODE = '42501';
    END IF;

    -- Input validation (exact, case-sensitive values only).
    IF p_profile_id IS NULL THEN
        RAISE EXCEPTION 'Profile id is required' USING ERRCODE = '22023';
    END IF;
    IF p_status IS NULL OR p_status NOT IN ('verified', 'unverified') THEN
        RAISE EXCEPTION 'Unsupported verification status' USING ERRCODE = '22023';
    END IF;

    -- Lock the target row: serializes concurrent verification changes and
    -- blocks concurrent media/private-info inserts (FK key-share locks).
    SELECT p.id, p.auth_id, p.role, p.verification_status,
           p.first_name, p.last_name, p.birth_date, p.gender, p.city
      INTO v_target
      FROM public.profiles p
     WHERE p.id = p_profile_id
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Talent profile not found' USING ERRCODE = 'P0002';
    END IF;

    IF v_target.auth_id IS NOT DISTINCT FROM v_caller THEN
        RAISE EXCEPTION 'Administrators cannot change their own verification status'
            USING ERRCODE = '42501';
    END IF;

    IF v_target.role IS DISTINCT FROM 'talent' THEN
        RAISE EXCEPTION 'Target profile is not a talent profile' USING ERRCODE = '22023';
    END IF;

    -- Repeated request: nothing to change.
    IF v_target.verification_status IS NOT DISTINCT FROM p_status THEN
        RETURN pg_catalog.jsonb_build_object(
            'profile_id', v_target.id,
            'verification_status', p_status,
            'changed', false);
    END IF;

    -- Eligibility (identical to the deployed CH-009.6.4.2 predicate).
    -- Required only for verification; revocation is always allowed.
    IF p_status = 'verified' THEN
        IF NULLIF(pg_catalog.btrim(v_target.first_name), '') IS NULL THEN
            v_missing := pg_catalog.array_append(v_missing, 'first_name');
        END IF;
        IF NULLIF(pg_catalog.btrim(v_target.last_name), '') IS NULL THEN
            v_missing := pg_catalog.array_append(v_missing, 'last_name');
        END IF;
        IF v_target.birth_date IS NULL THEN
            v_missing := pg_catalog.array_append(v_missing, 'birth_date');
        END IF;
        IF NULLIF(pg_catalog.btrim(v_target.gender), '') IS NULL THEN
            v_missing := pg_catalog.array_append(v_missing, 'gender');
        END IF;
        IF NULLIF(pg_catalog.btrim(v_target.city), '') IS NULL THEN
            v_missing := pg_catalog.array_append(v_missing, 'city');
        END IF;
        IF NOT EXISTS (
            SELECT 1
              FROM public.profile_private_info ppi
             WHERE ppi.auth_id = v_target.auth_id
               AND NULLIF(pg_catalog.btrim(ppi.phone), '') IS NOT NULL
        ) THEN
            v_missing := pg_catalog.array_append(v_missing, 'private_phone');
        END IF;
        IF NOT EXISTS (
            SELECT 1
              FROM public.media m
             WHERE m.profile_id = v_target.id
               AND m.type = 'image'
               AND m.media_context = 'profile'
               AND m.status = 'ready'
               AND m.deleted_at IS NULL
        ) THEN
            v_missing := pg_catalog.array_append(v_missing, 'profile_photo');
        END IF;

        IF pg_catalog.cardinality(v_missing) > 0 THEN
            RAISE EXCEPTION 'Talent does not meet casting eligibility requirements'
                USING ERRCODE = '23514',
                      DETAIL  = 'Missing: ' || pg_catalog.array_to_string(v_missing, ', ');
        END IF;
    END IF;

    -- Single bound UPDATE; the trigger validates this token (see header).
    PERFORM pg_catalog.set_config('app.verification_rpc',
                                  v_target.id::text || ':' || p_status, true);
    UPDATE public.profiles
       SET verification_status = p_status
     WHERE id = v_target.id;
    PERFORM pg_catalog.set_config('app.verification_rpc', '', true);

    RETURN pg_catalog.jsonb_build_object(
        'profile_id', v_target.id,
        'verification_status', p_status,
        'changed', true);
END;
$function$;

ALTER FUNCTION public.set_talent_verification_status(uuid, text) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.set_talent_verification_status(uuid, text)
    FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.set_talent_verification_status(uuid, text)
    TO authenticated;

COMMENT ON FUNCTION public.set_talent_verification_status(uuid, text) IS
    'CH-009.6.6.1: admin-only manual talent verification. SECURITY DEFINER (owner postgres), fixed empty search_path. Authorizes via public.is_admin(); verification requires full casting eligibility; revocation always allowed.';

-- ---------------------------------------------------------------------------
-- 4. Post-migration assertions
-- ---------------------------------------------------------------------------
DO $postcheck$
DECLARE
    v_proc   pg_catalog.pg_proc%ROWTYPE;
    v_grants text[];
    v_dist   text;
BEGIN
    -- RPC properties.
    SELECT * INTO v_proc FROM pg_catalog.pg_proc
     WHERE oid = pg_catalog.to_regprocedure('public.set_talent_verification_status(uuid,text)');
    IF NOT FOUND THEN
        RAISE EXCEPTION 'CH-009.6.6.1 postcheck: RPC missing';
    END IF;
    IF NOT v_proc.prosecdef
       OR pg_catalog.pg_get_userbyid(v_proc.proowner) <> 'postgres'
       OR v_proc.provolatile <> 'v'
       OR v_proc.proconfig IS DISTINCT FROM ARRAY['search_path=""']::text[]
       OR v_proc.prorettype <> 'pg_catalog.jsonb'::pg_catalog.regtype THEN
        RAISE EXCEPTION 'CH-009.6.6.1 postcheck: RPC attributes incorrect';
    END IF;

    -- RPC privileges: exactly owner + authenticated; nothing for PUBLIC/anon/service_role.
    SELECT pg_catalog.array_agg(g ORDER BY g COLLATE "C")
      INTO v_grants
      FROM (
          SELECT DISTINCT
                 (CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE pg_catalog.pg_get_userbyid(a.grantee)::text END)::text AS g
            FROM pg_catalog.aclexplode(v_proc.proacl) a
           WHERE a.privilege_type = 'EXECUTE'
      ) grantees;
    IF v_grants IS DISTINCT FROM ARRAY['authenticated', 'postgres']::text[] THEN
        RAISE EXCEPTION 'CH-009.6.6.1 postcheck: unexpected RPC EXECUTE grantees: %', v_grants;
    END IF;

    -- Trigger function: still SECURITY INVOKER, empty search_path, owner/ACL intact,
    -- exact expected CH-009.6.6.1 LF-normalized pg_get_functiondef MD5, and zero
    -- occurrences of set_talent_verification_status in prosrc (cannot self-block recovery).
    SELECT * INTO v_proc FROM pg_catalog.pg_proc
     WHERE oid = pg_catalog.to_regprocedure('public.protect_profile_system_fields()');
    IF v_proc.prosecdef
       OR v_proc.proconfig IS DISTINCT FROM ARRAY['search_path=""']::text[]
       OR pg_catalog.pg_get_userbyid(v_proc.proowner) <> 'postgres'
       OR pg_catalog.md5(pg_catalog.replace(pg_catalog.pg_get_functiondef(v_proc.oid), E'\r', ''))
          IS DISTINCT FROM '3a2261ab0cf24bcf594e87d5f134a763'
       OR v_proc.prosrc LIKE '%set_talent_verification_status%' THEN
        RAISE EXCEPTION 'CH-009.6.6.1 postcheck: protect_profile_system_fields() incorrect';
    END IF;

    -- Unrelated objects unchanged.
    IF pg_catalog.current_setting('ch00966.search_md5') IS DISTINCT FROM
       (SELECT pg_catalog.md5(pg_catalog.pg_get_functiondef(p.oid)) FROM pg_catalog.pg_proc p
         WHERE p.pronamespace = 'public'::pg_catalog.regnamespace AND p.proname = 'search_talents') THEN
        RAISE EXCEPTION 'CH-009.6.6.1 postcheck: search_talents changed';
    END IF;
    IF pg_catalog.current_setting('ch00966.profiles_acl') IS DISTINCT FROM
       (SELECT COALESCE(c.relacl::text, '') FROM pg_catalog.pg_class c WHERE c.oid = 'public.profiles'::pg_catalog.regclass) THEN
        RAISE EXCEPTION 'CH-009.6.6.1 postcheck: public.profiles privileges changed';
    END IF;
    IF pg_catalog.current_setting('ch00966.profiles_policies') IS DISTINCT FROM
       (SELECT COALESCE(pg_catalog.string_agg(pol.polname || ':' || pol.polcmd::text || ':' ||
                COALESCE(pg_catalog.pg_get_expr(pol.polqual, pol.polrelid), '') || ':' ||
                COALESCE(pg_catalog.pg_get_expr(pol.polwithcheck, pol.polrelid), ''), '|' ORDER BY pol.polname), '')
          FROM pg_catalog.pg_policy pol WHERE pol.polrelid = 'public.profiles'::pg_catalog.regclass) THEN
        RAISE EXCEPTION 'CH-009.6.6.1 postcheck: profiles RLS policies changed';
    END IF;
    IF pg_catalog.current_setting('ch00966.role_trigger') IS DISTINCT FROM
       (SELECT COALESCE(pg_catalog.pg_get_triggerdef(t.oid), '') FROM pg_catalog.pg_trigger t
         WHERE t.tgrelid = 'public.profiles'::pg_catalog.regclass AND t.tgname = 'protect_profile_role_trigger') THEN
        RAISE EXCEPTION 'CH-009.6.6.1 postcheck: protect_profile_role_trigger changed';
    END IF;
    IF pg_catalog.current_setting('ch00966.system_trigger') IS DISTINCT FROM
       (SELECT COALESCE(pg_catalog.pg_get_triggerdef(t.oid), '') FROM pg_catalog.pg_trigger t
         WHERE t.tgrelid = 'public.profiles'::pg_catalog.regclass AND t.tgname = 'protect_profile_system_fields_trigger')
       OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_trigger t
                       WHERE t.tgrelid = 'public.profiles'::pg_catalog.regclass
                         AND t.tgname = 'protect_profile_system_fields_trigger' AND t.tgenabled = 'O') THEN
        RAISE EXCEPTION 'CH-009.6.6.1 postcheck: protect_profile_system_fields_trigger changed or disabled';
    END IF;
    IF pg_catalog.current_setting('ch00966.profile_cols') IS DISTINCT FROM
       (SELECT pg_catalog.count(*)::text FROM pg_catalog.pg_attribute a
         WHERE a.attrelid = 'public.profiles'::pg_catalog.regclass AND a.attnum > 0 AND NOT a.attisdropped) THEN
        RAISE EXCEPTION 'CH-009.6.6.1 postcheck: profiles columns changed';
    END IF;
    IF pg_catalog.current_setting('ch00966.public_relations') IS DISTINCT FROM
       (SELECT pg_catalog.count(*)::text FROM pg_catalog.pg_class c
         WHERE c.relnamespace = 'public'::pg_catalog.regnamespace AND c.relkind IN ('r','p','v','m')) THEN
        RAISE EXCEPTION 'CH-009.6.6.1 postcheck: public relation count changed';
    END IF;

    -- No existing record's verification status was altered.
    SELECT COALESCE(pg_catalog.string_agg(s || '=' || n, ',' ORDER BY s), '') INTO v_dist
      FROM (SELECT COALESCE(verification_status, '<null>') AS s, pg_catalog.count(*) AS n
              FROM public.profiles GROUP BY 1) q;
    IF v_dist IS DISTINCT FROM pg_catalog.current_setting('ch00966.verification_dist') THEN
        RAISE EXCEPTION 'CH-009.6.6.1 postcheck: verification status distribution changed';
    END IF;
END
$postcheck$;

-- <<< MIGRATION BODY END

-- Make the new RPC visible to PostgREST immediately.
NOTIFY pgrst, 'reload schema';

COMMIT;
