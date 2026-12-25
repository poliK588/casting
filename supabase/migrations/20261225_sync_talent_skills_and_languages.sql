-- CH-007.5 Atomic Skills and Languages synchronization
-- Already deployed manually to live Supabase.
-- Dependencies:
-- public.current_profile_id()
-- public.sync_user_skills(uuid, uuid[])
-- public.sync_user_languages(uuid, uuid[])

BEGIN;

CREATE OR REPLACE FUNCTION public.sync_talent_skills_and_languages(
    p_skill_ids uuid[] DEFAULT NULL::uuid[],
    p_language_ids uuid[] DEFAULT NULL::uuid[]
)
RETURNS void
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path TO ''
AS $function$
DECLARE
    v_profile_id uuid;
    v_skills uuid[];
    v_languages uuid[];
BEGIN

    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Authentication required'
            USING ERRCODE = '42501';
    END IF;

    v_profile_id := public.current_profile_id();

    IF v_profile_id IS NULL THEN
        RAISE EXCEPTION 'Profile not found'
            USING ERRCODE = '42501';
    END IF;

    -- Serialize concurrent saves for this profile.
    PERFORM 1
    FROM public.profiles
    WHERE id = v_profile_id
      AND auth_id = auth.uid()
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Profile access denied'
            USING ERRCODE = '42501';
    END IF;

    -- NULL means leave existing skills unchanged.
    IF p_skill_ids IS NOT NULL THEN

        IF array_position(p_skill_ids, NULL) IS NOT NULL THEN
            RAISE EXCEPTION 'Invalid skill ID'
                USING ERRCODE = '22023';
        END IF;

        v_skills := ARRAY(
            SELECT DISTINCT x
            FROM unnest(p_skill_ids) AS t(x)
        );

        PERFORM public.sync_user_skills(
            v_profile_id,
            v_skills
        );

    END IF;

    -- NULL means leave existing languages unchanged.
    IF p_language_ids IS NOT NULL THEN

        IF array_position(p_language_ids, NULL) IS NOT NULL THEN
            RAISE EXCEPTION 'Invalid language ID'
                USING ERRCODE = '22023';
        END IF;

        v_languages := ARRAY(
            SELECT DISTINCT x
            FROM unnest(p_language_ids) AS t(x)
        );

        PERFORM public.sync_user_languages(
            v_profile_id,
            v_languages
        );

    END IF;

END;
$function$;

REVOKE ALL ON FUNCTION
public.sync_talent_skills_and_languages(uuid[], uuid[])
FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION
public.sync_talent_skills_and_languages(uuid[], uuid[])
TO postgres, authenticated, service_role;

NOTIFY pgrst, 'reload schema';

COMMIT;
