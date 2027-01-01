-- =============================================================================
-- CH-009.6.6.1  Transactional DRY RUN — Manual Talent Verification
--
-- Run manually in the Supabase SQL Editor (role: postgres).
-- The whole script is ONE transaction that ends with ROLLBACK (never COMMIT):
--   * the migration body is reproduced VERBATIM from
--     supabase/migrations/20261229_add_manual_talent_verification.sql
--     (only BEGIN / COMMIT / NOTIFY are omitted);
--   * synthetic fixtures (auth.users + generated profiles/media/private info,
--     all @example.invalid) are created inside the transaction and discarded;
--   * no real talent record is modified; no personal data is selected or output.
--
-- RESULT: ONE row, ONE jsonb document: { summary, results[] }.
--   Each result has a category:
--     METADATA               catalog assertions on the migrated objects
--     RPC_EXECUTION          the real RPC executed under a SIMULATED session
--     DIRECT_DML             direct UPDATEs under a SIMULATED session
--     SYNTHETIC_PREDICATE    the eligibility predicate evaluated on fixtures
--     NOT_EXECUTED           scenarios this script CANNOT exercise (never PASS)
--
-- "Simulated session" = SET LOCAL ROLE authenticated|anon|service_role|postgres
-- plus request.jwt.claims / request.jwt.claim.sub set to a fixture auth id, so
-- auth.uid() and public.is_admin() behave exactly as for a PostgREST request.
-- A real browser/JWT admin session is NOT exercised here (see NOT_EXECUTED).
-- PASS/FAIL is computed from actual observed results; nothing is hardcoded.
-- =============================================================================

BEGIN;

-- Result store and pre-migration baselines (aggregates only, no personal data).
CREATE TEMP TABLE tv_results (
    id       serial PRIMARY KEY,
    section  text,
    category text,
    test     text,
    outcome  text,
    detail   text
);

CREATE TEMP TABLE tv_baseline AS
SELECT
    (SELECT pg_catalog.md5(pg_catalog.pg_get_functiondef(p.oid))
       FROM pg_catalog.pg_proc p
      WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'search_talents') AS search_md5,
    (SELECT count(*) FROM pg_catalog.pg_proc p
      WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'search_talents') AS search_cnt,
    (SELECT count(*) FROM pg_catalog.pg_attribute a
      WHERE a.attrelid = 'public.profiles'::regclass AND a.attnum > 0 AND NOT a.attisdropped) AS profile_cols,
    (SELECT COALESCE(c.relacl::text, '') FROM pg_catalog.pg_class c
      WHERE c.oid = 'public.profiles'::regclass) AS profiles_acl;

CREATE TEMP TABLE tv_base_profiles AS
SELECT id, verification_status FROM public.profiles;
-- >>> MIGRATION BODY (verbatim from 20261229_add_manual_talent_verification.sql)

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


-- <<< end of migration body (reproduced verbatim)

-- ===========================================================================
-- Test helpers (pg_temp only; discarded with the transaction)
-- ===========================================================================
CREATE FUNCTION pg_temp.tv_rec(p_section text, p_category text, p_test text, p_ok boolean, p_detail text)
RETURNS void LANGUAGE sql AS $f$
    INSERT INTO tv_results(section, category, test, outcome, detail)
    VALUES (p_section, p_category, p_test,
            CASE WHEN p_ok IS TRUE THEN 'PASS' ELSE 'FAIL' END,
            left(COALESCE(p_detail, '<null>'), 300));
$f$;

-- Execute the exact recovery dependency scan BEFORE creating pg_temp.tv_rpc
-- (whose SQL body references set_talent_verification_status and would otherwise
-- match its own temporary pg_proc entry). No permanent or temporary functions
-- are excluded from the scan.
DO $depcheck$
DECLARE
    v_oid        oid := pg_catalog.to_regprocedure('public.set_talent_verification_status(uuid,text)');
    v_proc_refs  text;
    v_dep_cnt    bigint;
BEGIN
    SELECT pg_catalog.string_agg(p.oid::pg_catalog.regprocedure::text, ', ')
      INTO v_proc_refs
      FROM pg_catalog.pg_proc p
     WHERE v_oid IS NOT NULL
       AND p.oid <> v_oid
       AND p.prosrc LIKE '%set_talent_verification_status%';

    SELECT pg_catalog.count(*)
      INTO v_dep_cnt
      FROM pg_catalog.pg_depend d
     WHERE v_oid IS NOT NULL
       AND d.refobjid = v_oid
       AND d.deptype IN ('n', 'a')
       AND d.objid <> v_oid;

    PERFORM pg_temp.tv_rec(
        'A',
        'METADATA',
        'Recovery dependency scan finds zero functions referencing set_talent_verification_status',
        v_oid IS NOT NULL AND v_proc_refs IS NULL AND v_dep_cnt = 0,
        'proc_refs=' || COALESCE(v_proc_refs, 'none') || '; depend_refs=' || COALESCE(v_dep_cnt::text, '<null>')
    );
END
$depcheck$;

CREATE FUNCTION pg_temp.tv_run(p_role text, p_sub uuid, p_sql text,
                               p_pre text DEFAULT NULL, p_into boolean DEFAULT true)
RETURNS text LANGUAGE plpgsql AS $f$
DECLARE
    v_res text;
    v_n   bigint;
    v_det text;
