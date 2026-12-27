-- =============================================================================
-- PRE-MIGRATION RECOVERY CHECKPOINT — CH-009.6.4.2 (Before Casting Search Eligibility)
-- =============================================================================
-- Captured from live Supabase via read-only MCP (supabase-casting-readonly)
-- on 2026-12-26, immediately prior to CH-009.6.4.x search eligibility changes.
--
-- TARGET OBJECTS SNAPSHOT:
--   1) public.search_talents (Function)
--      - OID             : 82834
--      - Overloads       : 1 (exact 38 parameters)
--      - Return Type     : SETOF talent_search_contract
--      - Language        : plpgsql
--      - Volatility      : STABLE (provolatile = 's')
--      - Security        : SECURITY DEFINER (prosecdef = true)
--      - Config          : search_path=public
--      - Owner           : postgres
--      - ACL (proacl)    : {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
--      - EXECUTE Grants  : postgres=true, authenticated=true, service_role=true,
--                          anon=false, PUBLIC=false
--      - Outgoing Deps   : language plpgsql, schema public, type talent_search_contract
--      - Incoming Deps   : NONE (0 dependent objects)
--      - Live pg_get_functiondef MD5 (raw): 062c7e5e21445a61368dc552611cbdca (16186 bytes)
--
--   2) public.talent_search_contract (Contract VIEW — preserved untouched)
--      - OID             : 36253
--      - relkind         : 'v' (regular VIEW)
--      - Columns         : 29 (columns 1..28 original + column 29 total_count bigint)
--      - Owner           : postgres
--      - reloptions      : (null / default)
--      - ACL (relacl)    : {postgres=arwdDxtm/postgres,service_role=arwdDxtm/postgres}
--                          (postgres & service_role: DELETE, INSERT, MAINTAIN,
--                           REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE;
--                           PUBLIC, anon, authenticated: NONE)
--      - Incoming Deps   : public.search_talents (38-arg function) only
--      - Live pg_get_viewdef MD5 (raw): caa86ca8b326e82915b114e9d6cde043
--
--   Captured VIEW definition (for reference only — DO NOT DROP/RECREATE):
--     SELECT id, first_name, last_name, role, age, gender, city, province,
--       union_status, height_ft, height_in, weight_lbs, hair_color, hair_length,
--       eye_color, shirt_size, pant_size, hat_size, shoe_size, transportation,
--       verification_status, created_at, updated_at, image_url, fts,
--       'available'::text AS status, 0::bigint AS busy_days,
--       0::bigint AS partial_days, 0::bigint AS total_count
--     FROM talent_base
--     WHERE false;
--
-- POSTGRESQL FUNCTION IDENTITY & OVERLOAD RECOVERY STRATEGY:
--   In PostgreSQL, CH-009.6.4.2 replaces the 38-parameter function with a
--   39-parameter signature (appending `p_eligibility text DEFAULT 'eligible'`).
--   Calling CREATE OR REPLACE FUNCTION with the original 38-parameter signature
--   alone would NOT remove the 39-parameter overload — leaving BOTH overloads
--   present and causing PostgREST/SQL overload ambiguity (ERROR 42725).
--
--   This recovery script runs in ONE atomic transaction (NEVER using CASCADE)
--   using explicit finalized signatures only:
--     0. Preflight: verifies public.talent_search_contract (29-col VIEW) is
--        intact (never dropped/recreated); inspects all public.search_talents
--        overloads and ABORTS if any unexpected overload (other than the exact
--        finalized 39-parameter signature or the exact 38-parameter baseline)
--        or any unexpected incoming dependency exists.
--     1. Explicitly drops ONLY the finalized 39-parameter public.search_talents
--        signature (`DROP FUNCTION IF EXISTS public.search_talents(<39 types>)`,
--        NO CASCADE).
--     2. Restores the exact 38-parameter public.search_talents function using the
--        verbatim pre-CH-009.6.4.2 pg_get_functiondef definition.
--     3. Restores exact function owner (postgres) and EXECUTE grants
--        (postgres, authenticated, service_role only; revoked from PUBLIC, anon).
--     4. Runs post-recovery assertions verifying:
--          - public.talent_search_contract is a 29-col VIEW with exact columns,
--            owner, and ACL;
--          - exactly 1 overload of public.search_talents exists (zero ambiguity);
--          - exact 38-parameter identity signature, SECURITY DEFINER, STABLE,
--            search_path=public, owner=postgres, and exact EXECUTE grants;
--          - read-only smoke test against public.search_talents(p_mode => 'public').
--     5. Emits NOTIFY pgrst, 'reload schema' and COMMITs.
--
-- DO NOT EXECUTE UNLESS ROLLING BACK CH-009.6.4.x.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 0. Preflight: verify contract VIEW and abort on any unexpected overload or
--    unexpected dependency (NO dynamic drops, NO CASCADE)
-- -----------------------------------------------------------------------------
DO $preflight$
DECLARE
    v_view_oid          oid;
    v_view_relkind      text;
    v_expected_38_args  text;
    v_expected_39_args  text;
    v_dep_cnt           integer;
    r_overload          record;
