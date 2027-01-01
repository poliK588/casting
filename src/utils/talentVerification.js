import { isValidProfileImage } from './profilePhoto.js';

export const VERIFICATION_STATUSES = Object.freeze({
  VERIFIED: 'verified',
  UNVERIFIED: 'unverified',
});

export const BULK_VERIFY_MAX_CONCURRENCY = 4;

const MISSING_FIELD_LABELS = {
  first_name: 'First name',
  last_name: 'Last name',
  birth_date: 'Date of birth',
  gender: 'Gender',
  city: 'City',
  private_phone: 'Private phone',
  phone: 'Private phone',
  profile_photo: 'Profile photo',
  photo: 'Profile photo',
};

const hasText = (v) => typeof v === 'string' && v.trim() !== '';
const hasValue = (v) => v !== null && v !== undefined && String(v).trim() !== '';

/**
 * Parses PostgreSQL `DETAIL: Missing: first_name, profile_photo` strings
 * returned by public.set_talent_verification_status on SQLSTATE 23514.
 */
export function parseMissingEligibilityDetail(detail) {
  if (typeof detail !== 'string' || !detail.trim()) return [];
  const cleaned = detail.replace(/^Missing:\s*/i, '').trim();
  if (!cleaned) return [];
  return cleaned
    .split(',')
    .map((part) => part.trim())
    .filter(Boolean)
    .map((key) => MISSING_FIELD_LABELS[key] || key);
}

/**
 * Normalizes Supabase / PostgreSQL RPC errors from
 * public.set_talent_verification_status into a structured Error.
 */
export function formatVerificationError(error) {
  const code = error?.code || null;
  const rawMessage = typeof error?.message === 'string' ? error.message : '';
  const detail = typeof error?.details === 'string'
    ? error.details
    : (typeof error?.detail === 'string' ? error.detail : '');
  const missingFields = code === '23514' ? parseMissingEligibilityDetail(detail) : [];

  let message;
  switch (code) {
    case '23514':
      message = missingFields.length > 0
        ? `Cannot verify: missing ${missingFields.join(', ')}.`
        : 'Talent does not meet all casting eligibility requirements.';
      break;
    case '42501':
      message = /own verification status/i.test(rawMessage)
        ? 'Administrators cannot change their own verification status.'
        : 'Administrator privileges are required to change verification status.';
      break;
    case '28000':
      message = 'Authentication required. Please sign in again.';
      break;
    case '22023':
      message = /not a talent profile/i.test(rawMessage)
        ? 'Only talent profiles can be verified.'
        : 'Invalid verification request.';
      break;
    case 'P0002':
      message = 'Talent profile not found.';
      break;
    default:
      message = rawMessage || 'Unable to update verification status.';
      break;
  }

  const err = new Error(message);
  err.code = code;
  err.missingFields = missingFields;
  err.raw = error;
  return err;
}

/**
 * Determines whether a talent is RELIABLY KNOWN to be incomplete from already
 * loaded data, without ever inferring eligibility from image_url, completion
 * percentage, or verification_status.
 *
 * When required data is not loaded (e.g. privateInfo or profile media), this
 * returns `{ knownIncomplete: false }` so the server RPC remains authoritative.
 */
export function getKnownMissingEligibility(
  talent,
  { detailsData = null, mediaData = undefined, searchEligibilityFilter = null } = {}
) {
  const missingLabels = [];
  const add = (label) => {
    if (!missingLabels.includes(label)) missingLabels.push(label);
  };

  if (talent && typeof talent === 'object') {
    if (Object.prototype.hasOwnProperty.call(talent, 'first_name') && !hasText(talent.first_name)) {
      add(MISSING_FIELD_LABELS.first_name);
    }
    if (Object.prototype.hasOwnProperty.call(talent, 'last_name') && !hasText(talent.last_name)) {
      add(MISSING_FIELD_LABELS.last_name);
    }
    if (Object.prototype.hasOwnProperty.call(talent, 'gender') && !hasText(talent.gender)) {
      add(MISSING_FIELD_LABELS.gender);
    }
    if (Object.prototype.hasOwnProperty.call(talent, 'city') && !hasText(talent.city)) {
      add(MISSING_FIELD_LABELS.city);
    }
    if (Object.prototype.hasOwnProperty.call(talent, 'birth_date') && !hasValue(talent.birth_date)) {
      add(MISSING_FIELD_LABELS.birth_date);
    }
  }

  // Only inspect birth_date / private phone if DetailsTab actually loaded them.
  if (detailsData?.profile) {
    if (
      Object.prototype.hasOwnProperty.call(detailsData.profile, 'birth_date') &&
      !hasValue(detailsData.profile.birth_date)
    ) {
      add(MISSING_FIELD_LABELS.birth_date);
    }
  }
  if (detailsData?.privateInfoStatus === 'loaded' && detailsData?.privateInfo) {
    if (!hasText(detailsData.privateInfo.phone)) {
      add(MISSING_FIELD_LABELS.private_phone);
    }
  }

  // Only inspect profile photo if actual profile media rows were loaded (never image_url).
  if (Array.isArray(mediaData) && talent?.id) {
    const hasValidPhoto = mediaData.some((item) => isValidProfileImage(item, talent.id));
    if (!hasValidPhoto) {
      add(MISSING_FIELD_LABELS.profile_photo);
    }
  }

  const serverClassifiedIncomplete = searchEligibilityFilter === 'incomplete';
  const knownIncomplete = missingLabels.length > 0 || serverClassifiedIncomplete;

  let reason = null;
  if (missingLabels.length > 0) {
    reason = `Missing required: ${missingLabels.join(', ')}.`;
  } else if (serverClassifiedIncomplete) {
    reason = 'Profile is incomplete (missing required casting fields or profile photo).';
  }

  return {
    knownIncomplete,
    missingLabels,
    reason,
  };
}

