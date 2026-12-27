-- =============================================================================
-- DRY-RUN VERIFICATION SCRIPT — CH-009.6.4.2 Casting Search Eligibility
-- Target migration: supabase/migrations/20261228_add_eligibility_filter_to_search_talents.sql
--
-- SAFETY GUARANTEES:
--   - Runs the exact forward migration body inside ONE transaction.
--   - Internal BEGIN, NOTIFY pgrst, and COMMIT are removed.
--   - Ends with ROLLBACK (zero active COMMIT anywhere in this file).
--   - Zero permanent test tables (uses transaction-scoped TEMP table ON COMMIT DROP).
--   - Zero modifications to real user accounts or personal talent records.
--   - Never weakens public.is_admin() or authorization guards.
--   - Outputs ONLY PASS / FAIL / SKIP rows and aggregate counts (zero PII).
-- =============================================================================

BEGIN;

-- =============================================================================
-- PART A — EXACT FORWARD MIGRATION BODY (Sections 0–4 from
-- supabase/migrations/20261228_add_eligibility_filter_to_search_talents.sql)
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 0. Preflight verification: abort on any schema drift or unexpected dependency
-- -----------------------------------------------------------------------------
DO $preflight$
DECLARE
    v_overloads         integer;
    v_oid               oid;
    v_actual_args       text;
    v_expected_38_args  text;
    v_actual_md5        text;
    v_dep_cnt           integer;
    v_view_oid          oid;
    v_view_relkind      text;
    v_attr_count        integer;
BEGIN
    -- Verify contract VIEW is intact (29 columns, regular VIEW)
    SELECT c.oid, c.relkind::text
    INTO v_view_oid, v_view_relkind
    FROM pg_catalog.pg_class c
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = 'talent_search_contract';

    IF v_view_oid IS NULL OR v_view_relkind <> 'v' THEN
        RAISE EXCEPTION 'Migration aborted: public.talent_search_contract is not a regular VIEW (relkind=%)',
            COALESCE(v_view_relkind, '(missing)');
    END IF;

    SELECT count(*)
    INTO v_attr_count
    FROM pg_catalog.pg_attribute a
    WHERE a.attrelid = v_view_oid
      AND a.attnum > 0
      AND NOT a.attisdropped;

    IF v_attr_count <> 29 THEN
        RAISE EXCEPTION 'Migration aborted: expected 29 columns on public.talent_search_contract, found %', v_attr_count;
    END IF;

    -- Verify exactly 1 search_talents overload exists
    SELECT count(*)
    INTO v_overloads
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'search_talents';

    IF v_overloads <> 1 THEN
        RAISE EXCEPTION 'Migration aborted: expected exactly 1 public.search_talents overload, found %', v_overloads;
    END IF;

    SELECT p.oid
    INTO v_oid
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'search_talents'
    ORDER BY p.oid
    LIMIT 1;

    -- Verify exact 38-parameter baseline signature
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

    v_actual_args := pg_catalog.pg_get_function_identity_arguments(v_oid);

    IF v_actual_args <> v_expected_38_args THEN
        RAISE EXCEPTION 'Migration aborted: public.search_talents baseline signature drift detected';
    END IF;

    -- Verify exact live baseline function definition MD5 (raw or LF-normalized)
    v_actual_md5 := md5(pg_catalog.pg_get_functiondef(v_oid));
    IF v_actual_md5 <> '062c7e5e21445a61368dc552611cbdca'
       AND md5(replace(pg_catalog.pg_get_functiondef(v_oid), E'\r\n', E'\n')) <> 'c188089b2d8bb53f22ce297b86db9c3b'
    THEN
        RAISE EXCEPTION 'Migration aborted: public.search_talents baseline definition MD5 drift (found %)', v_actual_md5;
    END IF;

    -- Verify no unexpected incoming dependencies on public.search_talents
    SELECT count(*)
    INTO v_dep_cnt
    FROM pg_catalog.pg_depend d
    WHERE d.refobjid = v_oid
      AND d.deptype IN ('n', 'a');

    IF v_dep_cnt > 0 THEN
        RAISE EXCEPTION 'Migration aborted: % unexpected dependent object(s) on public.search_talents', v_dep_cnt;
    END IF;
END;
$preflight$;

-- -----------------------------------------------------------------------------
-- 1. Drop the exact 38-parameter signature (NO CASCADE; contract VIEW untouched)
-- -----------------------------------------------------------------------------
DROP FUNCTION public.search_talents(
    text, text, integer, integer, integer, integer, integer, integer,
    text[], text[], text[], text[], text[], text[], text[], text[],
    text[], text[], text[], text[], text[], uuid[], uuid[], uuid[],
    date, date, date, integer, text[], integer, integer, boolean,
    text[], text, integer, integer, text[], boolean
);

-- -----------------------------------------------------------------------------
-- 2. Create the single 39-parameter public.search_talents function
-- -----------------------------------------------------------------------------
CREATE FUNCTION public.search_talents(
    p_mode text DEFAULT 'public'::text,
    p_search text DEFAULT NULL::text,
    p_age_min integer DEFAULT NULL::integer,
    p_age_max integer DEFAULT NULL::integer,
    p_height_min_total integer DEFAULT NULL::integer,
    p_height_max_total integer DEFAULT NULL::integer,
    p_weight_min integer DEFAULT NULL::integer,
    p_weight_max integer DEFAULT NULL::integer,
    p_gender text[] DEFAULT NULL::text[],
    p_hair_color text[] DEFAULT NULL::text[],
    p_hair_length text[] DEFAULT NULL::text[],
    p_eye_color text[] DEFAULT NULL::text[],
    p_union_status text[] DEFAULT NULL::text[],
    p_province text[] DEFAULT NULL::text[],
    p_city text[] DEFAULT NULL::text[],
    p_shirt_size text[] DEFAULT NULL::text[],
    p_pant_size text[] DEFAULT NULL::text[],
    p_hat_size text[] DEFAULT NULL::text[],
    p_shoe_size text[] DEFAULT NULL::text[],
    p_transportation text[] DEFAULT NULL::text[],
    p_verification_status text[] DEFAULT NULL::text[],
    p_skills uuid[] DEFAULT NULL::uuid[],
    p_languages uuid[] DEFAULT NULL::uuid[],
    p_ethnicities uuid[] DEFAULT NULL::uuid[],
    p_date date DEFAULT NULL::date,
    p_date_from date DEFAULT NULL::date,
    p_date_to date DEFAULT NULL::date,
    p_window_days integer DEFAULT 7,
    p_availability text[] DEFAULT NULL::text[],
    p_limit integer DEFAULT 50,
    p_offset integer DEFAULT 0,
    p_has_vehicle boolean DEFAULT NULL::boolean,
    p_vehicle_make text[] DEFAULT NULL::text[],
    p_vehicle_model text DEFAULT NULL::text,
    p_vehicle_year_min integer DEFAULT NULL::integer,
    p_vehicle_year_max integer DEFAULT NULL::integer,
    p_vehicle_color text[] DEFAULT NULL::text[],
    p_has_vehicle_photo boolean DEFAULT NULL::boolean,
    p_eligibility text DEFAULT 'eligible'::text
)
 RETURNS SETOF talent_search_contract
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$