BEGIN
    SELECT c.oid, c.relkind::text
    INTO v_view_oid, v_view_relkind
    FROM pg_catalog.pg_class c
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = 'talent_search_contract';

    IF v_view_oid IS NULL OR v_view_relkind <> 'v' THEN
        RAISE EXCEPTION 'Recovery aborted: public.talent_search_contract is not a regular VIEW (relkind=%)',
            COALESCE(v_view_relkind, '(missing)');
    END IF;

    v_expected_38_args :=
        'p_mode text, p_search text, p_age_min integer, p_age_max integer, '
        || 'p_height_min_total integer, p_height_max_total integer, '
        || 'p_weight_min integer, p_weight_max integer, '
        || 'p_gender text[], p_hair_color text[], p_hair_length text[], '
        || 'p_eye_color text[], p_union_status text[], p_province text[], '
        || 'p_city text[], p_shirt_size text[], p_pant_size text[], '
        || 'p_hat_size text[], p_shoe_size text[], p_transportation text[], '
        || 'p_verification_status text[], p_skills uuid[], p_languages uuid[], '
        || 'p_ethnicities uuid[], p_date date, p_date_from date, p_date_to date, '
        || 'p_window_days integer, p_availability text[], p_limit integer, '
        || 'p_offset integer, p_has_vehicle boolean, p_vehicle_make text[], '
        || 'p_vehicle_model text, p_vehicle_year_min integer, '
        || 'p_vehicle_year_max integer, p_vehicle_color text[], '
        || 'p_has_vehicle_photo boolean';

    v_expected_39_args := v_expected_38_args || ', p_eligibility text';

    -- Inspect every existing overload of public.search_talents.
    -- Abort on any unexpected overload instead of dropping unknown signatures.
    FOR r_overload IN
        SELECT
            p.oid,
            pg_catalog.pg_get_function_identity_arguments(p.oid) AS identity_args
        FROM pg_catalog.pg_proc p
        JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public'
          AND p.proname = 'search_talents'
        ORDER BY p.oid
    LOOP
        IF r_overload.identity_args <> v_expected_39_args
           AND r_overload.identity_args <> v_expected_38_args
        THEN
            RAISE EXCEPTION 'Recovery aborted: unexpected public.search_talents overload found (%)',
                r_overload.identity_args;
        END IF;

        SELECT count(*)
        INTO v_dep_cnt
        FROM pg_catalog.pg_depend d
        WHERE d.refobjid = r_overload.oid
          AND d.deptype IN ('n', 'a');

        IF v_dep_cnt > 0 THEN
            RAISE EXCEPTION 'Recovery aborted: % unexpected dependent object(s) on public.search_talents(%)',
                v_dep_cnt, r_overload.identity_args;
        END IF;
    END LOOP;
END;
$preflight$;

-- -----------------------------------------------------------------------------
-- 1a. Explicitly drop ONLY the finalized 39-parameter signature (NO CASCADE)
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.search_talents(
    text, text, integer, integer, integer, integer, integer, integer,
    text[], text[], text[], text[], text[], text[], text[], text[],
    text[], text[], text[], text[], text[], uuid[], uuid[], uuid[],
    date, date, date, integer, text[], integer, integer, boolean,
    text[], text, integer, integer, text[], boolean, text
);

