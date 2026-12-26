-- =============================================================================
-- PRE-MIGRATION RECOVERY CHECKPOINT — CH-009.5
-- Target objects:
--   - public.talent_search_contract (regular VIEW, pg_class.relkind = 'v', 28 columns)
--   - public.search_talents (38-argument function returning SETOF talent_search_contract)
--
-- Captured from live Supabase via read-only MCP on 2026-12-26 (before CH-009.5).
--
-- Live Metadata Snapshot:
--   View OID             : 36253 (implicit row type OID: 36255, typtype='c')
--   View Name            : public.talent_search_contract
--   View relkind         : 'v' (regular VIEW)
--   View Owner           : postgres
--   View reloptions      : (null / default)
--   View ACL (relacl)    : {postgres=arwdDxtm/postgres,service_role=arwdDxtm/postgres}
--                          (postgres & service_role: DELETE, INSERT, MAINTAIN,
--                           REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE;
--                           PUBLIC, anon, authenticated: NONE)
--   Live Columns         : 28 (0 dropped)
--
--   Function OID         : 82834
--   Function Name        : public.search_talents
--   Argument Count       : 38
--   Return Type          : SETOF talent_search_contract
--   Language             : plpgsql
--   Volatility           : STABLE (provolatile = 's')
--   Security             : SECURITY DEFINER (prosecdef = true)
--   Config               : search_path=public
--   Function Owner       : postgres
--   Function ACL         : {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
--   EXECUTE Grants       : postgres=true, service_role=true, authenticated=true, anon=false, PUBLIC=false
--   Live pg_get_functiondef MD5 (raw): d4fb56b838fef1238834f483c44b9955
--
-- RECOVERY PROCEDURE:
--   PostgreSQL forbids dropping columns from a VIEW with CREATE OR REPLACE VIEW
--   (ERROR 42P16), and DROP VIEW is blocked while public.search_talents depends
--   on the view's row type (ERROR 2BP01). This script runs ONE atomic
--   transaction without CASCADE:
--     0. Preflight check: abort if any unexpected dependent objects exist.
--     1. DROP FUNCTION public.search_talents(<exact 38 arg types>);
--     2. DROP VIEW public.talent_search_contract;
--     3. CREATE VIEW public.talent_search_contract (exact 28 deployed columns);
--     4. Restore exact view owner and ACL;
--     5. CREATE FUNCTION public.search_talents (exact pre-CH-009.5 pg_get_functiondef);
--     6. Restore exact function owner and EXECUTE grants;
--     7. Post-recovery assertions (abort on any mismatch) + smoke check;
--     8. NOTIFY pgrst, 'reload schema'; COMMIT;
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 0. Dependency safety preflight — NEVER use CASCADE; abort if anything
--    outside the verified dependency graph depends on either object.
-- -----------------------------------------------------------------------------
DO $preflight$
DECLARE
    v_func_oid        oid;
    v_func_overloads  integer;
    v_view_oid        oid;
    v_type_oid        oid;
    v_view_relkind    text;
    v_unexpected_cnt  integer;
BEGIN
    SELECT count(*)
    INTO v_func_overloads
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'search_talents';

    IF v_func_overloads <> 1 THEN
        RAISE EXCEPTION 'Recovery aborted: expected exactly 1 search_talents overload, found %', v_func_overloads;
    END IF;

    SELECT p.oid
    INTO v_func_oid
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'search_talents'
    ORDER BY p.oid
    LIMIT 1;

    SELECT c.oid, c.relkind::text, c.reltype
    INTO v_view_oid, v_view_relkind, v_type_oid
    FROM pg_catalog.pg_class c
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = 'talent_search_contract';

    IF v_view_oid IS NULL OR v_view_relkind <> 'v' THEN
        RAISE EXCEPTION 'Recovery aborted: public.talent_search_contract is not a regular VIEW (relkind=%)',
            COALESCE(v_view_relkind, '(missing)');
    END IF;

    -- Abort if any object depends on public.search_talents
    SELECT count(*)
    INTO v_unexpected_cnt
    FROM pg_catalog.pg_depend d
    WHERE d.refobjid = v_func_oid
      AND d.deptype IN ('n', 'a');

    IF v_unexpected_cnt > 0 THEN
        RAISE EXCEPTION 'Recovery aborted: % unexpected dependent object(s) on public.search_talents', v_unexpected_cnt;
    END IF;

    -- Abort if any object other than internal view structures or public.search_talents
    -- depends on public.talent_search_contract (class or row type)
    SELECT count(*)
    INTO v_unexpected_cnt
    FROM pg_catalog.pg_depend d
    WHERE (d.refobjid = v_view_oid OR d.refobjid = v_type_oid)
      AND d.deptype <> 'i'
      AND NOT (d.classid = 'pg_catalog.pg_proc'::regclass AND d.objid = v_func_oid);

    IF v_unexpected_cnt > 0 THEN
        RAISE EXCEPTION 'Recovery aborted: % unexpected dependent object(s) on public.talent_search_contract', v_unexpected_cnt;
    END IF;
END;
$preflight$;

-- -----------------------------------------------------------------------------
-- 1. Drop the exact 38-argument public.search_talents function (NO CASCADE)
-- -----------------------------------------------------------------------------
DROP FUNCTION public.search_talents(
    text, text, integer, integer, integer, integer, integer, integer,
    text[], text[], text[], text[], text[], text[], text[], text[],
    text[], text[], text[], text[], text[], uuid[], uuid[], uuid[],
    date, date, date, integer, text[], integer, integer, boolean,
    text[], text, integer, integer, text[], boolean
);

-- -----------------------------------------------------------------------------
-- 2. Drop public.talent_search_contract VIEW (NO CASCADE)
-- -----------------------------------------------------------------------------
DROP VIEW public.talent_search_contract;

-- -----------------------------------------------------------------------------
-- 3. Recreate exact original 28-column public.talent_search_contract VIEW
--    (from live pg_get_viewdef)
-- -----------------------------------------------------------------------------
CREATE VIEW public.talent_search_contract AS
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
    0::bigint AS partial_days
FROM public.talent_base
WHERE false;

-- -----------------------------------------------------------------------------
-- 4. Restore exact view owner and ACL
--    ACL: {postgres=arwdDxtm/postgres,service_role=arwdDxtm/postgres}
-- -----------------------------------------------------------------------------
ALTER VIEW public.talent_search_contract OWNER TO postgres;
REVOKE ALL ON public.talent_search_contract FROM PUBLIC, anon, authenticated;
GRANT ALL PRIVILEGES ON public.talent_search_contract TO postgres, service_role;

-- -----------------------------------------------------------------------------
-- 5. Recreate exact deployed public.search_talents function
--    (verbatim from live pg_get_functiondef; raw MD5: d4fb56b838fef1238834f483c44b9955)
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

    filtered_talents AS (

        SELECT
            p.*,
            date_part('year', age(p.birth_date))::integer AS current_age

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

    )

    SELECT
        ft.id, ft.first_name, ft.last_name, ft.role,
        ft.current_age AS age,
        ft.gender, ft.city, ft.province, ft.union_status,
        ft.height_ft, ft.height_in, ft.weight_lbs,
        ft.hair_color, ft.hair_length, ft.eye_color,
        ft.shirt_size, ft.pant_size, ft.hat_size, ft.shoe_size,
        ft.transportation, ft.verification_status,
        ft.created_at, ft.updated_at, ft.image_url, ft.fts,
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

    ORDER BY
        -- Priority 1: exact date + available → top
        CASE
            WHEN p_date IS NOT NULL
             AND COALESCE(av.calculated_status, 'available') = 'available'
            THEN 0 ELSE 1
        END ASC,
        -- Priority 2: available > partial > busy
        CASE COALESCE(av.calculated_status, 'available')
            WHEN 'available' THEN 1
            WHEN 'partial'   THEN 2
            WHEN 'busy'      THEN 3
            ELSE 4
        END ASC,
        -- Priority 3: fewest busy days
        COALESCE(av.busy_cnt, 0) ASC,
        -- Priority 4: newest registrations
        ft.created_at DESC

    LIMIT  p_limit
    OFFSET p_offset;

END;
$function$;

-- -----------------------------------------------------------------------------
-- 6. Restore exact function owner and EXECUTE grants
--    ACL: {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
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
) TO postgres, service_role, authenticated;

-- -----------------------------------------------------------------------------
-- 7. Post-recovery verification assertions (abort transaction on any mismatch)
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
    v_expected_28       text[];
    v_actual_28         text[];
    v_attr_count        integer;
BEGIN
    -- Verify restored VIEW relkind, owner, ACL, and exact 28 columns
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

    SELECT
        count(*),
        array_agg(a.attname || ':' || pg_catalog.format_type(a.atttypid, a.atttypmod) ORDER BY a.attnum)
    INTO v_attr_count, v_actual_28
    FROM pg_catalog.pg_attribute a
    WHERE a.attrelid = v_view_oid
      AND a.attnum > 0
      AND NOT a.attisdropped;

    IF v_attr_count <> 28 OR v_actual_28 IS DISTINCT FROM v_expected_28 THEN
        RAISE EXCEPTION 'Recovery failed: talent_search_contract columns mismatch (count=%)', v_attr_count;
    END IF;

    -- Verify restored search_talents signature, security, owner, and grants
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

    -- Smoke-test execution against restored 28-column contract VIEW (public mode only)
    PERFORM 1 FROM public.search_talents(p_mode => 'public', p_limit => 1, p_offset => 0);
END;
$verify$;

-- -----------------------------------------------------------------------------
-- 8. Reload PostgREST schema cache on commit
-- -----------------------------------------------------------------------------
NOTIFY pgrst, 'reload schema';

COMMIT;
