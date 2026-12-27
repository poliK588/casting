import React, { useState, useEffect, useRef } from 'react';
import { useOutletContext } from 'react-router-dom';
import TalentProfileForm from '../components/forms/TalentProfileForm';
import ProfileCompletionBanner from '../components/talent/ProfileCompletionBanner';
import { supabase } from '../services/supabaseClient';
import { profileGuard } from '../utils/profileGuard';

const areUuidSetsEqual = (a, b) => {
  if (!Array.isArray(a) || !Array.isArray(b)) return false;
  const setA = new Set(a);
  const setB = new Set(b);
  if (setA.size !== setB.size) return false;
  for (const id of setA) {
    if (!setB.has(id)) return false;
  }
  return true;
};

export default function TalentProfilePage() {
  const { completionUser, profileMediaCount, refreshProfile } = useOutletContext();
  const [formData, setFormData] = useState(null);
  const [privateData, setPrivateData] = useState(null);
  const [skillOptions, setSkillOptions] = useState([]);
  const [langOptions, setLangOptions] = useState([]);
  const [ethOptions, setEthOptions] = useState([]);
  const [skillsLoadError, setSkillsLoadError] = useState('');
  const [langsLoadError, setLangsLoadError] = useState('');
  const savedSkillsRef = useRef(null);
  const savedLangsRef = useRef(null);
  const skillsDictReadyRef = useRef(false);
  const langsDictReadyRef = useRef(false);
  const [isSubmitting, setIsSubmitting] = useState(false);
  const [errorMsg, setErrorMsg] = useState('');
  const [isLoading, setIsLoading] = useState(true);
  const [vehicles, setVehicles] = useState([]);

  // ── Load Logic ──
  useEffect(() => {
    async function loadData() {
      try {
        const { data: { user } } = await supabase.auth.getUser();
        if (!user) return;

        // Fetch Main Payload + Joins
        const { data, error } = await supabase
          .from('profiles')
          .select('*, profile_private_info(*), user_skills(*), user_languages(*), user_ethnicities(*)')
          .eq('auth_id', user.id)
          .maybeSingle();

        if (error) {
          console.error("Fetch profile error:", error);
        }

        if (data) {
          // Handle profile_private_info as array OR object (Supabase varies by FK shape)
          const pInfo = Array.isArray(data.profile_private_info)
            ? data.profile_private_info[0]
            : data.profile_private_info;

          // Flatten private info into explicit fields
          const priv = {
            phone: pInfo?.phone || '',
            street_address: pInfo?.street_address || '',
            unit_number: pInfo?.unit_number || '',
            postal_code: pInfo?.postal_code || ''
          };

          // Flatten relations
          const skills = Array.from(new Set(data.user_skills?.map(s => s.skill_id).filter(Boolean) || []));
          const languages = Array.from(new Set(data.user_languages?.map(l => l.language_id).filter(Boolean) || []));
          const ethnicity = data.user_ethnicities?.[0]?.ethnicity_id || null;

          savedSkillsRef.current = skills;
          savedLangsRef.current = languages;

          // Full spread — everything from DB + flattened priv + relations
          setFormData({ ...data, ...priv, skills, languages, ethnicity });
          setPrivateData(priv);
        } else {
          if (!error) {
            savedSkillsRef.current = [];
            savedLangsRef.current = [];
          }
          setFormData({});
          setPrivateData({});
        }

        // Fetch Dicts for Multi-selects
        const [skillsRes, langsRes, ethsRes] = await Promise.all([
          supabase.from('skills').select('id, name').order('name', { ascending: true }),
          supabase.from('languages').select('id, name').order('name', { ascending: true }),
          supabase.from('ethnicities').select('id, name')
        ]);

        if (skillsRes.error) {
          console.error('Failed to load skills dictionary:', skillsRes.error);
          skillsDictReadyRef.current = false;
          setSkillsLoadError('Unable to load skills. Please try again.');
        } else {
          skillsDictReadyRef.current = Array.isArray(skillsRes.data);
          setSkillsLoadError('');
          if (skillsRes.data) setSkillOptions(skillsRes.data.map(i => ({ value: i.id, label: i.name })));
        }

        if (langsRes.error) {
          console.error('Failed to load languages dictionary:', langsRes.error);
          langsDictReadyRef.current = false;
          setLangsLoadError('Unable to load languages. Please try again.');
        } else {
          langsDictReadyRef.current = Array.isArray(langsRes.data);
          setLangsLoadError('');
          if (langsRes.data) setLangOptions(langsRes.data.map(i => ({ value: i.id, label: i.name })));
        }

        if (ethsRes.data) setEthOptions(ethsRes.data.map(i => ({ value: i.id, label: i.name })));

      } catch (err) {
        console.error("Load error:", err);
      } finally {
        setIsLoading(false);
      }
    }
    loadData();
  }, []);

  // ── Load talent vehicles ──
  const refreshVehicles = async () => {
    if (!formData?.id) {
      setVehicles([]);
      return;
    }
    const { data, error } = await supabase
      .from('talent_vehicles')
      .select('id, make, model, year, color, photo_media_id, photo:media!talent_vehicles_photo_media_id_fkey(id,url,storage_path,status)')
      .eq('profile_id', formData.id)
      .order('created_at', { ascending: true });

    if (error) {
      console.error('Failed to load vehicles:', error);
      setVehicles([]);
      return;
    }

    setVehicles(data || []);
  };

  useEffect(() => {
    refreshVehicles();
  }, [formData?.id]);

  // ── Save Logic ──
  const handleSave = async (formPayload, privPayload) => {
    setIsSubmitting(true);
    setErrorMsg('');

    try {
      const { data: { user }, error: authError } = await supabase.auth.getUser();
      if (authError || !user) throw new Error('Not authenticated. Please log in again.');

      // 1. Normalize public profile data (v3.0 — strict types, dynamic pass-through)
      const normalizedPub = profileGuard.normalize(formPayload, user.id);

      // 2. Normalize private data — fallback to formPayload if privPayload is empty
      const privSource = (privPayload && Object.values(privPayload).some(v => v))
        ? privPayload
        : formPayload;
      const privData = profileGuard.normalizePrivate(privSource, user.id);

      // 3. Validate
      const validation = profileGuard.validate(normalizedPub);
      if (!validation.valid) {
        let errMsg = 'Invalid profile data.';
        if (validation.error === 'NAME_REQUIRED') errMsg = 'Both First Name and Last Name are required.';
        if (validation.error === 'GENDER_REQUIRED') errMsg = 'Gender is required.';
        if (validation.error === 'CITY_REQUIRED') errMsg = 'City is required.';
        if (validation.error === 'MISSING_AUTH_ID') errMsg = 'Authentication ID missing. Try logging in again.';
        throw new Error(errMsg);
      }

      // 4. Get ethnicity DIRECTLY from form (normalize strips it from normalizedPub)
      const selectedEthnicity = formPayload.ethnicity;
      const pubData = normalizedPub; // already clean — ethnicity was stripped by normalize()

      // 5. Extract relation IDs from original form payload
      const skillsToSave = profileGuard.getRelationIds(formPayload, 'skills');
      const langsToSave = profileGuard.getRelationIds(formPayload, 'languages');

      // ── DEBUG: Verify payload before upsert ──
      console.log("DB_PAYLOAD_CHECK:", pubData);

      // 6. Upsert profile (clean — no relational data)
      const { data: profile, error: pubError } = await supabase
        .from('profiles')
        .upsert(pubData, { onConflict: 'auth_id' })
        .select()
        .maybeSingle();

      if (pubError || !profile) {
        throw new Error(pubError?.message || 'Supabase error updating profile.');
      }

      // 7. Upsert private info
      const privRes = await supabase.from('profile_private_info').upsert(privData, { onConflict: 'auth_id' });
      if (privRes.error) throw new Error(privRes.error.message || 'Supabase error updating private info.');

      // 8–9. ATOMIC SYNC SKILLS & LANGUAGES via transactional RPC
      const skillsCanSync =
        !skillsLoadError &&
        skillsDictReadyRef.current &&
        Array.isArray(savedSkillsRef.current);

      const langsCanSync =
        !langsLoadError &&
        langsDictReadyRef.current &&
        Array.isArray(savedLangsRef.current);

      const skillIdsToSync =
        skillsCanSync && !areUuidSetsEqual(skillsToSave, savedSkillsRef.current)
          ? skillsToSave
          : null;

      const languageIdsToSync =
        langsCanSync && !areUuidSetsEqual(langsToSave, savedLangsRef.current)
          ? langsToSave
          : null;

      if (skillIdsToSync !== null || languageIdsToSync !== null) {
        const { error: syncError } = await supabase.rpc(
          'sync_talent_skills_and_languages',
          {
            p_skill_ids: skillIdsToSync,
            p_language_ids: languageIdsToSync
          }
        );
        if (syncError) {
          console.error('[RELATION_SYNC_FAILED]', syncError);
          throw syncError;
        }
        if (skillIdsToSync !== null) savedSkillsRef.current = skillIdsToSync;
        if (languageIdsToSync !== null) savedLangsRef.current = languageIdsToSync;
      }

      // 10. SYNC ETHNICITY — DELETE + INSERT (single value) using profile.id
      const { error: ethDelErr } = await supabase.from('user_ethnicities').delete().eq('user_id', profile.id);
      if (ethDelErr) { console.error('[RELATION_SYNC_FAILED]', ethDelErr); throw ethDelErr; }

      if (selectedEthnicity) {
        const { error: ethInsErr } = await supabase.from('user_ethnicities').insert({ user_id: profile.id, ethnicity_id: selectedEthnicity });
        if (ethInsErr) { console.error('[RELATION_SYNC_FAILED]', ethInsErr); throw ethInsErr; }
      }

      // ── Refresh Layout ──
      if (refreshProfile) refreshProfile();

    } catch (err) {
      console.error('[SAVE_FAILED]', err);
      setErrorMsg(err.message || 'Failed to save profile. Please try again.');
      throw err;
    } finally {
      setIsSubmitting(false);
    }
  };

  if (isLoading) {
    return (
      <div className="flex items-center justify-center h-full">
        <div className="animate-spin w-8 h-8 border-4 border-indigo-500 border-t-transparent rounded-full" />
      </div>
    );
  }

  return (
    <div className="px-6 py-5 flex flex-col gap-5">

      {/* ── Page Title ── */}
      <div className="flex items-center justify-between">
        <div>
          <h1 className="text-[24px] font-[900] text-white tracking-tight">Edit Professional Profile</h1>
          <p className="text-[13px] text-slate-400 font-medium">Update your professional details and credits.</p>
        </div>
      </div>

      {/* ── Profile Completion Banner ── */}
      {completionUser && (
        <ProfileCompletionBanner user={completionUser} mediaCount={profileMediaCount} />
      )}

      {/* ── Dictionary Load Errors ── */}
      {(skillsLoadError || langsLoadError) && (
        <div role="alert" className="p-4 bg-red-500/10 border border-red-500/30 text-red-400 text-xs font-bold rounded-xl space-y-1">
          {skillsLoadError && <p>{skillsLoadError}</p>}
          {langsLoadError && <p>{langsLoadError}</p>}
        </div>
      )}

      <TalentProfileForm
        initialData={formData}
        privateData={privateData}
        skillOptions={skillOptions}
        langOptions={langOptions}
        ethOptions={ethOptions}
        vehicles={vehicles}
        onVehicleAdded={refreshVehicles}
        onSubmit={handleSave}
        isSubmitting={isSubmitting}
        errorMsg={errorMsg}
        hideCancel={true}
      />
    </div>
  );
}