/**
 * Builds an immutable bulk verification/revocation plan from selected IDs and
 * currently loaded talents.
 *
 * - Deduplicates IDs while preserving selection order.
 * - For verification: excludes already-verified and known-incomplete candidates.
 * - For revocation: excludes already-unverified candidates (never blocks incomplete).
 */
export function planBulkVerification(
  selectedIds,
  loadedTalents,
  targetStatus,
  { searchEligibilityFilter = null } = {}
) {
  const byId = new Map();
  (loadedTalents || []).forEach((t) => {
    if (t?.id) byId.set(t.id, t);
  });

  const seen = new Set();
  const targets = [];
  const skippedAlready = [];
  const skippedIncomplete = [];

  for (const rawId of selectedIds || []) {
    if (!rawId || seen.has(rawId)) continue;
    seen.add(rawId);

    const talent = byId.get(rawId);
    if (!talent) continue;

    const currentStatus = talent.verification_status === VERIFICATION_STATUSES.VERIFIED
      ? VERIFICATION_STATUSES.VERIFIED
      : VERIFICATION_STATUSES.UNVERIFIED;
    const item = { id: talent.id, name: talent.name || 'Unknown' };

    if (targetStatus === VERIFICATION_STATUSES.VERIFIED) {
      if (currentStatus === VERIFICATION_STATUSES.VERIFIED) {
        skippedAlready.push(item);
        continue;
      }
      const { knownIncomplete, reason } = getKnownMissingEligibility(talent, {
        searchEligibilityFilter,
      });
      if (knownIncomplete) {
        skippedIncomplete.push({ ...item, reason });
        continue;
      }
      targets.push(item);
    } else if (targetStatus === VERIFICATION_STATUSES.UNVERIFIED) {
      if (currentStatus === VERIFICATION_STATUSES.UNVERIFIED) {
        skippedAlready.push(item);
        continue;
      }
      targets.push(item);
    }
  }

  return Object.freeze({
    targetStatus,
    targets: Object.freeze(targets),
    skippedAlready: Object.freeze(skippedAlready),
    skippedIncomplete: Object.freeze(skippedIncomplete),
    skippedCount: skippedAlready.length + skippedIncomplete.length,
  });
}

/**
 * Executes a bulk verification/revocation snapshot using bounded concurrency
 * (strictly capped at BULK_VERIFY_MAX_CONCURRENCY = 4). Never auto-retries.
 */
export async function runBulkVerification({
  targets,
  targetStatus,
  invokeRpc,
  concurrency = BULK_VERIFY_MAX_CONCURRENCY,
  onProgress = null,
}) {
  const snapshot = Array.isArray(targets) ? [...targets] : [];
  const total = snapshot.length;
  const changed = [];
  const unchanged = [];
  const failed = [];

  if (total === 0) {
    return { changed, unchanged, failed };
  }

  const maxWorkers = Math.min(
    Math.max(1, Math.min(Number(concurrency) || BULK_VERIFY_MAX_CONCURRENCY, BULK_VERIFY_MAX_CONCURRENCY)),
    total
  );

  let nextIndex = 0;
  let completed = 0;

  const worker = async () => {
    while (true) {
      const idx = nextIndex++;
      if (idx >= total) return;
      const item = snapshot[idx];

      try {
        const res = await invokeRpc(item.id, targetStatus);
        if (res?.changed) {
          changed.push({ ...item, verification_status: res.verification_status });
        } else {
          unchanged.push({ ...item, verification_status: res?.verification_status ?? targetStatus });
        }
      } catch (err) {
        const formatted = err?.code !== undefined ? err : formatVerificationError(err);
        failed.push({
          ...item,
          code: formatted.code || null,
          message: formatted.message || 'Verification update failed.',
        });
      } finally {
        completed += 1;
        onProgress?.({ completed, total, current: item });
      }
    }
  };

  await Promise.all(Array.from({ length: maxWorkers }, () => worker()));
  return { changed, unchanged, failed };
}

/**
 * Builds one consolidated toast message & severity for a completed bulk run.
 * Distinguishes refresh failures from verification failures.
 */
export function formatBulkVerificationToast({
  targetStatus,
  changedCount = 0,
  unchangedCount = 0,
  skippedCount = 0,
  failedCount = 0,
  refreshFailed = false,
}) {
  const verb = targetStatus === VERIFICATION_STATUSES.VERIFIED ? 'verified' : 'revoked';
  const parts = [];

  if (changedCount > 0) parts.push(`${changedCount} ${verb}`);
  if (unchangedCount > 0) parts.push(`${unchangedCount} unchanged`);
  if (skippedCount > 0) parts.push(`${skippedCount} skipped`);
  if (failedCount > 0) parts.push(`${failedCount} failed`);

  let msg = parts.length > 0 ? `Verification update: ${parts.join(', ')}.` : 'No verification changes were made.';
  if (refreshFailed) {
    msg += ' Results could not be refreshed automatically—please refresh manually.';
  }

  let type = 'success';
  if (failedCount > 0 && changedCount === 0 && unchangedCount === 0) {
    type = 'error';
  } else if (failedCount > 0 || refreshFailed) {
    type = 'warning';
  }

  return { msg, type };
}
