-- =============================================================================
-- DRY-RUN VERIFICATION SCRIPT — CH-009.5 Exact Result Count
-- Target migration: supabase/migrations/20261227_add_total_count_to_search_talents.sql
--
-- SAFETY GUARANTEES:
--   - Executes the exact VIEW-based forward migration SQL inside ONE transaction.
--   - Internal BEGIN, NOTIFY pgrst, and COMMIT are removed.
--   - Ends with ROLLBACK (no active COMMIT exists anywhere in this script).
--   - Does NOT disable RLS, impersonate users, or modify any talent data.
--   - Outputs ONLY aggregate counts and PASS / FAIL / SKIP statuses (no PII).
-- =============================================================================

BEGIN;

-- =============================================================================
-- MIGRATION BODY (exact copy of sections 1–4 from
-- supabase/migrations/20261227_add_total_count_to_search_talents.sql)
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Append total_count as column 29 of the existing contract VIEW in-place.
--    CREATE OR REPLACE VIEW preserves OID, owner, and relacl while appending
--    a trailing column, with zero DROP statements.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW public.talent_search_contract AS
SELECT
    id,
    first_name,
    last_name,
    role,
    age,
    gender,
    city,
    province,
    union_status,
    height_ft,
    height_in,
    weight_lbs,
    hair_color,
    hair_length,
    eye_color,
    shirt_size,
    pant_size,
    hat_size,
    shoe_size,
    transportation,
    verification_status,
    created_at,
    updated_at,
    image_url,
    fts,
    'available'::text AS status,
    0::bigint AS busy_days,
    0::bigint AS partial_days,
    0::bigint AS total_count
FROM public.talent_base
WHERE false;

-- -----------------------------------------------------------------------------
-- 2. Replace the function body (same 38-argument signature, no DROP).
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.search_talents(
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
    p_has_vehicle_photo boolean DEFAULT NULL::boolean
)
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
-- 3. Re-assert exact deployed ACLs (CREATE OR REPLACE already preserves owners
--    and ACLs; these statements are idempotent).
--    View ACL    : {postgres=arwdDxtm/postgres,service_role=arwdDxtm/postgres}
--    Function ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
-- -----------------------------------------------------------------------------
REVOKE ALL ON public.talent_search_contract FROM PUBLIC, anon, authenticated;
GRANT ALL PRIVILEGES ON public.talent_search_contract TO postgres, service_role;

REVOKE ALL ON FUNCTION public.search_talents(
    text,
    text,
    integer,
    integer,
    integer,
    integer,
    integer,
    integer,
    text[],
    text[],
    text[],
    text[],
    text[],
    text[],
    text[],
    text[],
    text[],
    text[],
    text[],
    text[],
    text[],
    uuid[],
    uuid[],
    uuid[],
    date,
    date,
    date,
    integer,
    text[],
    integer,
    integer,
    boolean,
    text[],
    text,
    integer,
    integer,
    text[],
    boolean
) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.search_talents(
    text,
    text,
    integer,
    integer,
    integer,
    integer,
    integer,
    integer,
    text[],
    text[],
    text[],
    text[],
    text[],
    text[],
    text[],
    text[],
    text[],
    text[],
    text[],
    text[],
    text[],
    uuid[],
    uuid[],
    uuid[],
    date,
    date,
    date,
    integer,
    text[],
    integer,
    integer,
    boolean,
    text[],
    text,
    integer,
    integer,
    text[],
    boolean
) TO postgres, service_role, authenticated;

-- -----------------------------------------------------------------------------
-- 4. Post-migration assertions (abort the whole transaction on any mismatch).
-- -----------------------------------------------------------------------------
DO $verify$
DECLARE
    v_overloads         integer;
    v_oid               oid;
    v_view_oid          oid;
    v_view_relkind      text;
    v_view_owner        text;
    v_view_acl_summary  text[];
    v_attrs             integer;
    v_last_name         text;
    v_last_type         text;
