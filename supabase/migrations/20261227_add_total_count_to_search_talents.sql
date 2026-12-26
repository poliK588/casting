-- =============================================================================
-- Migration: Exact total result count for public.search_talents (CH-009.5)
-- Date: 2026-12-27
--
-- Summary:
--   - Extends the existing contract VIEW public.talent_search_contract
--     (pg_class.relkind = 'v') in-place using CREATE OR REPLACE VIEW,
--     preserving all 28 original columns in exact order/types and appending
--     0::bigint AS total_count as column 29 (FROM public.talent_base WHERE false).
--   - Replaces the body of the existing 38-argument public.search_talents with
--     CREATE OR REPLACE FUNCTION (no DROP statements anywhere; signature,
--     defaults, return type name, LANGUAGE, volatility, SECURITY DEFINER and
--     search_path unchanged).
--   - Narrow-CTE architecture (approved Option 3A):
--       filtered_talents   -> only id + created_at (instead of p.*)
--       availability_stats -> unchanged
--       matched            -> one row per matching talent AFTER all filters,
--                             including p_availability, BEFORE pagination
--       page               -> ordered + LIMIT/OFFSET on the narrow rows
--       final SELECT       -> joins the page back to public.talent_base by
--                             primary key and re-applies the same ORDER BY
--   - total_count = number of unique matching talents, computed only when
--     p_offset = 0; NULL for every subsequent page.
--   - All filtering predicates, vehicle matching rules, authorization guards,
--     availability calculation and sorting priorities 1-4 are copied verbatim
--     from the deployed definition. A final tie-breaker (id ASC) is appended
--     so pagination order is deterministic when priorities 1-4 tie.
--   - Preserves existing owners and ACLs for both public.talent_search_contract
--     ({postgres=arwdDxtm/postgres,service_role=arwdDxtm/postgres}) and
--     public.search_talents
--     ({postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}).
--   - Post-migration assertions abort the transaction on any mismatch.
--   - Reloads PostgREST schema cache on commit.
--
-- Dependencies verified read-only (pg_depend) before writing this migration:
--   - public.talent_search_contract is a regular VIEW (relkind = 'v') used
--     only by public.search_talents (plus its internal row/array types and
--     _RETURN rewrite rule).
--   - No database objects depend on public.search_talents.
--
-- Rollback: see supabase/backups/search_talents_before_CH0095.sql and the
-- commented ROLLBACK PLAN at the end of this file.
-- =============================================================================

BEGIN;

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

-- -----------------------------------------------------------------------------
-- 5. Reload PostgREST schema cache (delivered on commit).
-- -----------------------------------------------------------------------------
NOTIFY pgrst, 'reload schema';

COMMIT;

-- =============================================================================
-- ROLLBACK PLAN (DO NOT RUN AS PART OF THIS MIGRATION)
-- =============================================================================
-- Executable recovery script: supabase/backups/search_talents_before_CH0095.sql
--
-- PostgreSQL forbids dropping columns via CREATE OR REPLACE VIEW (ERROR 42P16),
-- and DROP VIEW is blocked while public.search_talents depends on the view's
-- row type (ERROR 2BP01). Full schema rollback back to 28 columns must run
-- inside ONE atomic transaction in this exact dependency-safe order (NO CASCADE):
--
--   1. Preflight check: abort if any unexpected dependents exist on
--      public.talent_search_contract or public.search_talents.
--   2. DROP FUNCTION public.search_talents(<exact 38 arg types>);
--   3. DROP VIEW public.talent_search_contract;
--   4. CREATE VIEW public.talent_search_contract AS <exact 28-column SELECT>;
--      Restore owner (postgres) and ACL ({postgres, service_role} ALL; no PUBLIC/anon/authenticated).
--   5. CREATE FUNCTION public.search_talents(...) <verbatim pre-CH-009.5 body>;
--      Restore owner (postgres) and EXECUTE grants ({postgres, service_role, authenticated}).
--   6. Post-recovery assertions + NOTIFY pgrst, 'reload schema'; + COMMIT;
-- =============================================================================
