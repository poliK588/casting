-- =============================================================================
-- MIGRATION: CH-009.6.4.2 — Add Casting Search Eligibility Filter to search_talents
-- Version  : 20261228
-- Target   : public.search_talents (38-arg -> 39-arg atomic replacement)
-- Contract : public.talent_search_contract (29-col VIEW — untouched)
--
-- BUSINESS RULES:
--   A Talent satisfies casting search eligibility when ALL seven requirements hold:
--     1. NULLIF(btrim(p.first_name), '') IS NOT NULL
--     2. NULLIF(btrim(p.last_name), '')  IS NOT NULL
--     3. p.birth_date IS NOT NULL
--     4. NULLIF(btrim(p.gender), '')     IS NOT NULL
--     5. NULLIF(btrim(p.city), '')       IS NOT NULL
--     6. EXISTS valid private phone in public.profile_private_info (by auth_id)
--     7. EXISTS valid profile photo in public.media:
--          profile_id = p.id, type = 'image', media_context = 'profile',
--          status = 'ready', deleted_at IS NULL
--
-- PARAMETERS:
--   Preserves all 38 existing parameters (names, types, positions, defaults)
--   and appends parameter #39:
--     p_eligibility text DEFAULT 'eligible'::text
--   Supported Admin values: 'eligible', 'incomplete', 'all'
--   Invalid values raise SQLSTATE 22023.
--   Non-admin callers cannot select 'incomplete' or 'all' (raises SQLSTATE 42501),
--   and public-mode visibility/verification restrictions remain unchanged.
--
-- SAFETY:
--   - Single atomic transaction; NO CASCADE; NEVER drops talent_search_contract.
--   - Preflight verifies exact live 38-arg baseline signature, MD5 hash
--     (062c7e5e21445a61368dc552611cbdca), 29-col contract VIEW, and zero
--     incoming dependencies before replacing the function.
--   - Restores exact owner (postgres) and EXECUTE grants (postgres, authenticated,
--     service_role; revoked from PUBLIC, anon).
--   - Post-migration assertions verify single 39-arg overload and schema reload.
-- =============================================================================

BEGIN;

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

-- -----------------------------------------------------------------------------
-- 4. Post-migration assertions (abort entire transaction on any mismatch)
-- -----------------------------------------------------------------------------
DO $verify$
DECLARE
    v_overloads         integer;
    v_oid               oid;
    v_view_oid          oid;
    v_view_relkind      text;
    v_view_owner        text;
    v_view_acl_summary  text[];
    v_attr_count        integer;
    v_expected_39_args  text;
    v_actual_args       text;
BEGIN
    -- Verify contract VIEW untouched (relkind='v', owner=postgres, 29 cols, ACL)
    SELECT c.oid, c.relkind::text, pg_catalog.pg_get_userbyid(c.relowner)
    INTO v_view_oid, v_view_relkind, v_view_owner
    FROM pg_catalog.pg_class c
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = 'talent_search_contract';

    IF v_view_oid IS NULL OR v_view_relkind <> 'v' THEN
        RAISE EXCEPTION 'Migration failed: talent_search_contract is not a regular VIEW (relkind=%)',
            COALESCE(v_view_relkind, '(missing)');
    END IF;

    IF v_view_owner <> 'postgres' THEN
        RAISE EXCEPTION 'Migration failed: talent_search_contract owner is %, expected postgres', v_view_owner;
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
        RAISE EXCEPTION 'Migration failed: talent_search_contract ACL mismatch (%)', v_view_acl_summary;
    END IF;

    SELECT count(*)
    INTO v_attr_count
    FROM pg_catalog.pg_attribute a
    WHERE a.attrelid = v_view_oid
      AND a.attnum > 0
      AND NOT a.attisdropped;

    IF v_attr_count <> 29 THEN
        RAISE EXCEPTION 'Migration failed: talent_search_contract expected 29 columns, found %', v_attr_count;
    END IF;

    -- Verify exactly 1 overload of public.search_talents (zero ambiguity)
    SELECT count(*)
    INTO v_overloads
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'search_talents';

    IF v_overloads <> 1 THEN
        RAISE EXCEPTION 'Migration failed: expected exactly 1 search_talents overload, found %', v_overloads;
    END IF;

    SELECT p.oid
    INTO v_oid
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'search_talents'
    ORDER BY p.oid
    LIMIT 1;

    v_expected_39_args :=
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
        || 'p_has_vehicle_photo boolean, p_eligibility text';

    v_actual_args := pg_catalog.pg_get_function_identity_arguments(v_oid);

    IF v_actual_args <> v_expected_39_args THEN
        RAISE EXCEPTION 'Migration failed: 39-parameter signature mismatch';
    END IF;

    IF (SELECT pronargs FROM pg_catalog.pg_proc WHERE oid = v_oid) <> 39 THEN
        RAISE EXCEPTION 'Migration failed: expected 39 parameters';
    END IF;

    IF pg_catalog.pg_get_function_result(v_oid) <> 'SETOF talent_search_contract' THEN
        RAISE EXCEPTION 'Migration failed: return type mismatch';
    END IF;

    IF NOT (SELECT prosecdef FROM pg_catalog.pg_proc WHERE oid = v_oid) THEN
        RAISE EXCEPTION 'Migration failed: SECURITY DEFINER missing';
    END IF;

    IF (SELECT provolatile::text FROM pg_catalog.pg_proc WHERE oid = v_oid) <> 's' THEN
        RAISE EXCEPTION 'Migration failed: expected STABLE volatility';
    END IF;

    IF (SELECT proconfig FROM pg_catalog.pg_proc WHERE oid = v_oid)
       IS DISTINCT FROM ARRAY['search_path=public']::text[] THEN
        RAISE EXCEPTION 'Migration failed: search_path mismatch';
    END IF;

    IF pg_catalog.pg_get_userbyid((SELECT proowner FROM pg_catalog.pg_proc WHERE oid = v_oid)) <> 'postgres' THEN
        RAISE EXCEPTION 'Migration failed: owner is not postgres';
    END IF;

    IF NOT has_function_privilege('postgres', v_oid, 'EXECUTE')
       OR NOT has_function_privilege('service_role', v_oid, 'EXECUTE')
       OR NOT has_function_privilege('authenticated', v_oid, 'EXECUTE') THEN
        RAISE EXCEPTION 'Migration failed: missing required EXECUTE grant';
    END IF;

    IF has_function_privilege('anon', v_oid, 'EXECUTE') THEN
        RAISE EXCEPTION 'Migration failed: anon must not have EXECUTE';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM pg_catalog.pg_proc p,
             LATERAL pg_catalog.aclexplode(COALESCE(p.proacl, pg_catalog.acldefault('f', p.proowner))) acl
        WHERE p.oid = v_oid
          AND acl.grantee = 0
          AND acl.privilege_type = 'EXECUTE'
    ) THEN
        RAISE EXCEPTION 'Migration failed: PUBLIC must not have EXECUTE';
    END IF;
END;
$verify$;

-- -----------------------------------------------------------------------------
-- 5. Reload PostgREST schema cache on commit
-- -----------------------------------------------------------------------------
NOTIFY pgrst, 'reload schema';

COMMIT;
