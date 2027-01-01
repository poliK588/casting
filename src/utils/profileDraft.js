// Live (unsaved) profile feedback for the Talent Profile editing page.
//
// The draft is the TalentProfileForm's in-memory state. Casting readiness that
// is "confirmed" is always evaluated from the last successfully SAVED snapshot,
// never from unsaved draft values. Pure functions only: no network, no state.

import { evaluateCastingEligibility } from './castingEligibility';

const ISO_DATE = /^(\d{4})-(\d{2})-(\d{2})$/;

// Complete, real calendar date, not in the future, year >= 1900.
// Incomplete / invalid <input type="date"> values arrive as '' and never count.
export function isValidBirthDate(value, now = new Date()) {
  if (typeof value !== 'string') return false;
  const m = ISO_DATE.exec(value.trim());
  if (!m) return false;
  const [y, mo, d] = [Number(m[1]), Number(m[2]), Number(m[3])];
  if (y < 1900) return false;
  const dt = new Date(Date.UTC(y, mo - 1, d));
  if (dt.getUTCFullYear() !== y || dt.getUTCMonth() !== mo - 1 || dt.getUTCDate() !== d) return false;
  return dt.getTime() <= Date.UTC(now.getFullYear(), now.getMonth(), now.getDate());
}

// Shape consumed by ProfileCompletionBanner.buildChecks (the scoring formula
// itself is NOT duplicated). Photo/media inputs stay persisted (heroImg from
// persistedUser, mediaCount from the caller).
export function buildDraftCompletionUser(form, persistedUser) {
  const f = form || {};
  return {
    ...persistedUser,
    height_ft: f.height_ft,
    height_in: f.height_in,
    weight_lbs: f.weight_lbs,
    skills: Array.isArray(f.skills) ? f.skills : [],
    languages: Array.isArray(f.languages) ? f.languages : [],
    union_status: f.union_status,
    _raw: {
      ...(persistedUser?._raw || {}),
      birth_date: isValidBirthDate(f.birth_date) ? f.birth_date : null,
      city: String(f.city ?? '').trim(),
      // Saving falls back to Ontario when province is empty (profileGuard.normalize)
      province: f.province || 'Ontario',
      description: f.description,
    },
  };
}

const evalValues = (form, priv, profileId, mediaItems) =>
  evaluateCastingEligibility({
    profile: { ...(form || {}), id: profileId, birth_date: isValidBirthDate(form?.birth_date) ? form.birth_date : null },
    privateInfo: priv || {},
    mediaItems,
  });

/**
 * @param {object|null} draft  { form, priv, snapshot, privSnapshot } emitted by the form
 * @returns {{ isDraft: boolean, user: object, readiness: object }}
 */
export function buildDraftFeedback({ draft, completionUser, mediaItems, profileId, fallbackReadiness }) {
  if (!draft || !draft.snapshot || !completionUser) {
    return { isDraft: false, user: completionUser, readiness: fallbackReadiness };
  }

  const user = buildDraftCompletionUser(draft.form, completionUser);
  const current = evalValues(draft.form, draft.priv, profileId, mediaItems);
  const confirmed = evalValues(draft.snapshot, draft.privSnapshot, profileId, mediaItems);

  // Required data unavailable: keep persisted readiness, still show live strength.
  if (current.status === 'unknown' || confirmed.status === 'unknown') {
    return { isDraft: true, user, readiness: fallbackReadiness };
  }

  let readiness;
  if (current.eligible && confirmed.eligible) {
    readiness = { status: 'ready', eligible: true, missing: [], firstMissing: null };
  } else if (current.eligible) {
    // Complete in the draft, but not yet persisted
    readiness = { status: 'not_ready', eligible: false, missing: confirmed.missing, firstMissing: confirmed.firstMissing, draftState: 'draft_complete' };
  } else if (confirmed.eligible) {
    // Saved profile is eligible; the unsaved draft removed a mandatory item
    readiness = { status: 'not_ready', eligible: false, missing: current.missing, firstMissing: current.firstMissing, draftState: 'unsaved_missing' };
  } else {
    readiness = { status: 'not_ready', eligible: false, missing: current.missing, firstMissing: current.firstMissing };
  }
  return { isDraft: true, user, readiness };
}