DECLARE
    v_mode        text;
    v_date_start  date;
    v_date_end    date;
    v_eligibility text;

BEGIN

    -- =========================================================================
    -- MODE NORMALIZATION & ADMIN SECURITY GUARD
    -- =========================================================================

    -- Normalize NULL p_mode to 'public' before any authorization, eligibility,
    -- or verification check so NULL mode behaves consistently with public mode.
    v_mode := COALESCE(p_mode, 'public');

    IF v_mode = 'admin'
       AND NOT COALESCE(public.is_admin(), false)
    THEN
        RAISE EXCEPTION 'Admin mode requires admin privileges'
            USING ERRCODE = '42501';
    END IF;

    -- =========================================================================
    -- ELIGIBILITY PARAMETER VALIDATION & NON-ADMIN GUARD
    -- =========================================================================

    IF p_eligibility IS NOT NULL
       AND p_eligibility NOT IN ('eligible', 'incomplete', 'all')
    THEN
        RAISE EXCEPTION 'Invalid eligibility filter: %. Allowed values are: eligible, incomplete, all', p_eligibility
            USING ERRCODE = '22023';
    END IF;

    v_eligibility := COALESCE(p_eligibility, 'eligible');

    IF v_mode IS DISTINCT FROM 'admin'
       AND v_eligibility <> 'eligible'
    THEN
        RAISE EXCEPTION 'Administrative eligibility filter requires admin privileges'
            USING ERRCODE = '42501';
    END IF;

    -- =========================================================================
    -- INPUT SAFETY
    -- =========================================================================

    p_limit  := GREATEST(1, LEAST(COALESCE(p_limit, 50), 200));
    p_offset := GREATEST(0, COALESCE(p_offset, 0));


    -- =========================================================================
    -- PUBLIC / NON-ADMIN MODE SECURITY GUARD
    -- =========================================================================

    IF v_mode IS DISTINCT FROM 'admin'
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
    filtered_talents AS (

        SELECT
            p.id,
            p.created_at

        FROM public.talent_base p

        WHERE

            (v_mode = 'admin' OR p.verification_status = 'verified')

            AND (
                v_mode IS DISTINCT FROM 'admin'
                OR p_verification_status IS NULL
                OR cardinality(p_verification_status) = 0
                OR p.verification_status = ANY(p_verification_status)
            )

            -- CASTING SEARCH ELIGIBILITY (Admin mode only during CH-009.6.4.2;
            -- non-admin public/NULL/invalid-mode visibility remains unchanged).
            -- Every sub-predicate evaluates strictly to TRUE or FALSE (never NULL),
            -- guaranteeing eligible and incomplete are disjoint and exhaustive.
            AND (
                v_mode IS DISTINCT FROM 'admin'
                OR v_eligibility = 'all'
                OR (
                    (
                        NULLIF(btrim(p.first_name), '') IS NOT NULL
                        AND NULLIF(btrim(p.last_name), '') IS NOT NULL
                        AND p.birth_date IS NOT NULL
                        AND NULLIF(btrim(p.gender), '') IS NOT NULL
                        AND NULLIF(btrim(p.city), '') IS NOT NULL
                        AND EXISTS (
                            SELECT 1
                            FROM public.profile_private_info ppi
                            WHERE ppi.auth_id = p.auth_id
                              AND NULLIF(btrim(ppi.phone), '') IS NOT NULL
                        )
                        AND EXISTS (
                            SELECT 1
                            FROM public.media m
                            WHERE m.profile_id = p.id
                              AND m.type = 'image'
                              AND m.media_context = 'profile'
                              AND m.status = 'ready'
                              AND m.deleted_at IS NULL
                        )
                    ) = (v_eligibility = 'eligible')
                )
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

    -- One row per matching talent after ALL filters (including eligibility and
    -- availability), before pagination. filtered_talents is unique per id
    -- (talent_base is a filtered view of profiles, PK id) and availability_stats
    -- is grouped by talent_id, so the LEFT JOIN cannot multiply rows.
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
-- 3. Restore exact function owner and EXECUTE grants (explicit 39-arg signature)
-- -----------------------------------------------------------------------------
ALTER FUNCTION public.search_talents(
    text, text, integer, integer, integer, integer, integer, integer,
    text[], text[], text[], text[], text[], text[], text[], text[],
    text[], text[], text[], text[], text[], uuid[], uuid[], uuid[],
    date, date, date, integer, text[], integer, integer, boolean,
    text[], text, integer, integer, text[], boolean, text
) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.search_talents(
    text, text, integer, integer, integer, integer, integer, integer,
    text[], text[], text[], text[], text[], text[], text[], text[],
    text[], text[], text[], text[], text[], uuid[], uuid[], uuid[],
    date, date, date, integer, text[], integer, integer, boolean,
    text[], text, integer, integer, text[], boolean, text
) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.search_talents(
    text, text, integer, integer, integer, integer, integer, integer,
    text[], text[], text[], text[], text[], text[], text[], text[],
    text[], text[], text[], text[], text[], uuid[], uuid[], uuid[],
    date, date, date, integer, text[], integer, integer, boolean,
    text[], text, integer, integer, text[], boolean, text
) TO postgres, authenticated, service_role;

-- =============================================================================
-- PART B — AUTOMATED VERIFICATION SUITE (29 TESTS, ZERO PII, ROLLBACK ONLY)
--
-- TEST CATEGORIES:
--   A: Actual RPC Execution     — invokes public.search_talents() directly
--   B: Synthetic Predicate      — tests reproduced 7-clause SQL predicate on
--                                 in-memory synthetic fixtures (NOT Admin RPC)
--   C: Catalog Metadata         — inspects pg_catalog / pg_proc / pg_attribute
--   D: Admin Session Required   — SKIP in SQL Editor unless is_admin() = true
--   E: Smoke Execution          — invokes public.search_talents() to verify no
--                                 runtime SQL error across existing filters
-- =============================================================================

CREATE TEMP TABLE _ch009642_test_results (
    test_no   integer PRIMARY KEY,
    category  text NOT NULL,
    test_name text NOT NULL,
    status    text NOT NULL CHECK (status IN ('PASS', 'FAIL', 'SKIP')),
    detail    text NOT NULL
) ON COMMIT DROP;

CREATE TEMP TABLE _ch009642_synth_eval (
    case_code           text PRIMARY KEY,
    verification_status text NOT NULL,
    is_eligible         boolean
) ON COMMIT DROP;

DO $tests$
DECLARE
    v_overloads          integer;
    v_oid                oid;
    v_actual_args        text;
    v_expected_38        text;
    v_expected_39        text;
    v_view_oid           oid;
    v_view_relkind       text;
    v_attr_count         integer;
    v_col_names          text[];
    v_err_msg            text;
    v_live_verified_cnt  integer;
    v_pub_rows           integer;
    v_pub_total          bigint;
    v_pub_unverified     integer;
    v_pub_ids            text[];
    v_null_mode_ids      text[];
    v_null_mode_total    bigint;
    v_inv_mode_ids       text[];
    v_inv_mode_total     bigint;
    v_null_elig_rows     integer;
    v_pub_page2_rows     integer;
    v_pub_page2_tc       bigint;
    v_is_admin_session   boolean;
    v_cnt_a              integer;
    v_cnt_b              integer;
    v_cnt_c              integer;
    v_cnt_null           integer;
    v_cnt_expected       integer;
    v_bool_all           boolean;
    v_pass_flag          boolean;
    v_order_a            text[];
    v_order_b            text[];
    v_raised_42501       boolean;
    v_raised_22023       boolean;
BEGIN
    v_expected_38 :=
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
    v_expected_39 := v_expected_38 || ', p_eligibility text';

    -- Independently establish how many verified talents currently exist
    SELECT count(*)::integer
    INTO v_live_verified_cnt
    FROM public.talent_base
    WHERE verification_status = 'verified';

    -- -------------------------------------------------------------------------
    -- TEST 1 [C]: Exactly one 39-parameter overload
    -- -------------------------------------------------------------------------
    SELECT count(*) INTO v_overloads
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'search_talents';

    SELECT p.oid INTO v_oid
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'search_talents'
    ORDER BY p.oid LIMIT 1;

    INSERT INTO _ch009642_test_results VALUES (
        1, 'C: Catalog Metadata',
        'Exactly one 39-parameter overload',
        CASE WHEN v_overloads = 1 AND (SELECT pronargs FROM pg_catalog.pg_proc WHERE oid = v_oid) = 39
             THEN 'PASS' ELSE 'FAIL' END,
        format('overloads=%s, pronargs=%s', v_overloads, (SELECT pronargs FROM pg_catalog.pg_proc WHERE oid = v_oid))
    );

    -- -------------------------------------------------------------------------
    -- TEST 2 [C]: Original 38 parameters preserved in exact order + p_eligibility
    -- -------------------------------------------------------------------------
    v_actual_args := pg_catalog.pg_get_function_identity_arguments(v_oid);
    INSERT INTO _ch009642_test_results VALUES (
        2, 'C: Catalog Metadata',
        'Original 38 parameters preserved',
        CASE WHEN v_actual_args = v_expected_39 THEN 'PASS' ELSE 'FAIL' END,
        CASE WHEN v_actual_args = v_expected_39
             THEN 'All 38 original args identical + trailing p_eligibility text'
             ELSE 'Signature mismatch' END
    );

    -- -------------------------------------------------------------------------
    -- TEST 3 [C]: Original 29 contract columns preserved
    -- -------------------------------------------------------------------------
    SELECT c.oid, c.relkind::text INTO v_view_oid, v_view_relkind
    FROM pg_catalog.pg_class c
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = 'talent_search_contract';

    SELECT count(*), array_agg(a.attname ORDER BY a.attnum)
    INTO v_attr_count, v_col_names
    FROM pg_catalog.pg_attribute a
    WHERE a.attrelid = v_view_oid AND a.attnum > 0 AND NOT a.attisdropped;

    INSERT INTO _ch009642_test_results VALUES (
        3, 'C: Catalog Metadata',
        'Original 29 contract columns preserved',
        CASE WHEN v_view_relkind = 'v' AND v_attr_count = 29
                  AND pg_catalog.pg_get_function_result(v_oid) = 'SETOF talent_search_contract'
             THEN 'PASS' ELSE 'FAIL' END,
        format('relkind=%s, cols=%s, returns=%s', v_view_relkind, v_attr_count, pg_catalog.pg_get_function_result(v_oid))
    );

    -- -------------------------------------------------------------------------
    -- TEST 4 [C]: Original security settings and EXECUTE permissions
    -- -------------------------------------------------------------------------
    v_pass_flag :=
        (SELECT prosecdef FROM pg_catalog.pg_proc WHERE oid = v_oid)
        AND (SELECT provolatile::text FROM pg_catalog.pg_proc WHERE oid = v_oid) = 's'
        AND (SELECT proconfig FROM pg_catalog.pg_proc WHERE oid = v_oid) = ARRAY['search_path=public']::text[]
        AND pg_catalog.pg_get_userbyid((SELECT proowner FROM pg_catalog.pg_proc WHERE oid = v_oid)) = 'postgres'
        AND has_function_privilege('postgres', v_oid, 'EXECUTE')
        AND has_function_privilege('service_role', v_oid, 'EXECUTE')
        AND has_function_privilege('authenticated', v_oid, 'EXECUTE')
        AND NOT has_function_privilege('anon', v_oid, 'EXECUTE')
        AND NOT EXISTS (
            SELECT 1
            FROM pg_catalog.pg_proc p,
                 LATERAL pg_catalog.aclexplode(COALESCE(p.proacl, pg_catalog.acldefault('f', p.proowner))) acl
            WHERE p.oid = v_oid AND acl.grantee = 0 AND acl.privilege_type = 'EXECUTE'
        );

    INSERT INTO _ch009642_test_results VALUES (
        4, 'C: Catalog Metadata',
        'Original security settings and permissions',
        CASE WHEN v_pass_flag THEN 'PASS' ELSE 'FAIL' END,
        'SECURITY DEFINER, STABLE, search_path=public, owner=postgres, grants={postgres,authenticated,service_role}, anon=false, PUBLIC=false'
    );

    -- -------------------------------------------------------------------------
    -- TEST 5 [A]: Admin authorization guard remains enforced
    -- -------------------------------------------------------------------------
    v_is_admin_session := COALESCE(public.is_admin(), false);
    IF v_is_admin_session THEN
        INSERT INTO _ch009642_test_results VALUES (
            5, 'D: Admin Session Required',
            'Admin authorization remains enforced',
            'SKIP',
            'Current SQL session is already admin (is_admin()=true); non-admin rejection requires non-admin session'
        );
    ELSE
        v_raised_42501 := false;
        BEGIN
            PERFORM 1 FROM public.search_talents(p_mode => 'admin', p_limit => 1);
        EXCEPTION WHEN SQLSTATE '42501' THEN
            v_raised_42501 := true;
        END;
        INSERT INTO _ch009642_test_results VALUES (
            5, 'A: Actual RPC Execution',
            'Admin authorization remains enforced',
            CASE WHEN v_raised_42501 THEN 'PASS' ELSE 'FAIL' END,
            CASE WHEN v_raised_42501
                 THEN 'Non-admin p_mode=admin rejected with SQLSTATE 42501'
                 ELSE 'Admin mode did NOT raise SQLSTATE 42501' END
        );
    END IF;

    -- -------------------------------------------------------------------------
    -- POPULATE SYNTHETIC PREDICATE FIXTURE TABLE (13 cases, Tests 6–16)
    -- NOTE: These evaluate the exact reproduced 7-clause SQL predicate against
    -- in-memory synthetic rows (Category B: Synthetic Predicate, NOT Admin RPC).
    -- -------------------------------------------------------------------------
    INSERT INTO _ch009642_synth_eval (case_code, verification_status, is_eligible)
    WITH
    synth_profiles (case_code, id, auth_id, first_name, last_name, birth_date, gender, city, verification_status) AS (
        VALUES
            ('T01', '00000000-0000-0000-0000-000000000001'::uuid, '10000000-0000-0000-0000-000000000001'::uuid, 'Alex',  'One',    '1995-05-01'::date, 'Female', 'Toronto', 'verified'),
            ('T02', '00000000-0000-0000-0000-000000000002'::uuid, '10000000-0000-0000-0000-000000000002'::uuid, 'Blair', 'Two',    '1992-03-15'::date, 'Male',   'Toronto', 'unverified'),
            ('T03', '00000000-0000-0000-0000-000000000003'::uuid, '10000000-0000-0000-0000-000000000003'::uuid, 'Casey', 'Three',  '1990-01-01'::date, 'Female', 'Toronto', 'verified'),
            ('T04', '00000000-0000-0000-0000-000000000004'::uuid, '10000000-0000-0000-0000-000000000004'::uuid, 'Drew',  'Four',   '1990-01-01'::date, 'Male',   'Toronto', 'unverified'),
            ('T05', '00000000-0000-0000-0000-000000000005'::uuid, '10000000-0000-0000-0000-000000000005'::uuid, 'Erin',  'Five',   '1990-01-01'::date, NULL,     'Toronto', 'unverified'),
            ('T06', '00000000-0000-0000-0000-000000000006'::uuid, '10000000-0000-0000-0000-000000000006'::uuid, 'Fran',  'Six',    '1990-01-01'::date, 'Female', '   ',     'unverified'),
            ('T07', '00000000-0000-0000-0000-000000000007'::uuid, '10000000-0000-0000-0000-000000000007'::uuid, 'Gale',  'Seven',  '1990-01-01'::date, 'Male',   'Toronto', 'verified'),
            ('T08', '00000000-0000-0000-0000-000000000008'::uuid, '10000000-0000-0000-0000-000000000008'::uuid, 'Hana',  'Eight',  '1990-01-01'::date, 'Female', 'Toronto', 'unverified'),
            ('T09', '00000000-0000-0000-0000-000000000009'::uuid, '10000000-0000-0000-0000-000000000009'::uuid, 'Ivan',  'Nine',   '1990-01-01'::date, 'Male',   'Toronto', 'unverified'),
            ('T10', '00000000-0000-0000-0000-000000000010'::uuid, '10000000-0000-0000-0000-000000000010'::uuid, 'Jude',  'Ten',    '1990-01-01'::date, 'Female', 'Toronto', 'unverified'),
            ('T11', '00000000-0000-0000-0000-000000000011'::uuid, '10000000-0000-0000-0000-000000000011'::uuid, 'Kira',  'Eleven', '1990-01-01'::date, 'Female', 'Toronto', 'unverified'),
            ('T12', '00000000-0000-0000-0000-000000000012'::uuid, '10000000-0000-0000-0000-000000000012'::uuid, 'Liam',  'Twelve', '1990-01-01'::date, 'Male',   'Toronto', 'unverified'),
            ('T13', '00000000-0000-0000-0000-000000000013'::uuid, '10000000-0000-0000-0000-000000000013'::uuid, NULL,    NULL,     NULL,               NULL,     NULL,      'unverified')
    ),
    synth_private (auth_id, phone) AS (
        VALUES
            ('10000000-0000-0000-0000-000000000001'::uuid, '416-555-0101'),
            ('10000000-0000-0000-0000-000000000002'::uuid, '416-555-0102'),
            -- T03: missing private phone row
            ('10000000-0000-0000-0000-000000000004'::uuid, '   '),
            ('10000000-0000-0000-0000-000000000005'::uuid, '416-555-0105'),
            ('10000000-0000-0000-0000-000000000006'::uuid, '416-555-0106'),
            ('10000000-0000-0000-0000-000000000007'::uuid, '416-555-0107'),
            ('10000000-0000-0000-0000-000000000008'::uuid, '416-555-0108'),
            ('10000000-0000-0000-0000-000000000009'::uuid, '416-555-0109'),
            ('10000000-0000-0000-0000-000000000010'::uuid, '416-555-0110'),
            ('10000000-0000-0000-0000-000000000011'::uuid, '416-555-0111'),
            ('10000000-0000-0000-0000-000000000012'::uuid, '416-555-0112')
            -- T13: missing private phone row
    ),
    synth_media (profile_id, type, media_context, status, deleted_at) AS (
        VALUES
            ('00000000-0000-0000-0000-000000000001'::uuid, 'image', 'profile', 'ready',           NULL::timestamptz),
            ('00000000-0000-0000-0000-000000000002'::uuid, 'image', 'profile', 'ready',           NULL::timestamptz),
            ('00000000-0000-0000-0000-000000000003'::uuid, 'image', 'profile', 'ready',           NULL::timestamptz),
            ('00000000-0000-0000-0000-000000000004'::uuid, 'image', 'profile', 'ready',           NULL::timestamptz),
            ('00000000-0000-0000-0000-000000000005'::uuid, 'image', 'profile', 'ready',           NULL::timestamptz),
            ('00000000-0000-0000-0000-000000000006'::uuid, 'image', 'profile', 'ready',           NULL::timestamptz),
            -- T07: no media rows
            ('00000000-0000-0000-0000-000000000008'::uuid, 'image', 'vehicle', 'ready',           NULL::timestamptz),
            ('00000000-0000-0000-0000-000000000009'::uuid, 'video', 'profile', 'ready',           NULL::timestamptz),
            ('00000000-0000-0000-0000-000000000010'::uuid, 'audio', 'profile', 'ready',           NULL::timestamptz),
            ('00000000-0000-0000-0000-000000000011'::uuid, 'image', 'profile', 'ready',           '2026-12-25 00:00:00+00'::timestamptz),
            ('00000000-0000-0000-0000-000000000012'::uuid, 'image', 'profile', 'awaiting_upload', NULL::timestamptz)
    )
    SELECT
        p.case_code,
        p.verification_status,
        (
            NULLIF(btrim(p.first_name), '') IS NOT NULL
            AND NULLIF(btrim(p.last_name), '') IS NOT NULL
            AND p.birth_date IS NOT NULL
            AND NULLIF(btrim(p.gender), '') IS NOT NULL
            AND NULLIF(btrim(p.city), '') IS NOT NULL
            AND EXISTS (
                SELECT 1 FROM synth_private ppi
                WHERE ppi.auth_id = p.auth_id
                  AND NULLIF(btrim(ppi.phone), '') IS NOT NULL
            )
            AND EXISTS (
                SELECT 1 FROM synth_media m
                WHERE m.profile_id = p.id
                  AND m.type = 'image'
                  AND m.media_context = 'profile'
                  AND m.status = 'ready'
                  AND m.deleted_at IS NULL
            )
        ) AS is_eligible
    FROM synth_profiles p;

    -- TEST 6 [B]: Eligible synthetic profiles (exact set = {T01, T02})
    SELECT count(*), COALESCE(bool_and(is_eligible = true), false)
    INTO v_cnt_a, v_bool_all
    FROM _ch009642_synth_eval
    WHERE case_code IN ('T01', 'T02');

    SELECT count(*) INTO v_cnt_b FROM _ch009642_synth_eval WHERE is_eligible = true;

    INSERT INTO _ch009642_test_results VALUES (
        6, 'B: Synthetic Predicate',
        'Eligible profiles satisfy all seven requirements',
        CASE WHEN v_cnt_a = 2 AND v_bool_all AND v_cnt_b = 2 THEN 'PASS' ELSE 'FAIL' END,
        format('expected_fixtures=%s, all_true=%s, total_eligible=%s', v_cnt_a, v_bool_all, v_cnt_b)
    );

    -- TEST 7 [B]: Incomplete synthetic profiles (exact set = {T03..T13})
    SELECT count(*), COALESCE(bool_and(is_eligible = false), false)
    INTO v_cnt_a, v_bool_all
    FROM _ch009642_synth_eval
    WHERE case_code IN ('T03','T04','T05','T06','T07','T08','T09','T10','T11','T12','T13');

    SELECT count(*) INTO v_cnt_b FROM _ch009642_synth_eval WHERE is_eligible = false;

    INSERT INTO _ch009642_test_results VALUES (
        7, 'B: Synthetic Predicate',
        'Incomplete profiles fail at least one requirement',
        CASE WHEN v_cnt_a = 11 AND v_bool_all AND v_cnt_b = 11 THEN 'PASS' ELSE 'FAIL' END,
        format('expected_fixtures=%s, all_false=%s, total_incomplete=%s', v_cnt_a, v_bool_all, v_cnt_b)
    );

    -- TEST 8 [B]: Disjointness and zero NULL evaluations
    SELECT
        count(*) FILTER (WHERE is_eligible = true),
        count(*) FILTER (WHERE is_eligible = false),
        count(*),
        count(*) FILTER (WHERE is_eligible IS NULL)
    INTO v_cnt_a, v_cnt_b, v_cnt_c, v_cnt_null
    FROM _ch009642_synth_eval;

    INSERT INTO _ch009642_test_results VALUES (
        8, 'B: Synthetic Predicate',
        'Eligible and incomplete sets do not overlap (zero NULLs)',
        CASE WHEN v_cnt_c = 13 AND v_cnt_null = 0 AND (v_cnt_a + v_cnt_b = v_cnt_c) THEN 'PASS' ELSE 'FAIL' END,
        format('null_eval=%s, eligible=%s, incomplete=%s, total=%s', v_cnt_null, v_cnt_a, v_cnt_b, v_cnt_c)
    );

    -- TEST 9 [B]: Live aggregate partition on public.talent_base (zero NULLs)
    SELECT
        count(*) FILTER (WHERE is_elig = true),
        count(*) FILTER (WHERE is_elig = false),
        count(*),
        count(*) FILTER (WHERE is_elig IS NULL)
    INTO v_cnt_a, v_cnt_b, v_cnt_c, v_cnt_null
    FROM (
        SELECT
            (
                NULLIF(btrim(p.first_name), '') IS NOT NULL
                AND NULLIF(btrim(p.last_name), '') IS NOT NULL
                AND p.birth_date IS NOT NULL
                AND NULLIF(btrim(p.gender), '') IS NOT NULL
                AND NULLIF(btrim(p.city), '') IS NOT NULL
                AND EXISTS (
                    SELECT 1 FROM public.profile_private_info ppi
                    WHERE ppi.auth_id = p.auth_id
                      AND NULLIF(btrim(ppi.phone), '') IS NOT NULL
                )
                AND EXISTS (
                    SELECT 1 FROM public.media m
                    WHERE m.profile_id = p.id
                      AND m.type = 'image'
                      AND m.media_context = 'profile'
                      AND m.status = 'ready'
                      AND m.deleted_at IS NULL
                )
            ) AS is_elig
        FROM public.talent_base p
    ) live_eval;

    INSERT INTO _ch009642_test_results VALUES (
        9, 'B: Synthetic Predicate',
        'Eligible + incomplete equals all registrations (live aggregate)',
        CASE WHEN v_cnt_null = 0 AND (v_cnt_a + v_cnt_b) = v_cnt_c THEN 'PASS' ELSE 'FAIL' END,
        format('live eligible=%s, incomplete=%s, all=%s, null_eval=%s', v_cnt_a, v_cnt_b, v_cnt_c, v_cnt_null)
    );

    -- TEST 10 [B]: Missing private phone (T03) and blank private phone (T04)
    SELECT count(*), COALESCE(bool_and(is_eligible = false), false)
    INTO v_cnt_a, v_bool_all
    FROM _ch009642_synth_eval
    WHERE case_code IN ('T03', 'T04');

    INSERT INTO _ch009642_test_results VALUES (
        10, 'B: Synthetic Predicate',
        'Missing private phone (T03) and blank private phone (T04) are incomplete',
        CASE WHEN v_cnt_a = 2 AND v_bool_all THEN 'PASS' ELSE 'FAIL' END,
        format('fixtures_found=%s/2, all_incomplete=%s', v_cnt_a, v_bool_all)
    );

    -- TEST 11 [B]: Missing Gender (T05) and blank City (T06)
    SELECT count(*), COALESCE(bool_and(is_eligible = false), false)
    INTO v_cnt_a, v_bool_all
    FROM _ch009642_synth_eval
    WHERE case_code IN ('T05', 'T06');

    INSERT INTO _ch009642_test_results VALUES (
        11, 'B: Synthetic Predicate',
        'Missing Gender (T05) and blank City (T06) are incomplete',
        CASE WHEN v_cnt_a = 2 AND v_bool_all THEN 'PASS' ELSE 'FAIL' END,
        format('fixtures_found=%s/2, all_incomplete=%s', v_cnt_a, v_bool_all)
    );

    -- TEST 12 [B]: Missing profile photograph (T07)
    SELECT count(*), COALESCE(bool_and(is_eligible = false), false)
    INTO v_cnt_a, v_bool_all
    FROM _ch009642_synth_eval
    WHERE case_code = 'T07';

    INSERT INTO _ch009642_test_results VALUES (
        12, 'B: Synthetic Predicate',
        'Missing profile photograph (T07) is incomplete',
        CASE WHEN v_cnt_a = 1 AND v_bool_all THEN 'PASS' ELSE 'FAIL' END,
        format('fixtures_found=%s/1, incomplete=%s', v_cnt_a, v_bool_all)
    );

    -- TEST 13 [B]: Vehicle-only photograph (T08)
    SELECT count(*), COALESCE(bool_and(is_eligible = false), false)
    INTO v_cnt_a, v_bool_all
    FROM _ch009642_synth_eval
    WHERE case_code = 'T08';

    INSERT INTO _ch009642_test_results VALUES (
        13, 'B: Synthetic Predicate',
        'Vehicle-only photograph (T08) does not qualify',
        CASE WHEN v_cnt_a = 1 AND v_bool_all THEN 'PASS' ELSE 'FAIL' END,
        format('fixtures_found=%s/1, incomplete=%s', v_cnt_a, v_bool_all)
    );

    -- TEST 14 [B]: Video-only (T09) and audio-only (T10) media
    SELECT count(*), COALESCE(bool_and(is_eligible = false), false)
    INTO v_cnt_a, v_bool_all
    FROM _ch009642_synth_eval
    WHERE case_code IN ('T09', 'T10');

    INSERT INTO _ch009642_test_results VALUES (
        14, 'B: Synthetic Predicate',
        'Video-only (T09) and audio-only (T10) media do not qualify',
        CASE WHEN v_cnt_a = 2 AND v_bool_all THEN 'PASS' ELSE 'FAIL' END,
        format('fixtures_found=%s/2, all_incomplete=%s', v_cnt_a, v_bool_all)
    );

    -- TEST 15 [B]: Soft-deleted (T11) and non-ready (T12) photos
    SELECT count(*), COALESCE(bool_and(is_eligible = false), false)
    INTO v_cnt_a, v_bool_all
    FROM _ch009642_synth_eval
    WHERE case_code IN ('T11', 'T12');

    INSERT INTO _ch009642_test_results VALUES (
        15, 'B: Synthetic Predicate',
        'Soft-deleted (T11) and non-ready (T12) photos do not qualify',
        CASE WHEN v_cnt_a = 2 AND v_bool_all THEN 'PASS' ELSE 'FAIL' END,
        format('fixtures_found=%s/2, all_incomplete=%s', v_cnt_a, v_bool_all)
    );

    -- TEST 16 [B]: Complete unverified (T02) is eligible AND entirely incomplete (T13) is incomplete
    SELECT count(*), COALESCE(bool_and(is_eligible = true AND verification_status = 'unverified'), false)
    INTO v_cnt_a, v_bool_all
    FROM _ch009642_synth_eval
    WHERE case_code = 'T02';

    SELECT count(*), COALESCE(bool_and(is_eligible = false), false)
    INTO v_cnt_b, v_pass_flag
    FROM _ch009642_synth_eval
    WHERE case_code = 'T13';

    INSERT INTO _ch009642_test_results VALUES (
        16, 'B: Synthetic Predicate',
        'Complete unverified (T02) is eligible; entirely incomplete (T13) is incomplete',
        CASE WHEN v_cnt_a = 1 AND v_bool_all AND v_cnt_b = 1 AND v_pass_flag THEN 'PASS' ELSE 'FAIL' END,
        format('T02_ok=%s (found=%s), T13_ok=%s (found=%s)', v_bool_all, v_cnt_a, v_pass_flag, v_cnt_b)
    );

    -- -------------------------------------------------------------------------
    -- TEST 17 [A]: Public mode verification protection (checked against actual
    --              live verified count — prevents zero-row false positives)
    -- -------------------------------------------------------------------------
    SELECT
        count(*)::integer,
        count(*) FILTER (WHERE verification_status <> 'verified')::integer,
        COALESCE(MAX(total_count), 0),
        COALESCE(array_agg(id::text), ARRAY[]::text[])
    INTO v_pub_rows, v_pub_unverified, v_pub_total, v_pub_ids
    FROM public.search_talents(p_mode => 'public', p_limit => 200, p_offset => 0);

    SELECT count(*)::integer INTO v_cnt_a
    FROM public.search_talents(p_mode => 'public', p_verification_status => ARRAY['unverified']::text[], p_limit => 200);

    SELECT count(*)::integer INTO v_cnt_b
    FROM public.search_talents(p_mode => 'public', p_verification_status => ARRAY['verified']::text[], p_limit => 200);

    IF v_live_verified_cnt = 0 THEN
        INSERT INTO _ch009642_test_results VALUES (
            17, 'A: Actual RPC Execution',
            'Public mode verification protection preserved',
            'SKIP',
            format('0 verified talents in live DB; cannot confirm non-empty verified return (unverified_filter_rows=%s)', v_cnt_a)
        );
    ELSE
        v_pass_flag :=
            v_pub_rows = v_live_verified_cnt
            AND v_pub_total = v_live_verified_cnt
            AND v_pub_unverified = 0
            AND v_cnt_a = 0
            AND v_cnt_b = v_live_verified_cnt;

        INSERT INTO _ch009642_test_results VALUES (
            17, 'A: Actual RPC Execution',
            'Public mode verification protection preserved',
            CASE WHEN v_pass_flag THEN 'PASS' ELSE 'FAIL' END,
            format('live_verified=%s, pub_rows=%s, pub_total=%s, unverified_leaked=%s, unverified_filter=%s, verified_filter=%s',
                   v_live_verified_cnt, v_pub_rows, v_pub_total, v_pub_unverified, v_cnt_a, v_cnt_b)
        );
    END IF;

    -- -------------------------------------------------------------------------
    -- TEST 18 [D / A]: Exact total_count for every eligibility mode (Admin RPC)
    -- -------------------------------------------------------------------------
    IF v_is_admin_session THEN
        SELECT COALESCE(MAX(total_count), 0)::integer INTO v_cnt_a FROM public.search_talents(p_mode => 'admin', p_eligibility => 'eligible',   p_limit => 50, p_offset => 0);
        SELECT COALESCE(MAX(total_count), 0)::integer INTO v_cnt_b FROM public.search_talents(p_mode => 'admin', p_eligibility => 'incomplete', p_limit => 50, p_offset => 0);
        SELECT COALESCE(MAX(total_count), 0)::integer INTO v_cnt_c FROM public.search_talents(p_mode => 'admin', p_eligibility => 'all',        p_limit => 50, p_offset => 0);
        SELECT count(*)::integer INTO v_cnt_expected FROM public.talent_base;
        INSERT INTO _ch009642_test_results VALUES (
            18, 'A: Actual RPC Execution',
            'Exact total_count for every eligibility mode (Admin RPC)',
            CASE WHEN v_cnt_a + v_cnt_b = v_cnt_c AND v_cnt_c = v_cnt_expected THEN 'PASS' ELSE 'FAIL' END,
            format('eligible=%s, incomplete=%s, all=%s, talent_base=%s', v_cnt_a, v_cnt_b, v_cnt_c, v_cnt_expected)
        );
    ELSE
        INSERT INTO _ch009642_test_results VALUES (
            18, 'D: Admin Session Required',
            'Exact total_count for every eligibility mode (Admin RPC)',
            'SKIP',
            'Requires authenticated Admin JWT; auth guard verified in Test 5 and never weakened'
        );
    END IF;

    -- -------------------------------------------------------------------------
    -- TEST 19 [A]: Pagination and deterministic ordering (requires actual
    --              page-2 row to assert NULL total_count; SKIP if < 2 verified)
    -- -------------------------------------------------------------------------
    SELECT COALESCE(array_agg(id::text), ARRAY[]::text[]) INTO v_order_a
    FROM public.search_talents(p_mode => 'public', p_limit => 10, p_offset => 0);

    SELECT COALESCE(array_agg(id::text), ARRAY[]::text[]) INTO v_order_b
    FROM public.search_talents(p_mode => 'public', p_limit => 10, p_offset => 0);

    SELECT count(*)::integer, MAX(total_count)
    INTO v_pub_page2_rows, v_pub_page2_tc
    FROM public.search_talents(p_mode => 'public', p_limit => 1, p_offset => 1);

    IF v_live_verified_cnt < 2 THEN
        INSERT INTO _ch009642_test_results VALUES (
            19, 'A: Actual RPC Execution',
            'Pagination (page-2 NULL total_count) and deterministic ordering',
            'SKIP',
            format('Only %s verified talent(s) in live DB (< 2 required for a non-empty page 2); deterministic_page1=%s',
                   v_live_verified_cnt, (v_order_a = v_order_b AND cardinality(v_order_a) = v_live_verified_cnt))
        );
    ELSE
        v_pass_flag :=
            v_order_a = v_order_b
            AND cardinality(v_order_a) = LEAST(v_live_verified_cnt, 10)
            AND v_pub_page2_rows = 1
            AND v_pub_page2_tc IS NULL;

        INSERT INTO _ch009642_test_results VALUES (
            19, 'A: Actual RPC Execution',
            'Pagination (page-2 NULL total_count) and deterministic ordering',
            CASE WHEN v_pass_flag THEN 'PASS' ELSE 'FAIL' END,
            format('deterministic=%s, page2_rows=%s, page2_total_count_is_null=%s',
                   (v_order_a = v_order_b), v_pub_page2_rows, (v_pub_page2_tc IS NULL))
        );
    END IF;

    -- -------------------------------------------------------------------------
    -- TEST 20 [D / A]: Combined eligibility and verification filters (Admin RPC)
    -- -------------------------------------------------------------------------
    IF v_is_admin_session THEN
        SELECT count(*)::integer INTO v_cnt_a
        FROM public.search_talents(
            p_mode => 'admin',
            p_eligibility => 'eligible',
            p_verification_status => ARRAY['unverified']::text[],
            p_limit => 200
        );
        SELECT count(*)::integer INTO v_cnt_expected
        FROM public.talent_base p
        WHERE p.verification_status = 'unverified'
          AND NULLIF(btrim(p.first_name), '') IS NOT NULL
          AND NULLIF(btrim(p.last_name), '') IS NOT NULL
          AND p.birth_date IS NOT NULL
          AND NULLIF(btrim(p.gender), '') IS NOT NULL
          AND NULLIF(btrim(p.city), '') IS NOT NULL
          AND EXISTS (SELECT 1 FROM public.profile_private_info ppi WHERE ppi.auth_id = p.auth_id AND NULLIF(btrim(ppi.phone), '') IS NOT NULL)
          AND EXISTS (SELECT 1 FROM public.media m WHERE m.profile_id = p.id AND m.type = 'image' AND m.media_context = 'profile' AND m.status = 'ready' AND m.deleted_at IS NULL);

        INSERT INTO _ch009642_test_results VALUES (
            20, 'A: Actual RPC Execution',
            'Combined eligibility and verification filters (Admin RPC)',
            CASE WHEN v_cnt_a = v_cnt_expected THEN 'PASS' ELSE 'FAIL' END,
            format('rpc_rows=%s, expected=%s', v_cnt_a, v_cnt_expected)
        );
    ELSE
        INSERT INTO _ch009642_test_results VALUES (
            20, 'D: Admin Session Required',
            'Combined eligibility and verification filters (Admin RPC)',
            'SKIP',
            'Requires authenticated Admin JWT; auth guard verified in Test 5 and never weakened'
        );
    END IF;

    -- -------------------------------------------------------------------------
    -- TEST 21 [E]: Smoke execution of existing filter parameters
    -- -------------------------------------------------------------------------
    PERFORM 1 FROM public.search_talents(p_mode => 'public', p_gender => ARRAY['Female']::text[], p_limit => 5);
    PERFORM 1 FROM public.search_talents(p_mode => 'public', p_city => ARRAY['Toronto']::text[], p_limit => 5);
    PERFORM 1 FROM public.search_talents(p_mode => 'public', p_has_vehicle => true, p_limit => 5);
    PERFORM 1 FROM public.search_talents(p_mode => 'public', p_has_vehicle => false, p_limit => 5);
    PERFORM 1 FROM public.search_talents(p_mode => 'public', p_availability => ARRAY['available']::text[], p_limit => 5);

    INSERT INTO _ch009642_test_results VALUES (
        21, 'E: Smoke Execution',
        'Existing filter parameters execute without runtime error (smoke only)',
        'PASS',
        'Smoke execution only (does not assert row counts): gender, city, vehicle true/false, availability executed cleanly'
    );

    -- -------------------------------------------------------------------------
    -- TEST 22 [A]: Invalid p_eligibility rejected (22023) & NULL p_eligibility normalized
    -- -------------------------------------------------------------------------
    v_pass_flag := true;
    FOREACH v_err_msg IN ARRAY ARRAY['invalid', '', 'ELIGIBLE', 'pending'] LOOP
        v_raised_22023 := false;
        BEGIN
            PERFORM 1 FROM public.search_talents(p_mode => 'public', p_eligibility => v_err_msg, p_limit => 1);
        EXCEPTION WHEN SQLSTATE '22023' THEN
            v_raised_22023 := true;
        END;
        IF NOT v_raised_22023 THEN
            v_pass_flag := false;
        END IF;
    END LOOP;

    SELECT count(*)::integer INTO v_null_elig_rows
    FROM public.search_talents(p_mode => 'public', p_eligibility => NULL, p_limit => 200);

    v_pass_flag := v_pass_flag AND (v_null_elig_rows = v_pub_rows);

    INSERT INTO _ch009642_test_results VALUES (
        22, 'A: Actual RPC Execution',
        'Invalid p_eligibility raises 22023 and NULL p_eligibility normalizes to eligible',
        CASE WHEN v_pass_flag THEN 'PASS' ELSE 'FAIL' END,
        format('invalid_values_rejected_22023=true, null_elig_rows=%s (expected %s)', v_null_elig_rows, v_pub_rows)
    );

    -- -------------------------------------------------------------------------
    -- TEST 23 [C]: No additional private fields exposed in return contract
    -- -------------------------------------------------------------------------
    v_pass_flag := NOT (
        v_col_names && ARRAY[
            'phone', 'street_address', 'unit_number', 'postal_code',
            'contact_email', 'contact_phone', 'birth_date'
        ]::text[]
    );

    INSERT INTO _ch009642_test_results VALUES (
        23, 'C: Catalog Metadata',
        'No additional private fields exposed in return contract',
        CASE WHEN v_pass_flag THEN 'PASS' ELSE 'FAIL' END,
        'Verified talent_search_contract excludes phone, address, postal_code, contact_email, contact_phone, and birth_date'
    );

    -- -------------------------------------------------------------------------
    -- TEST 24 [A]: Security regression — NULL p_mode + eligible matches public mode
    -- -------------------------------------------------------------------------
    SELECT COALESCE(array_agg(id::text), ARRAY[]::text[]), COALESCE(MAX(total_count), 0)
    INTO v_null_mode_ids, v_null_mode_total
    FROM public.search_talents(p_mode => NULL, p_eligibility => 'eligible', p_limit => 200, p_offset => 0);

    v_pass_flag :=
        v_null_mode_ids = v_pub_ids
        AND v_null_mode_total = v_pub_total;

    INSERT INTO _ch009642_test_results VALUES (
        24, 'A: Actual RPC Execution',
        'Security regression: NULL p_mode + eligible matches public mode identically',
        CASE WHEN v_pass_flag THEN 'PASS' ELSE 'FAIL' END,
        format('null_mode_total=%s, pub_total=%s, ids_identical=%s',
               v_null_mode_total, v_pub_total, (v_null_mode_ids = v_pub_ids))
    );

    -- -------------------------------------------------------------------------
    -- TEST 25 [A]: Security regression — NULL p_mode + incomplete rejected (42501)
    -- -------------------------------------------------------------------------
    v_raised_42501 := false;
    BEGIN
        PERFORM 1 FROM public.search_talents(p_mode => NULL, p_eligibility => 'incomplete', p_limit => 1);
    EXCEPTION WHEN SQLSTATE '42501' THEN
        v_raised_42501 := true;
    END;

    INSERT INTO _ch009642_test_results VALUES (
        25, 'A: Actual RPC Execution',
        'Security regression: NULL p_mode + incomplete rejected with 42501',
        CASE WHEN v_raised_42501 THEN 'PASS' ELSE 'FAIL' END,
        CASE WHEN v_raised_42501 THEN 'Rejected with SQLSTATE 42501' ELSE 'NOT rejected with 42501' END
    );

    -- -------------------------------------------------------------------------
    -- TEST 26 [A]: Security regression — NULL p_mode + all rejected (42501)
    -- -------------------------------------------------------------------------
    v_raised_42501 := false;
    BEGIN
        PERFORM 1 FROM public.search_talents(p_mode => NULL, p_eligibility => 'all', p_limit => 1);
    EXCEPTION WHEN SQLSTATE '42501' THEN
        v_raised_42501 := true;
    END;

    INSERT INTO _ch009642_test_results VALUES (
        26, 'A: Actual RPC Execution',
        'Security regression: NULL p_mode + all rejected with 42501',
        CASE WHEN v_raised_42501 THEN 'PASS' ELSE 'FAIL' END,
        CASE WHEN v_raised_42501 THEN 'Rejected with SQLSTATE 42501' ELSE 'NOT rejected with 42501' END
    );

    -- -------------------------------------------------------------------------
    -- TEST 27 [A]: Security regression — invalid p_mode + eligible matches public
    -- -------------------------------------------------------------------------
    SELECT COALESCE(array_agg(id::text), ARRAY[]::text[]), COALESCE(MAX(total_count), 0)
    INTO v_inv_mode_ids, v_inv_mode_total
    FROM public.search_talents(p_mode => 'bogus_mode', p_eligibility => 'eligible', p_limit => 200, p_offset => 0);

    v_pass_flag :=
        v_inv_mode_ids = v_pub_ids
        AND v_inv_mode_total = v_pub_total;

    INSERT INTO _ch009642_test_results VALUES (
        27, 'A: Actual RPC Execution',
        'Security regression: invalid p_mode + eligible matches public mode (no admin access)',
        CASE WHEN v_pass_flag THEN 'PASS' ELSE 'FAIL' END,
        format('invalid_mode_total=%s, pub_total=%s, ids_identical=%s',
               v_inv_mode_total, v_pub_total, (v_inv_mode_ids = v_pub_ids))
    );

    -- -------------------------------------------------------------------------
    -- TEST 28 [A]: Security regression — invalid p_mode + incomplete / all rejected (42501)
    -- -------------------------------------------------------------------------
    v_pass_flag := true;
    FOREACH v_err_msg IN ARRAY ARRAY['incomplete', 'all'] LOOP
        v_raised_42501 := false;
        BEGIN
            PERFORM 1 FROM public.search_talents(p_mode => 'bogus_mode', p_eligibility => v_err_msg, p_limit => 1);
        EXCEPTION WHEN SQLSTATE '42501' THEN
            v_raised_42501 := true;
        END;
        IF NOT v_raised_42501 THEN
            v_pass_flag := false;
        END IF;
    END LOOP;

    INSERT INTO _ch009642_test_results VALUES (
        28, 'A: Actual RPC Execution',
        'Security regression: invalid p_mode + incomplete/all rejected with 42501',
        CASE WHEN v_pass_flag THEN 'PASS' ELSE 'FAIL' END,
        CASE WHEN v_pass_flag THEN 'Both incomplete and all rejected with SQLSTATE 42501' ELSE 'Failed to reject with 42501' END
    );

    -- -------------------------------------------------------------------------
    -- TEST 29 [A]: Security regression — public mode + incomplete/all rejected (42501)
    --              and public mode + mixed verification filter returns verified only
    -- -------------------------------------------------------------------------
    v_pass_flag := true;
    FOREACH v_err_msg IN ARRAY ARRAY['incomplete', 'all'] LOOP
        v_raised_42501 := false;
        BEGIN
            PERFORM 1 FROM public.search_talents(p_mode => 'public', p_eligibility => v_err_msg, p_limit => 1);
        EXCEPTION WHEN SQLSTATE '42501' THEN
            v_raised_42501 := true;
        END;
        IF NOT v_raised_42501 THEN
            v_pass_flag := false;
        END IF;
    END LOOP;

    SELECT count(*)::integer, count(*) FILTER (WHERE verification_status <> 'verified')::integer
    INTO v_cnt_a, v_cnt_b
    FROM public.search_talents(
        p_mode => 'public',
        p_verification_status => ARRAY['verified', 'unverified']::text[],
        p_limit => 200
    );

    v_pass_flag := v_pass_flag AND (v_cnt_a = v_live_verified_cnt) AND (v_cnt_b = 0);

    INSERT INTO _ch009642_test_results VALUES (
        29, 'A: Actual RPC Execution',
        'Security regression: public mode blocks incomplete/all (42501) & mixed verif returns verified only',
        CASE WHEN v_pass_flag THEN 'PASS' ELSE 'FAIL' END,
        format('public_incomplete_all_42501=true, mixed_verif_rows=%s (expected %s), unverified_leaked=%s',
               v_cnt_a, v_live_verified_cnt, v_cnt_b)
    );
END;
$tests$;

-- Return summary table (PASS / FAIL / SKIP with category — zero PII)
SELECT test_no, category, test_name, status, detail
FROM _ch009642_test_results
ORDER BY test_no;

ROLLBACK;
