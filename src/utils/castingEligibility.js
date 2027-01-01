// Casting search eligibility (frontend mirror of the CH-009.6.4.2 server rules).
//
// A Talent is "Ready for Casting" when ALL seven requirements hold:
//   1. non-empty trimmed first_name
//   2. non-empty trimmed last_name
//   3. non-null birth_date
//   4. non-empty trimmed gender
//   5. non-empty trimmed city
//   6. non-empty private phone (profile_private_info.phone)
//   7. at least one valid profile image (see isValidProfileImage)
//
// Deliberately NOT used: image_url / heroImg, general media count,
// verification_status, or profile completion percentage.

import { isValidProfileImage } from './profilePhoto';

// Ordered: this is the priority order in which missing items are reported.
export const CASTING_REQUIREMENT_ORDER = [
  'first_name',
  'last_name',
  'birth_date',
  'gender',
  'city',
  'phone',
  'photo',
];

export const CASTING_REQUIREMENTS = {
  first_name: { label: 'First name',    fieldId: 'field-first_name', cta: 'Add first name',   message: 'Your first name is required to appear in casting search results.' },
  last_name:  { label: 'Last name',     fieldId: 'field-last_name',  cta: 'Add last name',    message: 'Your last name is required to appear in casting search results.' },
  birth_date: { label: 'Date of birth', fieldId: 'field-birth_date', cta: 'Add date of birth', message: 'Your date of birth is required to appear in casting search results.' },
  gender:     { label: 'Gender',        fieldId: 'field-gender',     cta: 'Select gender',    message: 'Your gender is required to appear in casting search results.' },
  city:       { label: 'City',          fieldId: 'field-city',       cta: 'Select city',      message: 'Your city is required to appear in casting search results.' },
  phone:      { label: 'Private phone', fieldId: 'field-phone',      cta: 'Add phone number', message: 'Your private phone number is required to appear in casting search results.' },
  photo:      { label: 'Profile photo', fieldId: 'section-media',    cta: 'Upload a profile photo', message: 'At least one profile photo is required to appear in casting search results.' },
};

const hasText = (v) => typeof v === 'string' && v.trim() !== '';
const hasValue = (v) => v !== null && v !== undefined && String(v).trim() !== '';

/**
 * @param {object}  input
 * @param {object}  input.profile      raw profiles row (needs id, first_name, last_name, birth_date, gender, city)
 * @param {object|null} input.privateInfo  profile_private_info row; `null` = loaded but no row; `undefined` = not loaded
 * @param {Array}   input.mediaItems   loaded profile media rows; `undefined` = not loaded
 * @returns {{ status: 'ready'|'not_ready'|'unknown', eligible: boolean, missing: string[], firstMissing: string|null }}
 *   'unknown' is returned while required data is unavailable, so callers never
 *   show a false "incomplete" state.
 */
export function evaluateCastingEligibility({ profile, privateInfo, mediaItems } = {}) {
  if (!profile || !profile.id || privateInfo === undefined || !Array.isArray(mediaItems)) {
    return { status: 'unknown', eligible: false, missing: [], firstMissing: null };
  }

  const ok = {
    first_name: hasText(profile.first_name),
    last_name: hasText(profile.last_name),
    birth_date: hasValue(profile.birth_date),
    gender: hasText(profile.gender),
    city: hasText(profile.city),
    phone: hasText(privateInfo?.phone),
    photo: mediaItems.some((m) => isValidProfileImage(m, profile.id)),
  };

  const missing = CASTING_REQUIREMENT_ORDER.filter((k) => !ok[k]);
  const eligible = missing.length === 0;
  return {
    status: eligible ? 'ready' : 'not_ready',
    eligible,
    missing,
    firstMissing: missing[0] || null,
  };
}

/**
 * Toast text after a successful save, based on confirmed saved data.
 * Unknown readiness never invents a count.
 */
export function formatSaveMessage(readiness) {
  if (!readiness || readiness.status === 'unknown') return 'Profile saved.';
  if (readiness.eligible) return 'Profile saved successfully.';
  const n = readiness.missing.length;
  return `Profile saved. ${n} required item${n === 1 ? '' : 's'} remaining.`;
}
