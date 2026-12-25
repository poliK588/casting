-- =============================================================================
-- Migration: Add Vehicle search filters to public.search_talents
-- Date: 2026-11-19
-- Summary:
--   - Atomically replaces the 31-argument public.search_talents signature with
--     a 38-argument signature appending 7 optional DEFAULT NULL Vehicle params:
--       p_has_vehicle, p_vehicle_make, p_vehicle_model, p_vehicle_year_min,
--       p_vehicle_year_max, p_vehicle_color, p_has_vehicle_photo
--   - Uses one correlated EXISTS on public.talent_vehicles so all active
--     vehicle attributes and photo status match the SAME vehicle row.
--   - Preserves all 31 existing parameters (including legacy p_transportation),
--     return type (SETOF talent_search_contract), security guards, ordering,
--     pagination, and exact EXECUTE grants (postgres, service_role, authenticated).
--   - Reloads PostgREST schema cache on commit.
-- =============================================================================

BEGIN;

-- 1. Drop the exact existing 31-argument signature to avoid PostgREST overload ambiguity
DROP FUNCTION public.search_talents(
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
    integer
);

-- 2. Create the updated 38-argument function preserving all existing behavior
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

-- 3. Restore exact EXECUTE grants (no EXECUTE for PUBLIC or anon)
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

-- 4. Reload PostgREST schema cache upon commit
NOTIFY pgrst, 'reload schema';

COMMIT;