BEGIN
    PERFORM set_config('request.jwt.claims',
        CASE WHEN p_sub IS NULL THEN '{}'
             ELSE json_build_object('sub', p_sub, 'role', 'authenticated')::text END, true);
    PERFORM set_config('request.jwt.claim.sub', COALESCE(p_sub::text, ''), true);
    EXECUTE format('SET LOCAL ROLE %I', p_role);
    BEGIN
        IF p_pre IS NOT NULL THEN EXECUTE p_pre; END IF;
        IF p_into THEN
            EXECUTE p_sql INTO v_res;
            v_res := 'OK|' || COALESCE(v_res, '<null>');
        ELSE
            EXECUTE p_sql;
            GET DIAGNOSTICS v_n = ROW_COUNT;
            v_res := 'OK|rows=' || v_n;
        END IF;
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_det = PG_EXCEPTION_DETAIL;
        v_res := 'ERR|' || SQLSTATE || '|' || SQLERRM || '|' || COALESCE(v_det, '');
    END;
    RESET ROLE;
    PERFORM set_config('app.verification_rpc', '', true);
    PERFORM set_config('request.jwt.claims', '', true);
    PERFORM set_config('request.jwt.claim.sub', '', true);
    RETURN v_res;
END
$f$;

CREATE TEMP TABLE tv_fx (code text PRIMARY KEY, n integer, auth_id uuid, profile_id uuid);

CREATE FUNCTION pg_temp.tv_id(p_code text)   RETURNS uuid LANGUAGE sql STABLE AS $f$ SELECT profile_id FROM tv_fx WHERE code = p_code $f$;
CREATE FUNCTION pg_temp.tv_auth(p_code text) RETURNS uuid LANGUAGE sql STABLE AS $f$ SELECT auth_id    FROM tv_fx WHERE code = p_code $f$;
CREATE FUNCTION pg_temp.tv_st(p_code text)   RETURNS text LANGUAGE sql STABLE AS $f$
    SELECT COALESCE(p.verification_status, '<null>') FROM public.profiles p WHERE p.id = pg_temp.tv_id(p_code) $f$;

CREATE FUNCTION pg_temp.tv_rpc(p_role text, p_caller uuid, p_target uuid, p_status text)
RETURNS text LANGUAGE sql AS $f$
    SELECT pg_temp.tv_run(p_role, p_caller,
        format('SELECT public.set_talent_verification_status(%L::uuid, %L::text)::text', p_target, p_status));
$f$;

-- Independent copy of the deployed CH-009.6.4.2 eligibility predicate.
CREATE FUNCTION pg_temp.tv_pred(p_code text) RETURNS boolean LANGUAGE sql STABLE AS $f$
    SELECT (
        NULLIF(btrim(p.first_name), '') IS NOT NULL
        AND NULLIF(btrim(p.last_name), '') IS NOT NULL
        AND p.birth_date IS NOT NULL
        AND NULLIF(btrim(p.gender), '') IS NOT NULL
        AND NULLIF(btrim(p.city), '') IS NOT NULL
        AND EXISTS (SELECT 1 FROM public.profile_private_info ppi
                     WHERE ppi.auth_id = p.auth_id AND NULLIF(btrim(ppi.phone), '') IS NOT NULL)
        AND EXISTS (SELECT 1 FROM public.media m
                     WHERE m.profile_id = p.id AND m.type = 'image' AND m.media_context = 'profile'
                       AND m.status = 'ready' AND m.deleted_at IS NULL)
    )
    FROM public.profiles p WHERE p.id = pg_temp.tv_id(p_code);
$f$;

CREATE FUNCTION pg_temp.tv_snap(p_code text) RETURNS text LANGUAGE sql STABLE AS $f$
    SELECT md5((to_jsonb(p) - 'verification_status')::text
        || (SELECT count(*) FROM public.media m WHERE m.profile_id = p.id)::text
        || (SELECT count(*) FROM public.profile_private_info i WHERE i.auth_id = p.auth_id)::text)
    FROM public.profiles p WHERE p.id = pg_temp.tv_id(p_code);
$f$;

-- ===========================================================================
-- Synthetic fixtures (rolled back). Created as postgres with no JWT claims.
-- ===========================================================================
SELECT set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);

INSERT INTO tv_fx (code, n)
SELECT c, row_number() OVER ()
FROM unnest(ARRAY['ADMIN','ADMIN2','NULL_ROLE','OK','NO_FIRST','NO_LAST','NO_BIRTH','NO_GENDER','NO_CITY',
                  'NO_PHONE','BLANK_PHONE','NO_PHOTO','VIDEO_ONLY','VEHICLE_ONLY','DELETED',
                  'NOT_READY','INCOMPLETE_VERIFIED']) AS c;