BEGIN
    -- Verify contract VIEW object type, owner, ACL, and columns
    SELECT c.oid, c.relkind::text, pg_catalog.pg_get_userbyid(c.relowner)
    INTO v_view_oid, v_view_relkind, v_view_owner
    FROM pg_catalog.pg_class c
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = 'talent_search_contract';

    IF v_view_oid IS NULL OR v_view_relkind <> 'v' THEN
        RAISE EXCEPTION 'talent_search_contract: expected regular VIEW (relkind=v), found %',
            COALESCE(v_view_relkind, '(missing)');
    END IF;

    IF v_view_owner <> 'postgres' THEN
        RAISE EXCEPTION 'talent_search_contract: view owner changed to %', v_view_owner;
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
        RAISE EXCEPTION 'talent_search_contract: unexpected view ACL %', v_view_acl_summary;
    END IF;

    SELECT count(*) INTO v_attrs
    FROM pg_catalog.pg_attribute a
    WHERE a.attrelid = v_view_oid
      AND a.attnum > 0
      AND NOT a.attisdropped;

    IF v_attrs <> 29 THEN
        RAISE EXCEPTION 'talent_search_contract: expected 29 columns, found %', v_attrs;
    END IF;

    SELECT a.attname, pg_catalog.format_type(a.atttypid, a.atttypmod)
    INTO v_last_name, v_last_type
    FROM pg_catalog.pg_attribute a
    WHERE a.attrelid = v_view_oid
      AND a.attnum > 0
      AND NOT a.attisdropped
    ORDER BY a.attnum DESC
    LIMIT 1;

    IF v_last_name <> 'total_count' OR v_last_type <> 'bigint' THEN
        RAISE EXCEPTION 'talent_search_contract: column 29 is % %, expected total_count bigint',
            v_last_name, v_last_type;
    END IF;

    -- Verify search_talents function signature, security, owner, and grants
    SELECT count(*) INTO v_overloads
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'search_talents';

    IF v_overloads <> 1 THEN
        RAISE EXCEPTION 'search_talents: expected exactly 1 overload, found %', v_overloads;
    END IF;

    SELECT p.oid INTO v_oid
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'search_talents'
    ORDER BY p.oid
    LIMIT 1;

    IF (SELECT pronargs FROM pg_catalog.pg_proc WHERE oid = v_oid) <> 38 THEN
        RAISE EXCEPTION 'search_talents: expected 38 arguments';
    END IF;

    IF NOT (SELECT prosecdef FROM pg_catalog.pg_proc WHERE oid = v_oid) THEN
        RAISE EXCEPTION 'search_talents: SECURITY DEFINER was lost';
    END IF;

    IF (SELECT provolatile::text FROM pg_catalog.pg_proc WHERE oid = v_oid) <> 's' THEN
        RAISE EXCEPTION 'search_talents: expected STABLE volatility';
    END IF;

    IF (SELECT proconfig FROM pg_catalog.pg_proc WHERE oid = v_oid)
       IS DISTINCT FROM ARRAY['search_path=public']::text[] THEN
        RAISE EXCEPTION 'search_talents: search_path setting changed';
    END IF;

    IF pg_catalog.pg_get_userbyid((SELECT proowner FROM pg_catalog.pg_proc WHERE oid = v_oid)) <> 'postgres' THEN
        RAISE EXCEPTION 'search_talents: owner changed';
    END IF;

    IF NOT has_function_privilege('authenticated', v_oid, 'EXECUTE')
       OR NOT has_function_privilege('service_role', v_oid, 'EXECUTE')
       OR NOT has_function_privilege('postgres', v_oid, 'EXECUTE') THEN
        RAISE EXCEPTION 'search_talents: missing required EXECUTE grant';
    END IF;

    IF has_function_privilege('anon', v_oid, 'EXECUTE') THEN
        RAISE EXCEPTION 'search_talents: anon must not have EXECUTE';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM pg_catalog.pg_proc p,
             LATERAL pg_catalog.aclexplode(COALESCE(p.proacl, pg_catalog.acldefault('f', p.proowner))) acl
        WHERE p.oid = v_oid
          AND acl.grantee = 0
          AND acl.privilege_type = 'EXECUTE'
    ) THEN
        RAISE EXCEPTION 'search_talents: PUBLIC must not have EXECUTE';
    END IF;