-- -----------------------------------------------------------------------------
-- 1b. Restore exact 38-parameter public.search_talents (verbatim pg_get_functiondef)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.search_talents(p_mode text DEFAULT 'public'::text, p_search text DEFAULT NULL::text, p_age_min integer DEFAULT NULL::integer, p_age_max integer DEFAULT NULL::integer, p_height_min_total integer DEFAULT NULL::integer, p_height_max_total integer DEFAULT NULL::integer, p_weight_min integer DEFAULT NULL::integer, p_weight_max integer DEFAULT NULL::integer, p_gender text[] DEFAULT NULL::text[], p_hair_color text[] DEFAULT NULL::text[], p_hair_length text[] DEFAULT NULL::text[], p_eye_color text[] DEFAULT NULL::text[], p_union_status text[] DEFAULT NULL::text[], p_province text[] DEFAULT NULL::text[], p_city text[] DEFAULT NULL::text[], p_shirt_size text[] DEFAULT NULL::text[], p_pant_size text[] DEFAULT NULL::text[], p_hat_size text[] DEFAULT NULL::text[], p_shoe_size text[] DEFAULT NULL::text[], p_transportation text[] DEFAULT NULL::text[], p_verification_status text[] DEFAULT NULL::text[], p_skills uuid[] DEFAULT NULL::uuid[], p_languages uuid[] DEFAULT NULL::uuid[], p_ethnicities uuid[] DEFAULT NULL::uuid[], p_date date DEFAULT NULL::date, p_date_from date DEFAULT NULL::date, p_date_to date DEFAULT NULL::date, p_window_days integer DEFAULT 7, p_availability text[] DEFAULT NULL::text[], p_limit integer DEFAULT 50, p_offset integer DEFAULT 0, p_has_vehicle boolean DEFAULT NULL::boolean, p_vehicle_make text[] DEFAULT NULL::text[], p_vehicle_model text DEFAULT NULL::text, p_vehicle_year_min integer DEFAULT NULL::integer, p_vehicle_year_max integer DEFAULT NULL::integer, p_vehicle_color text[] DEFAULT NULL::text[], p_has_vehicle_photo boolean DEFAULT NULL::boolean)
 RETURNS SETOF talent_search_contract
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$

DECLARE
    v_date_start date;
    v_date_end   date;

