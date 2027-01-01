import { supabase } from './supabaseClient';
import { compileSearchParams } from '../utils/queryCompiler';
import {
  VERIFICATION_STATUSES,
  formatVerificationError,
} from '../utils/talentVerification';

export const getTalents = async () => {
  const { data, error } = await supabase
    .from('profiles')
    .select(`
      *,
      user_skills(skill_id, skills(name)),
      user_languages(language_id, languages(name)),
      user_ethnicities(ethnicity_id, ethnicities(name))
    `)
    .eq('role', 'talent');

  if (error) {
    console.error('Error fetching talents:', error);
    return [];
  }
  return data;
};

export const addTalent = async (talentData) => {
  const { data, error } = await supabase
    .from('profiles')
    .upsert([talentData], { onConflict: 'id' })
    .select();

  if (error) {
    console.error('Error adding talent:', error);
    throw error;
  }
  return data;
};

export const getAvailability = async (talentId, year, month) => {
  const paddedMonth = String(month).padStart(2, '0');
  const lastDay = new Date(year, month, 0).getDate();
  const paddedLastDay = String(lastDay).padStart(2, '0');
  const { data, error } = await supabase
    .from('talent_availability')
    .select('*')
    .eq('talent_id', talentId)
    .gte('date', `${year}-${paddedMonth}-01`)
    .lte('date', `${year}-${paddedMonth}-${paddedLastDay}`);
  if (error) { console.error('Error fetching availability:', error); return []; }
  return data;
};

export const saveAvailability = async (talentId, availabilityMap) => {
  const entries = Object.entries(availabilityMap);
  const toUpsert = entries
    .filter(([_, status]) => status !== 'free')
    .map(([date, status]) => ({ talent_id: talentId, date, status }));
  const toDelete = entries
    .filter(([_, status]) => status === 'free')
    .map(([date]) => date);

  if (toUpsert.length > 0) {
    const { error } = await supabase
      .from('talent_availability')
      .upsert(toUpsert, { onConflict: 'talent_id,date' });
    if (error) { console.error('Error saving availability:', error); throw error; }
  }
  if (toDelete.length > 0) {
    const { error } = await supabase
      .from('talent_availability')
      .delete()
      .eq('talent_id', talentId)
      .in('date', toDelete);
    if (error) { console.error('Error deleting availability:', error); throw error; }
  }
};

export const calculateOverallStatus = (availabilityMap, year, month) => {
  const daysInMonth = new Date(year, month, 0).getDate();
  const statuses = Array.from({ length: daysInMonth }, (_, i) => {
    const date = `${year}-${String(month).padStart(2, '0')}-${String(i + 1).padStart(2, '0')}`;
    return availabilityMap[date] || 'free';
  });
  const hasAnyBusy = statuses.some(s => s === 'busy');
  const hasAnyPartial = statuses.some(s => s === 'partial');
  const allFree = statuses.every(s => s === 'free');

  if (allFree) return 'available';
  if (hasAnyBusy) return 'busy';
  if (hasAnyPartial) return 'partial';
  return 'available';
};

export const executeTalentSearch = async (searchState, abortSignal = null, mode = 'admin') => {
  const params = compileSearchParams(searchState, { mode });
  const options = abortSignal ? { signal: abortSignal } : {};
  
  const { data, error } = await supabase.rpc('search_talents', params, options);
  
  if (error) throw error;
  return data;
};

/**
 * Invokes the deployed public.set_talent_verification_status(uuid, text) RPC.
 * Never performs direct updates to public.profiles.
 *
 * @param {string} profileId
 * @param {'verified'|'unverified'} status
 * @param {object} [client=supabase] optional client override for mocked tests
 * @returns {Promise<{ profile_id: string, verification_status: string, changed: boolean }>}
 */
export const setTalentVerificationStatus = async (profileId, status, client = supabase) => {
  if (typeof profileId !== 'string' || !profileId.trim()) {
    throw formatVerificationError({ code: '22023', message: 'Profile id is required' });
  }
  if (status !== VERIFICATION_STATUSES.VERIFIED && status !== VERIFICATION_STATUSES.UNVERIFIED) {
    throw formatVerificationError({ code: '22023', message: 'Unsupported verification status' });
  }

  const { data, error } = await client.rpc('set_talent_verification_status', {
    p_profile_id: profileId,
    p_status: status,
  });

  if (error) {
    throw formatVerificationError(error);
  }

  if (!data || typeof data !== 'object' || !data.profile_id || !data.verification_status) {
    throw formatVerificationError({
      code: null,
      message: 'Unexpected response from verification service.',
    });
  }

  return {
    profile_id: data.profile_id,
    verification_status: data.verification_status,
    changed: Boolean(data.changed),
  };
};