END;
$verify$;


-- =============================================================================
-- DRY-RUN AUTOMATED VERIFICATION SUITE (runs BEFORE final ROLLBACK)
-- Output: aggregate counts and PASS / FAIL / SKIP checks only (zero PII).
-- =============================================================================

CREATE TEMP TABLE _ch0095_dryrun_results (
    check_no   integer PRIMARY KEY,
    check_name text NOT NULL,
    status     text NOT NULL,
    detail     text NOT NULL
);

DO $dryrun$
DECLARE
    v_oid               oid;
    v_overloads         integer;
    v_identity_args     text;
    v_expected_args     text;
    v_actual_28         text[];
    v_expected_28       text[];
    v_attr29            text;
    v_attr_count        integer;
    v_secdef            boolean;
    v_volatile          text;
    v_config            text[];
    v_owner             text;
    v_exec_pg           boolean;
    v_exec_sr           boolean;
    v_exec_auth         boolean;
    v_exec_anon         boolean;
    v_exec_pub          boolean;
    v_admin_blocked     boolean := false;

    v_view_oid          oid;
    v_view_relkind      text;
    v_view_owner        text;
    v_view_acl_summary  text[];
    v_expected_view_acl text[];

    v_expected_verified bigint;
    v_base_rows         bigint;
    v_base_distinct     bigint;
    v_base_min_tc       bigint;
    v_base_max_tc       bigint;
    v_base_null_tc      bigint;

    v_p1_rows           bigint;
    v_p1_tc             bigint;
    v_p2_rows           bigint;
    v_p2_non_null_tc    bigint;

    v_empty_search      bigint;
    v_empty_guard       bigint;
    v_empty_range       bigint;

    v_full_ids          uuid[];
    v_run2_ids          uuid[];
    v_paged_ids         uuid[] := ARRAY[]::uuid[];
    v_paged_distinct    bigint;
    v_page_cap          integer;
    v_off               integer;
    v_step_id           uuid;
    v_order_violations  bigint;

    v_avail_rows        bigint;
    v_avail_tc          bigint;
    v_veh_yes_rows      bigint;
    v_veh_yes_tc        bigint;
    v_veh_no_rows       bigint;
    v_veh_no_tc         bigint;

    v_rec               record;
    v_pass_cnt          integer := 0;
    v_fail_cnt          integer := 0;
    v_skip_cnt          integer := 0;