BEGIN

    -- =========================================================================
    -- ADMIN MODE SECURITY GUARD
    -- =========================================================================

    IF p_mode = 'admin'
       AND NOT COALESCE(public.is_admin(), false)
    THEN
        RAISE EXCEPTION 'Admin mode requires admin privileges'
            USING ERRCODE = '42501';
    END IF;

    -- =========================================================================
    -- INPUT SAFETY
    -- =========================================================================

    p_limit  := GREATEST(1, LEAST(COALESCE(p_limit, 50), 200));
    p_offset := GREATEST(0, COALESCE(p_offset, 0));


    -- =========================================================================
    -- PUBLIC MODE SECURITY GUARD
    -- =========================================================================

    IF p_mode = 'public'
       AND p_verification_status IS NOT NULL
       AND cardinality(p_verification_status) > 0
       AND NOT ('verified' = ANY(p_verification_status))
    THEN
        RETURN;
    END IF;


    -- =========================================================================
    -- DATE WINDOW RESOLUTION
    -- =========================================================================

    IF p_date IS NOT NULL THEN
        v_date_start := p_date;
        v_date_end   := p_date;

    ELSIF p_date_from IS NOT NULL AND p_date_to IS NOT NULL THEN
        v_date_start := p_date_from;
        v_date_end   := p_date_to;

    ELSE
        v_date_start := CURRENT_DATE;
        v_date_end   := CURRENT_DATE + (p_window_days * INTERVAL '1 day');
    END IF;


    -- =========================================================================
    -- MAIN QUERY
    -- =========================================================================

    RETURN QUERY

    WITH

    -- Narrow projection: only the columns needed after filtering.
    -- WHERE clause is identical to the deployed definition.
    filtered_talents AS (

        SELECT
            p.id,
            p.created_at

        FROM public.talent_base p

        WHERE

            (p_mode = 'admin' OR p.verification_status = 'verified')

            AND (
                p_mode <> 'admin'
                OR p_verification_status IS NULL
                OR cardinality(p_verification_status) = 0
                OR p.verification_status = ANY(p_verification_status)
            )

            AND (
                p_search IS NULL
                OR (p.fts IS NOT NULL AND p.fts @@ websearch_to_tsquery('english', p_search))
                OR ((p.first_name || ' ' || p.last_name) ILIKE '%' || p_search || '%')
            )

            -- Real-time age from birth_date
            AND (p_age_min IS NULL OR date_part('year', age(p.birth_date)) >= p_age_min)
            AND (p_age_max IS NULL OR date_part('year', age(p.birth_date)) <= p_age_max)

            AND (p_height_min_total IS NULL OR p.height_total_in >= p_height_min_total)
            AND (p_height_max_total IS NULL OR p.height_total_in <= p_height_max_total)
            AND (p_weight_min IS NULL OR p.weight_lbs >= p_weight_min)
            AND (p_weight_max IS NULL OR p.weight_lbs <= p_weight_max)

            AND (p_gender         IS NULL OR cardinality(p_gender)         = 0 OR p.gender         = ANY(p_gender))
            AND (p_hair_color     IS NULL OR cardinality(p_hair_color)     = 0 OR p.hair_color     = ANY(p_hair_color))
            AND (p_hair_length    IS NULL OR cardinality(p_hair_length)    = 0 OR p.hair_length    = ANY(p_hair_length))
            AND (p_eye_color      IS NULL OR cardinality(p_eye_color)      = 0 OR p.eye_color      = ANY(p_eye_color))
            AND (p_union_status   IS NULL OR cardinality(p_union_status)   = 0 OR p.union_status   = ANY(p_union_status))
            AND (p_province       IS NULL OR cardinality(p_province)       = 0 OR p.province       = ANY(p_province))
            AND (p_city           IS NULL OR cardinality(p_city)           = 0 OR p.city           = ANY(p_city))
            AND (p_shirt_size     IS NULL OR cardinality(p_shirt_size)     = 0 OR p.shirt_size     = ANY(p_shirt_size))
            AND (p_pant_size      IS NULL OR cardinality(p_pant_size)      = 0 OR p.pant_size      = ANY(p_pant_size))
            AND (p_hat_size       IS NULL OR cardinality(p_hat_size)       = 0 OR p.hat_size       = ANY(p_hat_size))
            AND (p_shoe_size      IS NULL OR cardinality(p_shoe_size)      = 0 OR p.shoe_size      = ANY(p_shoe_size))


            -- STRICT MATCH: all selected skills must be present
            AND (
                p_skills IS NULL OR cardinality(p_skills) = 0
                OR p.id IN (
                    SELECT us.user_id FROM public.user_skills us
                    WHERE us.skill_id = ANY(p_skills)
                    GROUP BY us.user_id
                    HAVING COUNT(DISTINCT us.skill_id) = cardinality(p_skills)
                )
            )

            -- STRICT MATCH: all selected languages must be present
            AND (
                p_languages IS NULL OR cardinality(p_languages) = 0
                OR p.id IN (
                    SELECT ul.user_id FROM public.user_languages ul
                    WHERE ul.language_id = ANY(p_languages)
                    GROUP BY ul.user_id
                    HAVING COUNT(DISTINCT ul.language_id) = cardinality(p_languages)
                )
            )

            -- STRICT MATCH: all selected ethnicities must be present
            AND (
                p_ethnicities IS NULL OR cardinality(p_ethnicities) = 0
                OR p.id IN (
                    SELECT ue.user_id FROM public.user_ethnicities ue
                    WHERE ue.ethnicity_id = ANY(p_ethnicities)
                    GROUP BY ue.user_id
                    HAVING COUNT(DISTINCT ue.ethnicity_id) = cardinality(p_ethnicities)
                )
            )

            -- VEHICLE FILTERS: single correlated EXISTS so all active vehicle
            -- attributes and photo status must match the SAME vehicle row
            AND (
                -- Case 1: No vehicle filter active
                (
                    p_has_vehicle IS NULL
                    AND (p_vehicle_make     IS NULL OR cardinality(p_vehicle_make)  = 0)
                    AND (p_vehicle_color    IS NULL OR cardinality(p_vehicle_color) = 0)
                    AND (p_vehicle_model    IS NULL OR btrim(p_vehicle_model) = '')
                    AND p_vehicle_year_min  IS NULL
                    AND p_vehicle_year_max  IS NULL
                    AND p_has_vehicle_photo IS NULL
                )
                -- Case 2: Has Vehicle = No (zero vehicles; contradictory attributes yield no rows)
                OR (
                    p_has_vehicle = false
                    AND (p_vehicle_make     IS NULL OR cardinality(p_vehicle_make)  = 0)
                    AND (p_vehicle_color    IS NULL OR cardinality(p_vehicle_color) = 0)
                    AND (p_vehicle_model    IS NULL OR btrim(p_vehicle_model) = '')
                    AND p_vehicle_year_min  IS NULL
                    AND p_vehicle_year_max  IS NULL
                    AND p_has_vehicle_photo IS NULL
                    AND NOT EXISTS (
                        SELECT 1
                        FROM public.talent_vehicles tv
                        WHERE tv.profile_id = p.id
                    )
                )
                -- Case 3: Has Vehicle = Yes or any vehicle attribute/photo filter
                OR (
                    COALESCE(p_has_vehicle, true) = true
                    AND EXISTS (
                        SELECT 1
                        FROM public.talent_vehicles tv
                        WHERE tv.profile_id = p.id
                          AND (p_vehicle_make     IS NULL OR cardinality(p_vehicle_make)  = 0 OR tv.make  = ANY(p_vehicle_make))
                          AND (p_vehicle_color    IS NULL OR cardinality(p_vehicle_color) = 0 OR tv.color = ANY(p_vehicle_color))
                          AND (
                              p_vehicle_model IS NULL
                              OR btrim(p_vehicle_model) = ''
                              OR tv.model ILIKE '%' || replace(replace(replace(btrim(p_vehicle_model), '\', '\\'), '%', '\%'), '_', '\_') || '%' ESCAPE '\'
                          )
                          AND (p_vehicle_year_min IS NULL OR tv.year >= p_vehicle_year_min)
                          AND (p_vehicle_year_max IS NULL OR tv.year <= p_vehicle_year_max)
                          AND (
                              p_has_vehicle_photo IS NULL
                              OR (
                                  p_has_vehicle_photo = true
                                  AND tv.photo_media_id IS NOT NULL
                                  AND EXISTS (
                                      SELECT 1
                                      FROM public.media m
                                      WHERE m.id = tv.photo_media_id
                                        AND m.deleted_at IS NULL
                                        AND m.status = 'ready'
                                  )
                              )
                              OR (
                                  p_has_vehicle_photo = false
                                  AND NOT (
                                      tv.photo_media_id IS NOT NULL
                                      AND EXISTS (
                                          SELECT 1
                                          FROM public.media m
                                          WHERE m.id = tv.photo_media_id
                                            AND m.deleted_at IS NULL
                                            AND m.status = 'ready'
                                      )
                                  )
                              )
                          )
                    )
                )
            )

    ),

    availability_stats AS (

        SELECT
            ta.talent_id,
            COUNT(*) FILTER (WHERE ta.status = 'busy')    AS busy_cnt,
            COUNT(*) FILTER (WHERE ta.status = 'partial') AS partial_cnt,
            CASE
                MAX(CASE ta.status
                    WHEN 'busy'    THEN 2
                    WHEN 'partial' THEN 1
                    ELSE 0
                END)
                WHEN 2 THEN 'busy'
                WHEN 1 THEN 'partial'
                ELSE 'available'
            END AS calculated_status

        FROM public.talent_availability ta

        WHERE ta.talent_id IN (SELECT id FROM filtered_talents)
          AND ta.date BETWEEN v_date_start AND v_date_end

        GROUP BY ta.talent_id

    ),

    -- One row per matching talent after ALL filters (including availability),
    -- before pagination. filtered_talents is unique per id (talent_base is a
    -- filtered view of profiles, PK id) and availability_stats is grouped by
    -- talent_id, so the LEFT JOIN cannot multiply rows.
    matched AS (

        SELECT
            ft.id,
            ft.created_at,
            COALESCE(av.calculated_status, 'available')::text AS status,
            COALESCE(av.busy_cnt,          0)                 AS busy_days,
            COALESCE(av.partial_cnt,       0)                 AS partial_days

        FROM filtered_talents ft
        LEFT JOIN availability_stats av ON av.talent_id = ft.id

        WHERE (
            p_availability IS NULL
            OR cardinality(p_availability) = 0
            OR COALESCE(av.calculated_status, 'available') = ANY(p_availability)
        )

    ),

    -- Sort keys materialized once so the final SELECT can re-apply the exact
    -- same ordering after the join back to talent_base.
    page AS (

        SELECT
            m.id,
            m.created_at,
            m.status,
            m.busy_days,
            m.partial_days,
            -- Priority 1: exact date + available -> top
            CASE
                WHEN p_date IS NOT NULL
                 AND m.status = 'available'
                THEN 0 ELSE 1
            END AS sort_p1,
            -- Priority 2: available > partial > busy
            CASE m.status
                WHEN 'available' THEN 1
                WHEN 'partial'   THEN 2
                WHEN 'busy'      THEN 3
                ELSE 4
            END AS sort_p2

        FROM matched m

        ORDER BY
            sort_p1      ASC,
            sort_p2      ASC,
            -- Priority 3: fewest busy days
            m.busy_days  ASC,
            -- Priority 4: newest registrations
            m.created_at DESC,
            -- Priority 5 (tie-breaker): deterministic pagination
            m.id         ASC

        LIMIT  p_limit
        OFFSET p_offset

    ),

    -- Exact number of unique matching talents; evaluated only for the first page.
    match_total AS (

        SELECT COUNT(DISTINCT m.id)::bigint AS total
        FROM matched m
        WHERE p_offset = 0

    )

    SELECT
        tb.id, tb.first_name, tb.last_name, tb.role,
        date_part('year', age(tb.birth_date))::integer AS age,
        tb.gender, tb.city, tb.province, tb.union_status,
        tb.height_ft, tb.height_in, tb.weight_lbs,
        tb.hair_color, tb.hair_length, tb.eye_color,
        tb.shirt_size, tb.pant_size, tb.hat_size, tb.shoe_size,
        tb.transportation, tb.verification_status,
        tb.created_at, tb.updated_at, tb.image_url, tb.fts,
        pg.status,
        pg.busy_days,
        pg.partial_days,
        CASE
            WHEN p_offset = 0 THEN (SELECT mt.total FROM match_total mt)
            ELSE NULL::bigint
        END AS total_count

    FROM page pg
    JOIN public.talent_base tb ON tb.id = pg.id

    -- Re-apply the identical ordering: a join does not preserve CTE order.
    ORDER BY
        pg.sort_p1    ASC,
        pg.sort_p2    ASC,
        pg.busy_days  ASC,
        pg.created_at DESC,
        pg.id         ASC;

END;
$function$;

-- -----------------------------------------------------------------------------
-- 2. Restore exact function owner and EXECUTE grants
-- -----------------------------------------------------------------------------
ALTER FUNCTION public.search_talents(
    text, text, integer, integer, integer, integer, integer, integer,
    text[], text[], text[], text[], text[], text[], text[], text[],
    text[], text[], text[], text[], text[], uuid[], uuid[], uuid[],
    date, date, date, integer, text[], integer, integer, boolean,
    text[], text, integer, integer, text[], boolean
) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.search_talents(
    text, text, integer, integer, integer, integer, integer, integer,
    text[], text[], text[], text[], text[], text[], text[], text[],
    text[], text[], text[], text[], text[], uuid[], uuid[], uuid[],
    date, date, date, integer, text[], integer, integer, boolean,
    text[], text, integer, integer, text[], boolean
) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.search_talents(
    text, text, integer, integer, integer, integer, integer, integer,
    text[], text[], text[], text[], text[], text[], text[], text[],
    text[], text[], text[], text[], text[], uuid[], uuid[], uuid[],
    date, date, date, integer, text[], integer, integer, boolean,
    text[], text, integer, integer, text[], boolean
) TO postgres, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 3. Post-recovery verification assertions (aborts transaction on any mismatch)
-- -----------------------------------------------------------------------------
DO $verify$
DECLARE
    v_overloads         integer;
    v_oid               oid;
    v_view_oid          oid;
    v_view_relkind      text;
    v_view_owner        text;
    v_view_acl_summary  text[];
    v_expected_args     text;
    v_actual_args       text;
    v_expected_29       text[];
    v_actual_29         text[];
    v_attr_count        integer;
BEGIN
    -- Verify preserved 29-column contract VIEW (relkind, owner, ACL, columns)
    SELECT c.oid, c.relkind::text, pg_catalog.pg_get_userbyid(c.relowner)
    INTO v_view_oid, v_view_relkind, v_view_owner
    FROM pg_catalog.pg_class c
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = 'talent_search_contract';

    IF v_view_oid IS NULL OR v_view_relkind <> 'v' THEN
        RAISE EXCEPTION 'Recovery failed: talent_search_contract is not a regular VIEW (relkind=%)',
            COALESCE(v_view_relkind, '(missing)');
    END IF;

    IF v_view_owner <> 'postgres' THEN
        RAISE EXCEPTION 'Recovery failed: talent_search_contract owner is %, expected postgres', v_view_owner;
    END IF;

    SELECT array_agg(sub.role_privs ORDER BY sub.role_privs)
    INTO v_view_acl_summary
    FROM (
        SELECT
            CASE WHEN acl.grantee = 0 THEN 'PUBLIC' ELSE pg_catalog.pg_get_userbyid(acl.grantee) END
            || ':' || string_agg(acl.privilege_type, ',' ORDER BY acl.privilege_type) AS role_privs
        FROM pg_catalog.pg_class c,
             LATERAL pg_catalog.aclexplode(COALESCE(c.relacl, pg_catalog.acldefault('r', c.relowner))) acl
        WHERE c.oid = v_view_oid
        GROUP BY acl.grantee
    ) sub;

    IF v_view_acl_summary IS DISTINCT FROM ARRAY[
        'postgres:DELETE,INSERT,MAINTAIN,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE',
        'service_role:DELETE,INSERT,MAINTAIN,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE'
    ]::text[] THEN
        RAISE EXCEPTION 'Recovery failed: talent_search_contract ACL mismatch (%)', v_view_acl_summary;
    END IF;

    v_expected_29 := ARRAY[
        'id:uuid',
        'first_name:text',
        'last_name:text',
        'role:text',
        'age:integer',
        'gender:text',
        'city:text',
        'province:text',
        'union_status:text',
        'height_ft:integer',
        'height_in:integer',
        'weight_lbs:integer',
        'hair_color:text',
        'hair_length:text',
        'eye_color:text',
        'shirt_size:text',
        'pant_size:text',
        'hat_size:text',
        'shoe_size:text',
        'transportation:text',
        'verification_status:text',
        'created_at:timestamp with time zone',
        'updated_at:timestamp with time zone',
        'image_url:text',
        'fts:tsvector',
        'status:text',
        'busy_days:bigint',
        'partial_days:bigint',
        'total_count:bigint'
    ];

    SELECT
        count(*),
        array_agg(a.attname || ':' || pg_catalog.format_type(a.atttypid, a.atttypmod) ORDER BY a.attnum)
    INTO v_attr_count, v_actual_29
    FROM pg_catalog.pg_attribute a
    WHERE a.attrelid = v_view_oid
      AND a.attnum > 0
      AND NOT a.attisdropped;

    IF v_attr_count <> 29 OR v_actual_29 IS DISTINCT FROM v_expected_29 THEN
        RAISE EXCEPTION 'Recovery failed: talent_search_contract columns mismatch (count=%)', v_attr_count;
    END IF;

    -- Verify restored search_talents overload count, signature, security, owner, and grants
    SELECT count(*) INTO v_overloads
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'search_talents';

    IF v_overloads <> 1 THEN
        RAISE EXCEPTION 'Recovery failed: expected 1 search_talents overload, found %', v_overloads;
    END IF;

    SELECT p.oid INTO v_oid
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'search_talents'
    ORDER BY p.oid
    LIMIT 1;

    v_expected_args :=
        'p_mode text, p_search text, p_age_min integer, p_age_max integer, '
        || 'p_height_min_total integer, p_height_max_total integer, '
        || 'p_weight_min integer, p_weight_max integer, '
        || 'p_gender text[], p_hair_color text[], p_hair_length text[], '
        || 'p_eye_color text[], p_union_status text[], p_province text[], '
        || 'p_city text[], p_shirt_size text[], p_pant_size text[], '
        || 'p_hat_size text[], p_shoe_size text[], p_transportation text[], '
        || 'p_verification_status text[], p_skills uuid[], p_languages uuid[], '
        || 'p_ethnicities uuid[], p_date date, p_date_from date, p_date_to date, '
        || 'p_window_days integer, p_availability text[], p_limit integer, '
        || 'p_offset integer, p_has_vehicle boolean, p_vehicle_make text[], '
        || 'p_vehicle_model text, p_vehicle_year_min integer, '
        || 'p_vehicle_year_max integer, p_vehicle_color text[], '
        || 'p_has_vehicle_photo boolean';

    v_actual_args := pg_catalog.pg_get_function_identity_arguments(v_oid);

    IF v_actual_args <> v_expected_args THEN
        RAISE EXCEPTION 'Recovery failed: search_talents parameter signature mismatch';
    END IF;

    IF (SELECT pronargs FROM pg_catalog.pg_proc WHERE oid = v_oid) <> 38 THEN
        RAISE EXCEPTION 'Recovery failed: expected 38 parameters';
    END IF;

    IF pg_catalog.pg_get_function_result(v_oid) <> 'SETOF talent_search_contract' THEN
        RAISE EXCEPTION 'Recovery failed: return type mismatch';
    END IF;

    IF NOT (SELECT prosecdef FROM pg_catalog.pg_proc WHERE oid = v_oid) THEN
        RAISE EXCEPTION 'Recovery failed: SECURITY DEFINER missing';
    END IF;

    IF (SELECT provolatile::text FROM pg_catalog.pg_proc WHERE oid = v_oid) <> 's' THEN
        RAISE EXCEPTION 'Recovery failed: expected STABLE volatility';
    END IF;

    IF (SELECT proconfig FROM pg_catalog.pg_proc WHERE oid = v_oid)
       IS DISTINCT FROM ARRAY['search_path=public']::text[] THEN
        RAISE EXCEPTION 'Recovery failed: search_path mismatch';
    END IF;

    IF pg_catalog.pg_get_userbyid((SELECT proowner FROM pg_catalog.pg_proc WHERE oid = v_oid)) <> 'postgres' THEN
        RAISE EXCEPTION 'Recovery failed: owner is not postgres';
    END IF;

    IF NOT has_function_privilege('postgres', v_oid, 'EXECUTE')
       OR NOT has_function_privilege('service_role', v_oid, 'EXECUTE')
       OR NOT has_function_privilege('authenticated', v_oid, 'EXECUTE') THEN
        RAISE EXCEPTION 'Recovery failed: missing required EXECUTE grant';
    END IF;

    IF has_function_privilege('anon', v_oid, 'EXECUTE') THEN
        RAISE EXCEPTION 'Recovery failed: anon must not have EXECUTE';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM pg_catalog.pg_proc p,
             LATERAL pg_catalog.aclexplode(COALESCE(p.proacl, pg_catalog.acldefault('f', p.proowner))) acl
        WHERE p.oid = v_oid
          AND acl.grantee = 0
          AND acl.privilege_type = 'EXECUTE'
    ) THEN
        RAISE EXCEPTION 'Recovery failed: PUBLIC must not have EXECUTE';
    END IF;

    -- Smoke-test execution against preserved 29-column contract VIEW (public mode only)
    PERFORM 1 FROM public.search_talents(p_mode => 'public', p_limit => 1, p_offset => 0);
END;
$verify$;

-- -----------------------------------------------------------------------------
-- 4. Reload PostgREST schema cache on commit
-- -----------------------------------------------------------------------------
NOTIFY pgrst, 'reload schema';

COMMIT;