UPDATE tv_fx SET auth_id = ('a0966000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid;

INSERT INTO auth.users (id, aud, role, email, raw_user_meta_data)
SELECT auth_id, 'authenticated', 'authenticated',
       'ch00966-' || lower(code) || '@example.invalid', '{}'::jsonb
FROM tv_fx;

UPDATE tv_fx f SET profile_id = p.id FROM public.profiles p WHERE p.auth_id = f.auth_id;

DO $fx$
BEGIN
    IF (SELECT count(*) FROM tv_fx WHERE profile_id IS NOT NULL) <> 17 THEN
        RAISE EXCEPTION 'Fixture error: handle_new_user did not create all synthetic profiles';
    END IF;
END
$fx$;

CREATE TEMP TABLE tv_spec (
    code text PRIMARY KEY, role text, first_name text, last_name text, birth_date date,
    gender text, city text, phone text, media text
);
INSERT INTO tv_spec VALUES
 ('ADMIN',               'admin',  'Synth', 'Admin',  '1980-01-01', 'F', 'Synthville', '+10000000001', 'image_ready'),
 ('ADMIN2',              'admin',  'Synth', 'Admin2', '1980-01-01', 'F', 'Synthville', '+10000000002', 'image_ready'),
 ('NULL_ROLE',           NULL,     'Synth', 'NoRole', '1990-01-01', 'F', 'Synthville', '+10000000017', 'image_ready'),
 ('OK',                  'talent', 'Synth', 'Ok',     '1990-01-01', 'F', 'Synthville', '+10000000003', 'image_ready'),
 ('NO_FIRST',            'talent', '   ',   'Nf',     '1990-01-01', 'F', 'Synthville', '+10000000004', 'image_ready'),
 ('NO_LAST',             'talent', 'Synth', NULL,     '1990-01-01', 'F', 'Synthville', '+10000000005', 'image_ready'),
 ('NO_BIRTH',            'talent', 'Synth', 'Nb',     NULL,         'F', 'Synthville', '+10000000006', 'image_ready'),
 ('NO_GENDER',           'talent', 'Synth', 'Ng',     '1990-01-01', '',  'Synthville', '+10000000007', 'image_ready'),
 ('NO_CITY',             'talent', 'Synth', 'Nc',     '1990-01-01', 'F', NULL,         '+10000000008', 'image_ready'),
 ('NO_PHONE',            'talent', 'Synth', 'Np',     '1990-01-01', 'F', 'Synthville', NULL,           'image_ready'),
 ('BLANK_PHONE',         'talent', 'Synth', 'Bp',     '1990-01-01', 'F', 'Synthville', '   ',          'image_ready'),
 ('NO_PHOTO',            'talent', 'Synth', 'Nph',    '1990-01-01', 'F', 'Synthville', '+10000000011', NULL),
 ('VIDEO_ONLY',          'talent', 'Synth', 'Vo',     '1990-01-01', 'F', 'Synthville', '+10000000012', 'video_ready'),
 ('VEHICLE_ONLY',        'talent', 'Synth', 'Veh',    '1990-01-01', 'F', 'Synthville', '+10000000013', 'vehicle_image_ready'),
 ('DELETED',             'talent', 'Synth', 'Del',    '1990-01-01', 'F', 'Synthville', '+10000000014', 'image_deleted'),
 ('NOT_READY',           'talent', 'Synth', 'Nr',     '1990-01-01', 'F', 'Synthville', '+10000000015', 'image_processing'),
 ('INCOMPLETE_VERIFIED', 'talent', NULL,    NULL,     NULL,         NULL, NULL,        NULL,           NULL);

UPDATE public.profiles p
   SET role = s.role, first_name = s.first_name, last_name = s.last_name,
       birth_date = s.birth_date, gender = s.gender, city = s.city
  FROM tv_spec s JOIN tv_fx f ON f.code = s.code
 WHERE p.id = f.profile_id;

INSERT INTO public.profile_private_info (auth_id, phone)
SELECT f.auth_id, s.phone FROM tv_spec s JOIN tv_fx f ON f.code = s.code WHERE s.phone IS NOT NULL;

INSERT INTO public.media (profile_id, storage_path, type, status, media_context, deleted_at)
SELECT f.profile_id, 'ch00966-synthetic/' || f.code, k.type, k.status, k.ctx, k.del
FROM tv_spec s
JOIN tv_fx f ON f.code = s.code
JOIN (VALUES
    ('image_ready',         'image', 'ready',      'profile', NULL::timestamptz),
    ('video_ready',         'video', 'ready',      'profile', NULL::timestamptz),
    ('vehicle_image_ready', 'image', 'ready',      'vehicle', NULL::timestamptz),
    ('image_deleted',       'image', 'ready',      'profile', now()),
    ('image_processing',    'image', 'processing', 'profile', NULL::timestamptz)
) AS k(kind, type, status, ctx, del) ON k.kind = s.media;

-- Protected-field fixture values (set as postgres with no JWT: trusted path).
UPDATE public.profiles SET rating = 4.5, credits = 7, submitted = 3 WHERE id = pg_temp.tv_id('OK');
-- Populate image_url on NO_PHOTO to prove image_url is NEVER accepted as a substitute for public.media.
UPDATE public.profiles SET image_url = 'https://example.invalid/not-in-media-table.jpg' WHERE id = pg_temp.tv_id('NO_PHOTO');
UPDATE public.profiles SET verification_status = 'verified' WHERE id = pg_temp.tv_id('INCOMPLETE_VERIFIED');

-- ===========================================================================
-- Tests
-- ===========================================================================
DO $tests$
DECLARE
    v        text;
    v_snap0  text;
    v_snap1  text;
    r        jsonb;
    c        text;
    v_oid    oid;
    v_expect text;
    v_acl    text[];
    v_bad    integer;
    v_set    text;
BEGIN
    -- ---------------------------------------------------------------- METADATA
    v_oid := to_regprocedure('public.set_talent_verification_status(uuid,text)');
    PERFORM pg_temp.tv_rec('A','METADATA','RPC exists with signature (uuid,text) returning jsonb',
        v_oid IS NOT NULL AND (SELECT prorettype FROM pg_proc WHERE oid = v_oid) = 'jsonb'::regtype, v_oid::text);
    PERFORM pg_temp.tv_rec('A','METADATA','RPC owner postgres, SECURITY DEFINER, VOLATILE, search_path empty',
        (SELECT pg_get_userbyid(proowner) = 'postgres' AND prosecdef AND provolatile = 'v'
                AND proconfig = ARRAY['search_path=""']::text[] FROM pg_proc WHERE oid = v_oid), NULL);
    PERFORM pg_temp.tv_rec('A','METADATA','RPC EXECUTE: authenticated yes; anon/service_role/PUBLIC no',
        has_function_privilege('authenticated', v_oid, 'EXECUTE')
        AND NOT has_function_privilege('anon', v_oid, 'EXECUTE')
        AND NOT has_function_privilege('service_role', v_oid, 'EXECUTE')
        AND NOT EXISTS (SELECT 1 FROM pg_proc p, aclexplode(p.proacl) a WHERE p.oid = v_oid AND a.grantee = 0),
        (SELECT proacl::text FROM pg_proc WHERE oid = v_oid));
    SELECT array_agg((CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE pg_get_userbyid(a.grantee)::text END)::text
                     ORDER BY (CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE pg_get_userbyid(a.grantee)::text END)::text COLLATE "C")
      INTO v_acl
      FROM pg_proc p, aclexplode(p.proacl) a
     WHERE p.oid = 'public.protect_profile_system_fields()'::regprocedure AND a.privilege_type = 'EXECUTE';
    PERFORM pg_temp.tv_rec('A','METADATA','Trigger function ACL/owner/security/search_path and exact LF MD5 preserved',
        v_acl = ARRAY['PUBLIC','anon','authenticated','postgres','service_role']::text[]
        AND (SELECT pg_get_userbyid(proowner) = 'postgres' AND NOT prosecdef AND proconfig = ARRAY['search_path=""']::text[]
                    AND md5(replace(pg_get_functiondef(oid), E'\r', '')) = '3a2261ab0cf24bcf594e87d5f134a763'
               FROM pg_proc WHERE oid = 'public.protect_profile_system_fields()'::regprocedure), v_acl::text);
    PERFORM pg_temp.tv_rec('A','METADATA','profiles has exactly the two expected enabled triggers',
        (SELECT count(*) = 2 AND bool_and(tgenabled = 'O')
                AND bool_and(tgname IN ('protect_profile_role_trigger','protect_profile_system_fields_trigger'))
           FROM pg_trigger WHERE tgrelid = 'public.profiles'::regclass AND NOT tgisinternal), NULL);
    PERFORM pg_temp.tv_rec('A','METADATA','profiles RLS enabled; exactly the 4 original policies; no admin UPDATE policy',
        (SELECT c.relrowsecurity AND NOT c.relforcerowsecurity FROM pg_class c WHERE c.oid = 'public.profiles'::regclass)
        AND (SELECT array_agg(polname::text ORDER BY polname::text COLLATE "C") FROM pg_policy
              WHERE polrelid = 'public.profiles'::regclass)
            = ARRAY['profiles_insert_auth','profiles_select_admin','profiles_select_own','profiles_update_auth']::text[], NULL);
    PERFORM pg_temp.tv_rec('A','METADATA','profiles table privileges unchanged vs pre-migration baseline',
        (SELECT relacl::text FROM pg_class WHERE oid = 'public.profiles'::regclass) = (SELECT profiles_acl FROM tv_baseline), NULL);
    PERFORM pg_temp.tv_rec('A','METADATA','profiles column count unchanged (no new columns)',
        (SELECT count(*) FROM pg_attribute WHERE attrelid = 'public.profiles'::regclass AND attnum > 0 AND NOT attisdropped)
        = (SELECT profile_cols FROM tv_baseline), NULL);
    PERFORM pg_temp.tv_rec('A','METADATA','search_talents unchanged (single overload, identical definition MD5)',
        (SELECT count(*) FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname = 'search_talents') = (SELECT search_cnt FROM tv_baseline)
        AND (SELECT md5(pg_get_functiondef(oid)) FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname = 'search_talents')
            = (SELECT search_md5 FROM tv_baseline), NULL);

    -- ------------------------------------------------- SYNTHETIC PREDICATE
    SELECT string_agg(code, ',' ORDER BY code) INTO v_set FROM tv_fx WHERE pg_temp.tv_pred(code);
    PERFORM pg_temp.tv_rec('C','SYNTHETIC_PREDICATE',
        'Predicate true exactly for fully eligible fixtures (ADMIN, ADMIN2, NULL_ROLE, OK)',
        v_set = 'ADMIN,ADMIN2,NULL_ROLE,OK', v_set);
    PERFORM pg_temp.tv_rec('C','SYNTHETIC_PREDICATE',
        'Predicate false for each single-requirement-missing fixture',
        NOT EXISTS (SELECT 1 FROM tv_fx WHERE code IN ('NO_FIRST','NO_LAST','NO_BIRTH','NO_GENDER','NO_CITY','NO_PHONE',
            'BLANK_PHONE','NO_PHOTO','VIDEO_ONLY','VEHICLE_ONLY','DELETED','NOT_READY','INCOMPLETE_VERIFIED')
            AND pg_temp.tv_pred(code)), NULL);

    -- ------------------------------------------------------- RPC EXECUTION
    -- Authentication / authorization
    v := pg_temp.tv_rpc('anon', NULL, pg_temp.tv_id('OK'), 'verified');
    PERFORM pg_temp.tv_rec('B','RPC_EXECUTION','anon role cannot execute RPC (42501 permission denied)', v LIKE 'ERR|42501|%', v);
    v := pg_temp.tv_rpc('service_role', NULL, pg_temp.tv_id('OK'), 'verified');
    PERFORM pg_temp.tv_rec('B','RPC_EXECUTION','service_role cannot execute RPC (42501 permission denied)', v LIKE 'ERR|42501|%', v);
    v := pg_temp.tv_rpc('authenticated', NULL, pg_temp.tv_id('OK'), 'verified');
    PERFORM pg_temp.tv_rec('B','RPC_EXECUTION','authenticated role without JWT subject rejected (28000)', v LIKE 'ERR|28000|Authentication required%', v);
    v := pg_temp.tv_rpc('authenticated', pg_temp.tv_auth('OK'), pg_temp.tv_id('NO_PHOTO'), 'verified');
    PERFORM pg_temp.tv_rec('B','RPC_EXECUTION','non-admin (talent) caller rejected (42501)', v LIKE 'ERR|42501|Administrator privileges required%', v);
    v := pg_temp.tv_rpc('authenticated', pg_temp.tv_auth('OK'), pg_temp.tv_id('OK'), 'verified');
    PERFORM pg_temp.tv_rec('B','RPC_EXECUTION','talent cannot verify own profile (42501) and status unchanged',
        v LIKE 'ERR|42501|%' AND pg_temp.tv_st('OK') = 'unverified', v);

    -- Input validation (as admin)
    FOREACH v_expect IN ARRAY ARRAY['<NULL>','','VERIFIED','Verified','pending',' verified','verified ','unverified '] LOOP
        v := pg_temp.tv_rpc('authenticated', pg_temp.tv_auth('ADMIN'), pg_temp.tv_id('NO_PHOTO'),
                            CASE WHEN v_expect = '<NULL>' THEN NULL ELSE v_expect END);
        PERFORM pg_temp.tv_rec('B','RPC_EXECUTION','invalid status rejected (22023): [' || v_expect || ']',
            v LIKE 'ERR|22023|Unsupported verification status%' AND pg_temp.tv_st('NO_PHOTO') = 'unverified', v);
    END LOOP;
    v := pg_temp.tv_rpc('authenticated', pg_temp.tv_auth('ADMIN'), NULL, 'verified');
    PERFORM pg_temp.tv_rec('B','RPC_EXECUTION','NULL profile id rejected (22023)', v LIKE 'ERR|22023|Profile id is required%', v);
    v := pg_temp.tv_rpc('authenticated', pg_temp.tv_auth('ADMIN'), 'a0966000-ffff-4000-8000-000000000000'::uuid, 'verified');
    PERFORM pg_temp.tv_rec('B','RPC_EXECUTION','missing target rejected (P0002)', v LIKE 'ERR|P0002|Talent profile not found%', v);
    v := pg_temp.tv_rpc('authenticated', pg_temp.tv_auth('ADMIN'), pg_temp.tv_id('ADMIN2'), 'verified');
    PERFORM pg_temp.tv_rec('B','RPC_EXECUTION','non-talent (admin) target rejected (22023)',
        v LIKE 'ERR|22023|Target profile is not a talent profile%' AND pg_temp.tv_st('ADMIN2') = 'unverified', v);
    v := pg_temp.tv_rpc('authenticated', pg_temp.tv_auth('ADMIN'), pg_temp.tv_id('NULL_ROLE'), 'verified');
    PERFORM pg_temp.tv_rec('B','RPC_EXECUTION','NULL-role target rejected (22023)',
        v LIKE 'ERR|22023|Target profile is not a talent profile%' AND pg_temp.tv_st('NULL_ROLE') = 'unverified', v);
    v := pg_temp.tv_rpc('authenticated', pg_temp.tv_auth('ADMIN'), pg_temp.tv_id('ADMIN'), 'verified');
    PERFORM pg_temp.tv_rec('B','RPC_EXECUTION','self-verification rejected (42501)',
        v LIKE 'ERR|42501|Administrators cannot change their own verification status%' AND pg_temp.tv_st('ADMIN') = 'unverified', v);
    v := pg_temp.tv_rpc('authenticated', pg_temp.tv_auth('ADMIN'), pg_temp.tv_id('ADMIN'), 'unverified');
    PERFORM pg_temp.tv_rec('B','RPC_EXECUTION','self-revocation rejected (42501)',
        v LIKE 'ERR|42501|Administrators cannot change their own verification status%' AND pg_temp.tv_st('ADMIN') = 'unverified', v);

    -- Every mandatory eligibility requirement, independently; RPC outcome must equal the predicate.
    FOREACH c IN ARRAY ARRAY['NO_FIRST','NO_LAST','NO_BIRTH','NO_GENDER','NO_CITY','NO_PHONE','BLANK_PHONE',
                             'NO_PHOTO','VIDEO_ONLY','VEHICLE_ONLY','DELETED','NOT_READY'] LOOP
        v_expect := CASE c
            WHEN 'NO_FIRST' THEN 'first_name' WHEN 'NO_LAST' THEN 'last_name' WHEN 'NO_BIRTH' THEN 'birth_date'
            WHEN 'NO_GENDER' THEN 'gender' WHEN 'NO_CITY' THEN 'city'
            WHEN 'NO_PHONE' THEN 'private_phone' WHEN 'BLANK_PHONE' THEN 'private_phone'
            ELSE 'profile_photo' END;
        v := pg_temp.tv_rpc('authenticated', pg_temp.tv_auth('ADMIN'), pg_temp.tv_id(c), 'verified');
        PERFORM pg_temp.tv_rec('B','RPC_EXECUTION','verification rejected (23514) missing only ' || v_expect || ' [' || c || '] and stays unverified',
            v LIKE 'ERR|23514|Talent does not meet casting eligibility requirements|Missing: ' || v_expect
            AND pg_temp.tv_st(c) = 'unverified' AND NOT pg_temp.tv_pred(c), v);
    END LOOP;

    -- Eligible verification, idempotency, revocation, field preservation
    v_snap0 := pg_temp.tv_snap('OK');
    v := pg_temp.tv_rpc('authenticated', pg_temp.tv_auth('ADMIN'), pg_temp.tv_id('OK'), 'verified');
    PERFORM pg_temp.tv_rec('B','RPC_EXECUTION','eligible talent verified (changed=true) and persisted',
        v LIKE 'OK|%' AND (substr(v, 4)::jsonb ->> 'changed') = 'true' AND pg_temp.tv_st('OK') = 'verified', v);
    r := substr(v, 4)::jsonb;
    PERFORM pg_temp.tv_rec('B','RPC_EXECUTION','RPC returns only profile_id, verification_status, changed',
        (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(r) k) = ARRAY['changed','profile_id','verification_status']::text[], r::text);
    v := pg_temp.tv_rpc('authenticated', pg_temp.tv_auth('ADMIN'), pg_temp.tv_id('OK'), 'verified');
    PERFORM pg_temp.tv_rec('B','RPC_EXECUTION','repeated verification is a safe no-op (changed=false)',
        v LIKE 'OK|%' AND (substr(v, 4)::jsonb ->> 'changed') = 'false' AND pg_temp.tv_st('OK') = 'verified', v);
    v := pg_temp.tv_rpc('authenticated', pg_temp.tv_auth('ADMIN'), pg_temp.tv_id('OK'), 'unverified');
    PERFORM pg_temp.tv_rec('B','RPC_EXECUTION','revocation succeeds (changed=true)',
        v LIKE 'OK|%' AND (substr(v, 4)::jsonb ->> 'changed') = 'true' AND pg_temp.tv_st('OK') = 'unverified', v);
    v := pg_temp.tv_rpc('authenticated', pg_temp.tv_auth('ADMIN'), pg_temp.tv_id('OK'), 'unverified');
    PERFORM pg_temp.tv_rec('B','RPC_EXECUTION','repeated revocation is a safe no-op (changed=false)',
        v LIKE 'OK|%' AND (substr(v, 4)::jsonb ->> 'changed') = 'false' AND pg_temp.tv_st('OK') = 'unverified', v);
    v := pg_temp.tv_rpc('authenticated', pg_temp.tv_auth('ADMIN'), pg_temp.tv_id('OK'), 'verified');
    v_snap1 := pg_temp.tv_snap('OK');
    PERFORM pg_temp.tv_rec('B','RPC_EXECUTION','re-verification after revocation succeeds',
        v LIKE 'OK|%' AND (substr(v, 4)::jsonb ->> 'changed') = 'true' AND pg_temp.tv_st('OK') = 'verified', v);
    PERFORM pg_temp.tv_rec('B','RPC_EXECUTION','all other profile fields (role, rating, credits, submitted, names, ...) and media/private-info rows unchanged by verify/revoke cycle',
        v_snap0 = v_snap1 AND (SELECT rating = 4.5 AND credits = 7 AND submitted = 3 AND role = 'talent'
                                FROM public.profiles WHERE id = pg_temp.tv_id('OK')), NULL);

    -- Revocation of an incomplete verified profile
    PERFORM pg_temp.tv_rec('B','RPC_EXECUTION','fixture precondition: incomplete profile is currently verified',
        pg_temp.tv_st('INCOMPLETE_VERIFIED') = 'verified' AND NOT pg_temp.tv_pred('INCOMPLETE_VERIFIED'), NULL);
    v := pg_temp.tv_rpc('authenticated', pg_temp.tv_auth('ADMIN'), pg_temp.tv_id('INCOMPLETE_VERIFIED'), 'unverified');
    PERFORM pg_temp.tv_rec('B','RPC_EXECUTION','revocation of an INCOMPLETE verified profile is allowed',
        v LIKE 'OK|%' AND (substr(v, 4)::jsonb ->> 'changed') = 'true' AND pg_temp.tv_st('INCOMPLETE_VERIFIED') = 'unverified', v);
    v := pg_temp.tv_rpc('authenticated', pg_temp.tv_auth('ADMIN'), pg_temp.tv_id('INCOMPLETE_VERIFIED'), 'verified');
    PERFORM pg_temp.tv_rec('B','RPC_EXECUTION','re-verifying the incomplete profile is rejected (23514)',
        v LIKE 'ERR|23514|%' AND pg_temp.tv_st('INCOMPLETE_VERIFIED') = 'unverified', v);

    -- ------------------------------------------------ DIRECT DML (simulated)
    -- Edits / photo deletion must never auto-revoke (OK is currently verified).
    v := pg_temp.tv_run('authenticated', pg_temp.tv_auth('OK'),
        format('UPDATE public.profiles SET first_name = %L WHERE id = %L', 'Edited', pg_temp.tv_id('OK')), NULL, false);
    PERFORM pg_temp.tv_rec('D','DIRECT_DML','talent can still edit own ordinary profile fields; verification NOT reset',
        v = 'OK|rows=1' AND pg_temp.tv_st('OK') = 'verified', v);
    UPDATE public.media SET deleted_at = now(), is_primary = false WHERE profile_id = pg_temp.tv_id('OK');
    PERFORM pg_temp.tv_rec('D','DIRECT_DML','deleting all profile photos does NOT revoke verification',
        pg_temp.tv_st('OK') = 'verified', pg_temp.tv_st('OK'));

    v := pg_temp.tv_run('authenticated', pg_temp.tv_auth('NO_PHOTO'),
        format('UPDATE public.profiles SET verification_status = %L WHERE id = %L', 'verified', pg_temp.tv_id('NO_PHOTO')), NULL, false);
    PERFORM pg_temp.tv_rec('D','DIRECT_DML','talent direct UPDATE of own verification_status blocked (42501)',
        v LIKE 'ERR|42501|%' AND pg_temp.tv_st('NO_PHOTO') = 'unverified', v);
    v := pg_temp.tv_run('authenticated', pg_temp.tv_auth('ADMIN'),
        format('UPDATE public.profiles SET verification_status = %L WHERE id = %L', 'verified', pg_temp.tv_id('NO_PHOTO')), NULL, false);
    PERFORM pg_temp.tv_rec('D','DIRECT_DML','admin direct UPDATE of ANOTHER profile affects 0 rows (no admin UPDATE RLS policy)',
        v = 'OK|rows=0' AND pg_temp.tv_st('NO_PHOTO') = 'unverified', v);
    v := pg_temp.tv_run('authenticated', pg_temp.tv_auth('ADMIN'),
        format('UPDATE public.profiles SET verification_status = %L WHERE id = %L', 'verified', pg_temp.tv_id('ADMIN')), NULL, false);
    PERFORM pg_temp.tv_rec('D','DIRECT_DML','admin direct UPDATE of OWN row verification_status blocked by trigger (42501)',
        v LIKE 'ERR|42501|%' AND pg_temp.tv_st('ADMIN') = 'unverified', v);
    v := pg_temp.tv_run('authenticated', pg_temp.tv_auth('NO_PHOTO'),
        format('UPDATE public.profiles SET verification_status = %L WHERE id = %L', 'verified', pg_temp.tv_id('NO_PHOTO')),
        format('SELECT set_config(''app.verification_rpc'', %L, true)', pg_temp.tv_id('NO_PHOTO')::text || ':verified'), false);
    PERFORM pg_temp.tv_rec('D','DIRECT_DML','client-spoofed app.verification_rpc token does not help a talent (42501)',
        v LIKE 'ERR|42501|%' AND pg_temp.tv_st('NO_PHOTO') = 'unverified', v);
    v := pg_temp.tv_run('authenticated', pg_temp.tv_auth('ADMIN'),
        format('UPDATE public.profiles SET verification_status = %L WHERE id = %L', 'verified', pg_temp.tv_id('ADMIN')),
        format('SELECT set_config(''app.verification_rpc'', %L, true)', pg_temp.tv_id('ADMIN')::text || ':verified'), false);
    PERFORM pg_temp.tv_rec('D','DIRECT_DML','client-spoofed token does not help an admin on own row (42501)',
        v LIKE 'ERR|42501|%' AND pg_temp.tv_st('ADMIN') = 'unverified', v);
    v := pg_temp.tv_run('postgres', pg_temp.tv_auth('ADMIN'),
        format('UPDATE public.profiles SET verification_status = %L WHERE id = %L', 'verified', pg_temp.tv_id('NO_PHOTO')), NULL, false);
    PERFORM pg_temp.tv_rec('D','DIRECT_DML','postgres + admin JWT but NO binding token is blocked (42501)',
        v LIKE 'ERR|42501|%' AND pg_temp.tv_st('NO_PHOTO') = 'unverified', v);
    v := pg_temp.tv_run('postgres', pg_temp.tv_auth('ADMIN'),
        format('UPDATE public.profiles SET verification_status = %L WHERE id = %L', 'verified', pg_temp.tv_id('NO_PHOTO')),
        format('SELECT set_config(''app.verification_rpc'', %L, true)', pg_temp.tv_id('OK')::text || ':verified'), false);
    PERFORM pg_temp.tv_rec('D','DIRECT_DML','postgres + admin JWT with token bound to a DIFFERENT profile is blocked (42501)',
        v LIKE 'ERR|42501|%' AND pg_temp.tv_st('NO_PHOTO') = 'unverified', v);
    v := pg_temp.tv_run('postgres', pg_temp.tv_auth('ADMIN'),
        format('UPDATE public.profiles SET verification_status = %L, rating = 1 WHERE id = %L', 'verified', pg_temp.tv_id('NO_PHOTO')),
        format('SELECT set_config(''app.verification_rpc'', %L, true)', pg_temp.tv_id('NO_PHOTO')::text || ':verified'), false);
    PERFORM pg_temp.tv_rec('D','DIRECT_DML','valid token cannot be combined with a rating change (42501): rating stays protected',
        v LIKE 'ERR|42501|%' AND pg_temp.tv_st('NO_PHOTO') = 'unverified', v);
    v := pg_temp.tv_run('postgres', pg_temp.tv_auth('ADMIN'),
        format('UPDATE public.profiles SET verification_status = %L WHERE id = %L', 'verified', pg_temp.tv_id('ADMIN')),
        format('SELECT set_config(''app.verification_rpc'', %L, true)', pg_temp.tv_id('ADMIN')::text || ':verified'), false);
    PERFORM pg_temp.tv_rec('D','DIRECT_DML','trigger-level self-verification guard blocks postgres + admin JWT + token on own row (42501)',
        v LIKE 'ERR|42501|%' AND pg_temp.tv_st('ADMIN') = 'unverified', v);
    v := pg_temp.tv_run('postgres', pg_temp.tv_auth('ADMIN'),
        format('UPDATE public.profiles SET verification_status = %L WHERE id = %L', 'verified', pg_temp.tv_id('ADMIN2')),
        format('SELECT set_config(''app.verification_rpc'', %L, true)', pg_temp.tv_id('ADMIN2')::text || ':verified'), false);
    PERFORM pg_temp.tv_rec('D','DIRECT_DML','trigger-level talent-only guard blocks postgres + admin JWT + token on non-talent row (42501)',
        v LIKE 'ERR|42501|%' AND pg_temp.tv_st('ADMIN2') = 'unverified', v);
    -- Three-valued NULL-safety regressions (prove NULL never slips past IF ... IS NOT TRUE).
    v := pg_temp.tv_run('authenticated', pg_temp.tv_auth('NO_PHOTO'),
        format('UPDATE public.profiles SET verification_status = NULL WHERE id = %L', pg_temp.tv_id('NO_PHOTO')), NULL, false);
    PERFORM pg_temp.tv_rec('D','DIRECT_DML','NULL-safe trigger: talent setting verification_status = NULL blocked (42501)',
        v LIKE 'ERR|42501|%' AND pg_temp.tv_st('NO_PHOTO') = 'unverified', v);
    v := pg_temp.tv_run('postgres', pg_temp.tv_auth('ADMIN'),
        format('UPDATE public.profiles SET verification_status = NULL WHERE id = %L', pg_temp.tv_id('NO_PHOTO')), NULL, false);
    PERFORM pg_temp.tv_rec('D','DIRECT_DML','NULL-safe trigger: postgres + admin JWT setting verification_status = NULL fails closed (42501)',
        v LIKE 'ERR|42501|%' AND pg_temp.tv_st('NO_PHOTO') = 'unverified', v);
    v := pg_temp.tv_run('postgres', pg_temp.tv_auth('ADMIN'),
        format('UPDATE public.profiles SET verification_status = %L WHERE id = %L', 'verified', pg_temp.tv_id('NULL_ROLE')),
        format('SELECT set_config(''app.verification_rpc'', %L, true)', pg_temp.tv_id('NULL_ROLE')::text || ':verified'), false);
    PERFORM pg_temp.tv_rec('D','DIRECT_DML','NULL-safe trigger: postgres + admin JWT + valid token on NULL-role row fails closed (42501)',
        v LIKE 'ERR|42501|%' AND pg_temp.tv_st('NULL_ROLE') = 'unverified', v);

    FOREACH v_expect IN ARRAY ARRAY['rating = 5','credits = 99','submitted = 9'] LOOP
        v := pg_temp.tv_run('authenticated', pg_temp.tv_auth('NO_PHOTO'),
            format('UPDATE public.profiles SET %s WHERE id = %L', v_expect, pg_temp.tv_id('NO_PHOTO')), NULL, false);
        PERFORM pg_temp.tv_rec('D','DIRECT_DML','talent direct UPDATE blocked (42501): ' || v_expect, v LIKE 'ERR|42501|%', v);
    END LOOP;
    v := pg_temp.tv_run('authenticated', pg_temp.tv_auth('NO_PHOTO'),
        format('UPDATE public.profiles SET role = %L WHERE id = %L', 'admin', pg_temp.tv_id('NO_PHOTO')), NULL, false);
    PERFORM pg_temp.tv_rec('D','DIRECT_DML','talent role escalation blocked (42501)',
        v LIKE 'ERR|42501|%' AND (SELECT role FROM public.profiles WHERE id = pg_temp.tv_id('NO_PHOTO')) = 'talent', v);

    -- Pre-existing trusted paths remain available (unchanged behaviour).
    v := pg_temp.tv_run('service_role', NULL,
        format('UPDATE public.profiles SET verification_status = %L WHERE id = %L', 'verified', pg_temp.tv_id('NO_PHOTO')), NULL, false);
    PERFORM pg_temp.tv_rec('D','DIRECT_DML','existing trusted path preserved: service_role may change verification_status',
        v = 'OK|rows=1' AND pg_temp.tv_st('NO_PHOTO') = 'verified', v);
    v := pg_temp.tv_run('postgres', NULL,
        format('UPDATE public.profiles SET verification_status = %L WHERE id = %L', 'unverified', pg_temp.tv_id('NO_PHOTO')), NULL, false);
    PERFORM pg_temp.tv_rec('D','DIRECT_DML','existing trusted path preserved: postgres without JWT may change verification_status',
        v = 'OK|rows=1' AND pg_temp.tv_st('NO_PHOTO') = 'unverified', v);

    -- Existing records untouched by the whole run (baseline vs. now, non-fixture rows).
    SELECT count(*) INTO v_bad FROM tv_base_profiles b
     LEFT JOIN public.profiles p ON p.id = b.id
     WHERE p.id IS NULL OR p.verification_status IS DISTINCT FROM b.verification_status;
    PERFORM pg_temp.tv_rec('E','METADATA','no pre-existing profile had its verification_status changed',
        v_bad = 0, 'mismatches=' || v_bad);
    PERFORM pg_temp.tv_rec('E','METADATA','search_talents still identical after all tests',
        (SELECT md5(pg_get_functiondef(oid)) FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname = 'search_talents')
        = (SELECT search_md5 FROM tv_baseline), NULL);
END
$tests$;

-- Scenarios this script does NOT execute (never reported as PASS).
INSERT INTO tv_results(section, category, test, outcome, detail) VALUES
 ('N','NOT_EXECUTED','Real PostgREST request with a real admin JWT from the browser',                 'NOT_EXECUTED','needs manual/authenticated browser or API test after deployment'),
 ('N','NOT_EXECUTED','Truly concurrent verification calls from two sessions',                           'NOT_EXECUTED','single-session script cannot create concurrency; row lock FOR UPDATE is by design'),
 ('N','NOT_EXECUTED','Concurrent media status change racing a verification (status update does not lock profiles)', 'NOT_EXECUTED','residual race documented in report'),
 ('N','NOT_EXECUTED','Frontend integration (no React changes in this task)',                             'NOT_EXECUTED','out of scope'),
 ('N','NOT_EXECUTED','Behaviour on the real production data volume / performance',                        'NOT_EXECUTED','fixtures only');

-- Single consolidated result (the SQL Editor shows only the last result set).
SELECT jsonb_pretty(jsonb_build_object(
    'summary', jsonb_build_object(
        'pass',          (SELECT count(*) FROM tv_results WHERE outcome = 'PASS'),
        'fail',          (SELECT count(*) FROM tv_results WHERE outcome = 'FAIL'),
        'not_executed',  (SELECT count(*) FROM tv_results WHERE outcome = 'NOT_EXECUTED'),
        'executed_total',(SELECT count(*) FROM tv_results WHERE outcome IN ('PASS','FAIL')),
        'verdict', CASE
            WHEN (SELECT count(*) FROM tv_results WHERE outcome IN ('PASS','FAIL')) = 0 THEN 'NO TESTS EXECUTED'
            WHEN (SELECT count(*) FROM tv_results WHERE outcome = 'FAIL') = 0 THEN 'ALL EXECUTED TESTS PASSED (see not_executed items)'
            ELSE 'FAILURES PRESENT' END,
        'by_category', (SELECT jsonb_object_agg(category, n) FROM
                         (SELECT category, count(*) AS n FROM tv_results GROUP BY category) q)),
    'results', (SELECT jsonb_agg(jsonb_build_object(
                    'section', section, 'category', category, 'test', test,
                    'outcome', outcome, 'detail', detail) ORDER BY id)
                  FROM tv_results)
)) AS talent_verification_dry_run;

ROLLBACK;