BEGIN
    -- -------------------------------------------------------------------------
    -- CHECK 1: Original 38 function parameters preserved exactly
    -- -------------------------------------------------------------------------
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

    SELECT count(*)
    INTO v_overloads
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'search_talents';

    SELECT p.oid
    INTO v_oid
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'search_talents'
    ORDER BY p.oid
    LIMIT 1;

    v_identity_args := pg_catalog.pg_get_function_identity_arguments(v_oid);

    INSERT INTO _ch0095_dryrun_results VALUES (
        1,
        'Original 38 function parameters preserved',
        CASE WHEN v_overloads = 1 AND v_identity_args = v_expected_args THEN 'PASS' ELSE 'FAIL' END,
        format('overloads=%s, args_match=%s', v_overloads, (v_identity_args = v_expected_args))
    );

    -- -------------------------------------------------------------------------
    -- CHECK 2: Original 28 return attributes preserved in exact order and types
    -- -------------------------------------------------------------------------
    v_expected_28 := ARRAY[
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
        'partial_days:bigint'
    ];

    SELECT array_agg(sub.attr_sig ORDER BY sub.rn)
    INTO v_actual_28
    FROM (
        SELECT
            a.attname || ':' || pg_catalog.format_type(a.atttypid, a.atttypmod) AS attr_sig,
            row_number() OVER (ORDER BY a.attnum) AS rn
        FROM pg_catalog.pg_attribute a
        JOIN pg_catalog.pg_class c ON c.oid = a.attrelid
        JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public'
          AND c.relname = 'talent_search_contract'
          AND a.attnum > 0
          AND NOT a.attisdropped
    ) sub
    WHERE sub.rn <= 28;

    INSERT INTO _ch0095_dryrun_results VALUES (
        2,
        'Original 28 return columns preserved',
        CASE WHEN v_actual_28 = v_expected_28 THEN 'PASS' ELSE 'FAIL' END,
        format('first_28_match=%s', (v_actual_28 = v_expected_28))
    );

    -- -------------------------------------------------------------------------
    -- CHECK 3: New total_count bigint as attribute 29
    -- -------------------------------------------------------------------------
    SELECT count(*),
           (array_agg(a.attname || ':' || pg_catalog.format_type(a.atttypid, a.atttypmod) ORDER BY a.attnum))[29]
    INTO v_attr_count, v_attr29
    FROM pg_catalog.pg_attribute a
    JOIN pg_catalog.pg_class c ON c.oid = a.attrelid
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relname = 'talent_search_contract'
      AND a.attnum > 0
      AND NOT a.attisdropped;

    INSERT INTO _ch0095_dryrun_results VALUES (
        3,
        'New total_count bigint as column 29',
        CASE WHEN v_attr_count = 29 AND v_attr29 = 'total_count:bigint' THEN 'PASS' ELSE 'FAIL' END,
        format('col_count=%s, col_29=%s', v_attr_count, COALESCE(v_attr29, '(null)'))
    );

    -- -------------------------------------------------------------------------
    -- CHECK 4: Function security settings, owner, search_path, and EXECUTE grants
    -- -------------------------------------------------------------------------
    SELECT
        p.prosecdef,
        p.provolatile::text,
        p.proconfig,
        pg_catalog.pg_get_userbyid(p.proowner),
        has_function_privilege('postgres',      p.oid, 'EXECUTE'),
        has_function_privilege('service_role',  p.oid, 'EXECUTE'),
        has_function_privilege('authenticated', p.oid, 'EXECUTE'),
        has_function_privilege('anon',          p.oid, 'EXECUTE'),
        EXISTS (
            SELECT 1
            FROM pg_catalog.aclexplode(COALESCE(p.proacl, pg_catalog.acldefault('f', p.proowner))) acl
            WHERE acl.grantee = 0
              AND acl.privilege_type = 'EXECUTE'
        )
    INTO v_secdef, v_volatile, v_config, v_owner,
         v_exec_pg, v_exec_sr, v_exec_auth, v_exec_anon, v_exec_pub
    FROM pg_catalog.pg_proc p
    WHERE p.oid = v_oid;

    INSERT INTO _ch0095_dryrun_results VALUES (
        4,
        'Function security settings and EXECUTE grants preserved',
        CASE
            WHEN v_secdef
             AND v_volatile = 's'
             AND v_config = ARRAY['search_path=public']::text[]
             AND v_owner = 'postgres'
             AND v_exec_pg AND v_exec_sr AND v_exec_auth
             AND NOT v_exec_anon AND NOT v_exec_pub
            THEN 'PASS' ELSE 'FAIL'
        END,
        format('owner=%s secdef=%s volatile=%s path=%s exec(pg=%s sr=%s auth=%s anon=%s pub=%s)',
            v_owner, v_secdef, v_volatile, v_config,
            v_exec_pg, v_exec_sr, v_exec_auth, v_exec_anon, v_exec_pub)
    );

    -- -------------------------------------------------------------------------
    -- CHECK 5: Admin-mode security guard remains enforced without admin JWT
    -- -------------------------------------------------------------------------
    BEGIN
        PERFORM 1 FROM public.search_talents(p_mode => 'admin', p_limit => 1, p_offset => 0);
        v_admin_blocked := false;
    EXCEPTION WHEN insufficient_privilege THEN
        v_admin_blocked := true;
    END;

    INSERT INTO _ch0095_dryrun_results VALUES (
        5,
        'Admin-mode authorization guard enforced',
        CASE
            WHEN v_admin_blocked THEN 'PASS'
            WHEN COALESCE(public.is_admin(), false) THEN 'SKIP'
            ELSE 'FAIL'
        END,
        CASE
            WHEN v_admin_blocked THEN 'raised 42501 as expected without admin JWT'
            WHEN COALESCE(public.is_admin(), false) THEN 'current session is admin; unprivileged block not testable here'
            ELSE 'admin mode succeeded unexpectedly without admin privileges'
        END
    );

    -- -------------------------------------------------------------------------
    -- CHECK 6: Execution, 29-column compatibility & total_count vs verified records
    --          (accounts for p_limit cap when total verified > 200)
    -- -------------------------------------------------------------------------
    SELECT COUNT(*)::bigint
    INTO v_expected_verified
    FROM public.talent_base
    WHERE verification_status = 'verified';

    SELECT
        COUNT(*),
        COUNT(DISTINCT id),
        MIN(total_count),
        MAX(total_count),
        COUNT(*) FILTER (WHERE total_count IS NULL)
    INTO v_base_rows, v_base_distinct, v_base_min_tc, v_base_max_tc, v_base_null_tc
    FROM public.search_talents(p_mode => 'public', p_limit => 200, p_offset => 0);

    INSERT INTO _ch0095_dryrun_results VALUES (
        6,
        'Execution, return-type compatibility & total_count vs matching records',
        CASE
            WHEN v_expected_verified = 0 AND v_base_rows = 0 THEN 'PASS'
            WHEN v_expected_verified > 0
             AND v_base_rows = LEAST(v_expected_verified, 200)
             AND v_base_null_tc = 0
             AND v_base_min_tc = v_base_max_tc
             AND v_base_min_tc = v_expected_verified
            THEN 'PASS'
            ELSE 'FAIL'
        END,
        format('returned_rows=%s, distinct_ids=%s, total_count=%s, expected_verified=%s, null_tc_rows=%s',
            v_base_rows, v_base_distinct, COALESCE(v_base_min_tc::text, '0'), v_expected_verified, v_base_null_tc)
    );

    -- -------------------------------------------------------------------------
    -- CHECK 7: Correct total_count on first page (small page size p_limit = 1)
    -- -------------------------------------------------------------------------
    SELECT COUNT(*), MIN(total_count)
    INTO v_p1_rows, v_p1_tc
    FROM public.search_talents(p_mode => 'public', p_limit => 1, p_offset => 0);

    INSERT INTO _ch0095_dryrun_results VALUES (
        7,
        'Correct total_count on first page (p_limit=1, p_offset=0)',
        CASE
            WHEN v_expected_verified = 0 AND v_p1_rows = 0 THEN 'SKIP'
            WHEN v_expected_verified >= 1 AND v_p1_rows = 1 AND v_p1_tc = v_expected_verified THEN 'PASS'
            ELSE 'FAIL'
        END,
        CASE
            WHEN v_expected_verified = 0 THEN '0 verified public talents available; empty page returned cleanly'
            ELSE format('page1_rows=%s, page1_total_count=%s, expected=%s', v_p1_rows, v_p1_tc, v_expected_verified)
        END
    );

    -- -------------------------------------------------------------------------
    -- CHECK 8: NULL total_count on subsequent pages (p_offset > 0)
    -- -------------------------------------------------------------------------
    SELECT COUNT(*), COUNT(*) FILTER (WHERE total_count IS NOT NULL)
    INTO v_p2_rows, v_p2_non_null_tc
    FROM public.search_talents(p_mode => 'public', p_limit => 1, p_offset => 1);

    INSERT INTO _ch0095_dryrun_results VALUES (
        8,
        'NULL total_count on subsequent page (p_limit=1, p_offset=1)',
        CASE
            WHEN v_expected_verified < 2 AND v_p2_rows = 0 THEN 'SKIP'
            WHEN v_expected_verified >= 2 AND v_p2_rows = 1 AND v_p2_non_null_tc = 0 THEN 'PASS'
            ELSE 'FAIL'
        END,
        CASE
            WHEN v_expected_verified < 2 THEN format('need >=2 verified public talents (found %s); page2 returned 0 rows cleanly', v_expected_verified)
            ELSE format('page2_rows=%s, non_null_total_count_rows=%s (expected 0)', v_p2_rows, v_p2_non_null_tc)
        END
    );

    -- -------------------------------------------------------------------------
    -- CHECK 9: Empty result handling (unmatched search, public guard, impossible range)
    -- -------------------------------------------------------------------------
    SELECT COUNT(*) INTO v_empty_search
    FROM public.search_talents(
        p_mode => 'public',
        p_search => '__ch0095_nonexistent_token_99999__',
        p_limit => 50,
        p_offset => 0
    );

    SELECT COUNT(*) INTO v_empty_guard
    FROM public.search_talents(
        p_mode => 'public',
        p_verification_status => ARRAY['pending']::text[],
        p_limit => 50,
        p_offset => 0
    );

    SELECT COUNT(*) INTO v_empty_range
    FROM public.search_talents(
        p_mode => 'public',
        p_age_min => 95,
        p_age_max => 10,
        p_limit => 50,
        p_offset => 0
    );

    INSERT INTO _ch0095_dryrun_results VALUES (
        9,
        'Empty result handling (search, public guard, impossible range)',
        CASE WHEN v_empty_search = 0 AND v_empty_guard = 0 AND v_empty_range = 0 THEN 'PASS' ELSE 'FAIL' END,
        format('unmatched_search=%s, public_guard=%s, impossible_age=%s',
            v_empty_search, v_empty_guard, v_empty_range)
    );

    -- -------------------------------------------------------------------------
    -- CHECK 10 & 11: Small-page pagination, unique IDs, and stable ordering
    -- -------------------------------------------------------------------------
    SELECT COALESCE(array_agg(t.id ORDER BY t.ordinality), ARRAY[]::uuid[])
    INTO v_full_ids
    FROM public.search_talents(p_mode => 'public', p_limit => 200, p_offset => 0) WITH ORDINALITY AS t;

    SELECT COALESCE(array_agg(t.id ORDER BY t.ordinality), ARRAY[]::uuid[])
    INTO v_run2_ids
    FROM public.search_talents(p_mode => 'public', p_limit => 200, p_offset => 0) WITH ORDINALITY AS t;

    v_page_cap := LEAST(v_base_rows::integer, 5);
    FOR v_off IN 0 .. v_page_cap - 1 LOOP
        SELECT id INTO v_step_id
        FROM public.search_talents(p_mode => 'public', p_limit => 1, p_offset => v_off);
        IF v_step_id IS NOT NULL THEN
            v_paged_ids := array_append(v_paged_ids, v_step_id);
        END IF;
    END LOOP;

    SELECT COUNT(DISTINCT u) INTO v_paged_distinct FROM unnest(v_paged_ids) AS u;

    INSERT INTO _ch0095_dryrun_results VALUES (
        10,
        'Small-page pagination (p_limit=1) matches full prefix with unique IDs',
        CASE
            WHEN v_base_rows < 2 THEN 'SKIP'
            WHEN cardinality(v_paged_ids) = v_page_cap
             AND v_paged_distinct = cardinality(v_paged_ids)
             AND v_paged_ids = v_full_ids[1:v_page_cap]
            THEN 'PASS'
            ELSE 'FAIL'
        END,
        CASE
            WHEN v_base_rows < 2 THEN format('need >=2 verified public talents (found %s)', v_base_rows)
            ELSE format('pages_checked=%s, unique_ids=%s, exact_prefix_match=%s',
                cardinality(v_paged_ids), v_paged_distinct, (v_paged_ids = v_full_ids[1:v_page_cap]))
        END
    );

    -- Verify ordering comparator across returned rows (Priorities 2-5; p_date IS NULL -> Priority 1 = 1)
    WITH ordered_rows AS (
        SELECT
            t.ordinality,
            CASE t.status WHEN 'available' THEN 1 WHEN 'partial' THEN 2 WHEN 'busy' THEN 3 ELSE 4 END AS p2,
            t.busy_days,
            t.created_at,
            t.id
        FROM public.search_talents(p_mode => 'public', p_limit => 200, p_offset => 0) WITH ORDINALITY AS t
    ),
    compared AS (
        SELECT
            p2, busy_days, created_at, id,
            LAG(p2)         OVER (ORDER BY ordinality) AS prev_p2,
            LAG(busy_days)  OVER (ORDER BY ordinality) AS prev_busy,
            LAG(created_at) OVER (ORDER BY ordinality) AS prev_created,
            LAG(id)         OVER (ORDER BY ordinality) AS prev_id
        FROM ordered_rows
    )
    SELECT COUNT(*)
    INTO v_order_violations
    FROM compared
    WHERE prev_p2 IS NOT NULL
      AND (
          p2 < prev_p2
          OR (p2 = prev_p2 AND busy_days < prev_busy)
          OR (p2 = prev_p2 AND busy_days = prev_busy AND created_at > prev_created)
          OR (p2 = prev_p2 AND busy_days = prev_busy AND created_at = prev_created AND id <= prev_id)
      );

    INSERT INTO _ch0095_dryrun_results VALUES (
        11,
        'Unique IDs and deterministic ordering across repeated runs',
        CASE
            WHEN v_base_rows = v_base_distinct
             AND v_full_ids = v_run2_ids
             AND v_order_violations = 0
            THEN 'PASS' ELSE 'FAIL'
        END,
        format('rows=%s, unique=%s, repeat_stable=%s, order_violations=%s',
            v_base_rows, v_base_distinct, (v_full_ids = v_run2_ids), v_order_violations)
    );

    -- -------------------------------------------------------------------------
    -- CHECK 12: Existing filtering behavior preserved (accounts for p_limit = 200)
    -- -------------------------------------------------------------------------
    SELECT COUNT(*), MIN(total_count)
    INTO v_avail_rows, v_avail_tc
    FROM public.search_talents(
        p_mode => 'public',
        p_availability => ARRAY['available']::text[],
        p_limit => 200,
        p_offset => 0
    );

    SELECT COUNT(*), MIN(total_count)
    INTO v_veh_yes_rows, v_veh_yes_tc
    FROM public.search_talents(
        p_mode => 'public',
        p_has_vehicle => true,
        p_limit => 200,
        p_offset => 0
    );

    SELECT COUNT(*), MIN(total_count)
    INTO v_veh_no_rows, v_veh_no_tc
    FROM public.search_talents(
        p_mode => 'public',
        p_has_vehicle => false,
        p_limit => 200,
        p_offset => 0
    );

    INSERT INTO _ch0095_dryrun_results VALUES (
        12,
        'Existing filter behavior and post-filter total_count consistency',
        CASE
            WHEN COALESCE(v_avail_tc, 0) <= v_expected_verified
             AND (v_avail_rows = 0 OR (v_avail_rows < 200 AND v_avail_tc = v_avail_rows) OR (v_avail_rows = 200 AND v_avail_tc >= 200))
             AND (COALESCE(v_veh_yes_tc, 0) + COALESCE(v_veh_no_tc, 0) = v_expected_verified)
             AND (v_veh_yes_rows = 0 OR (v_veh_yes_rows < 200 AND v_veh_yes_tc = v_veh_yes_rows) OR (v_veh_yes_rows = 200 AND v_veh_yes_tc >= 200))
             AND (v_veh_no_rows = 0 OR (v_veh_no_rows < 200 AND v_veh_no_tc = v_veh_no_rows) OR (v_veh_no_rows = 200 AND v_veh_no_tc >= 200))
            THEN 'PASS' ELSE 'FAIL'
        END,
        format('expected_verified=%s, avail=%s(tc=%s), has_vehicle_yes=%s(tc=%s), has_vehicle_no=%s(tc=%s)',
            v_expected_verified,
            v_avail_rows, COALESCE(v_avail_tc::text, '0'),
            v_veh_yes_rows, COALESCE(v_veh_yes_tc::text, '0'),
            v_veh_no_rows, COALESCE(v_veh_no_tc::text, '0'))
    );

    -- -------------------------------------------------------------------------
    -- CHECK 13: Contract VIEW relkind, ownership, and exact ACL preserved
    -- -------------------------------------------------------------------------
    v_expected_view_acl := ARRAY[
        'postgres:DELETE,INSERT,MAINTAIN,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE',
        'service_role:DELETE,INSERT,MAINTAIN,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE'
    ]::text[];

    SELECT c.oid, c.relkind::text, pg_catalog.pg_get_userbyid(c.relowner)
    INTO v_view_oid, v_view_relkind, v_view_owner
    FROM pg_catalog.pg_class c
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = 'talent_search_contract';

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

    INSERT INTO _ch0095_dryrun_results VALUES (
        13,
        'Contract VIEW relkind, ownership, and exact ACL preserved',
        CASE
            WHEN v_view_relkind = 'v'
             AND v_view_owner = 'postgres'
             AND v_view_acl_summary = v_expected_view_acl
            THEN 'PASS' ELSE 'FAIL'
        END,
        format('relkind=%s, owner=%s, acl_exact_match=%s',
            COALESCE(v_view_relkind, '(missing)'),
            COALESCE(v_view_owner, '(missing)'),
            (v_view_acl_summary = v_expected_view_acl))
    );

    -- -------------------------------------------------------------------------
    -- Emit summary via RAISE NOTICE (always visible in Supabase SQL Editor
    -- Messages pane even when ROLLBACK is the final statement)
    -- -------------------------------------------------------------------------
    RAISE NOTICE '================================================================';
    RAISE NOTICE 'CH-009.5 DRY-RUN VERIFICATION SUMMARY (will ROLLBACK)';
    RAISE NOTICE '================================================================';
    FOR v_rec IN
        SELECT check_no, check_name, status, detail
        FROM _ch0095_dryrun_results
        ORDER BY check_no
    LOOP
        RAISE NOTICE '[%] #%: % -- %', v_rec.status, lpad(v_rec.check_no::text, 2, '0'), v_rec.check_name, v_rec.detail;
        IF v_rec.status = 'PASS' THEN v_pass_cnt := v_pass_cnt + 1;
        ELSIF v_rec.status = 'FAIL' THEN v_fail_cnt := v_fail_cnt + 1;
        ELSE v_skip_cnt := v_skip_cnt + 1;
        END IF;
    END LOOP;
    RAISE NOTICE '----------------------------------------------------------------';
    RAISE NOTICE 'TOTAL: PASS=% | FAIL=% | SKIP=%', v_pass_cnt, v_fail_cnt, v_skip_cnt;
    RAISE NOTICE '================================================================';
END;
$dryrun$;

SELECT check_no, check_name, status, detail
FROM _ch0095_dryrun_results
ORDER BY check_no;

ROLLBACK;
