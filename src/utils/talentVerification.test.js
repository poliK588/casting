import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import {
  VERIFICATION_STATUSES,
  BULK_VERIFY_MAX_CONCURRENCY,
  parseMissingEligibilityDetail,
  formatVerificationError,
  getKnownMissingEligibility,
  planBulkVerification,
  runBulkVerification,
  formatBulkVerificationToast,
} from './talentVerification.js';
import {
  getSelectionFilterKey,
  reconcileSelectedIds,
} from '../hooks/useAdminSelection.js';
import { DEFAULT_STATE } from './queryCompiler.js';

// Mocked RPC wrapper matching setTalentVerificationStatus behavior without live Supabase.
function createMockRpcService(handler) {
  const calls = [];
  const client = {
    from() {
      throw new Error('Direct table update to profiles is forbidden');
    },
    async rpc(fnName, params) {
      calls.push({ fnName, params });
      return handler(fnName, params);
    },
  };
  return { client, calls };
}

describe('CH-009.6.6.4 — Verification error parsing & RPC contract', () => {
  it('parses 23514 missing eligibility details into human-readable labels', () => {
    const labels = parseMissingEligibilityDetail('Missing: first_name, private_phone, profile_photo');
    assert.deepEqual(labels, ['First name', 'Private phone', 'Profile photo']);

    const err = formatVerificationError({
      code: '23514',
      message: 'Talent does not meet casting eligibility requirements',
      details: 'Missing: city, profile_photo',
    });
    assert.equal(err.code, '23514');
    assert.deepEqual(err.missingFields, ['City', 'Profile photo']);
    assert.match(err.message, /Cannot verify: missing City, Profile photo\./);
  });

  it('maps 42501, 28000, 22023, and P0002 structured errors cleanly', () => {
    assert.match(
      formatVerificationError({ code: '42501', message: 'Administrator privileges required' }).message,
      /Administrator privileges/
    );
    assert.match(
      formatVerificationError({ code: '42501', message: 'Administrators cannot change their own verification status' }).message,
      /own verification status/
    );
    assert.match(
      formatVerificationError({ code: '28000', message: 'Authentication required' }).message,
      /Authentication required/
    );
    assert.match(
      formatVerificationError({ code: '22023', message: 'Target profile is not a talent profile' }).message,
      /Only talent profiles/
    );
    assert.match(
      formatVerificationError({ code: 'P0002', message: 'Talent profile not found' }).message,
      /not found/
    );
  });
});

describe('CH-009.6.6.4 — Known-incomplete eligibility detection', () => {
  it('never infers incompleteness from image_url, completion %, or verification_status alone', () => {
    const talent = {
      id: 't-1',
      first_name: 'Jane',
      last_name: 'Doe',
      gender: 'Female',
      city: 'Toronto',
      image_url: null,
      completion: 15,
      verification_status: 'unverified',
    };
    const res = getKnownMissingEligibility(talent);
    assert.equal(res.knownIncomplete, false);
    assert.deepEqual(res.missingLabels, []);
  });

  it('detects reliably known missing fields and loaded media/private info gaps', () => {
    const talent = {
      id: 't-2',
      first_name: '  ',
      last_name: 'Smith',
      gender: '',
      city: 'Toronto',
    };
    const res = getKnownMissingEligibility(talent, {
      detailsData: {
        profile: { birth_date: null },
        privateInfoStatus: 'loaded',
        privateInfo: { phone: '   ' },
      },
      mediaData: [
        { id: 'm1', profile_id: 't-2', type: 'video', media_context: 'profile', status: 'ready', deleted_at: null },
        { id: 'm2', profile_id: 't-2', type: 'image', media_context: 'vehicle', status: 'ready', deleted_at: null },
      ],
    });
    assert.equal(res.knownIncomplete, true);
    assert.deepEqual(res.missingLabels, [
      'First name',
      'Gender',
      'Date of birth',
      'Private phone',
      'Profile photo',
    ]);
  });

  it('treats server-filtered incomplete view as known incomplete', () => {
    const talent = { id: 't-3', first_name: 'A', last_name: 'B', gender: 'Male', city: 'Ottawa' };
    const res = getKnownMissingEligibility(talent, { searchEligibilityFilter: 'incomplete' });
    assert.equal(res.knownIncomplete, true);
    assert.match(res.reason, /incomplete/i);
  });
});

describe('CH-009.6.6.4 — Bulk verification planning & execution', () => {
  const talents = [
    { id: '1', name: 'Verified One', first_name: 'V', last_name: 'One', gender: 'F', city: 'Toronto', verification_status: 'verified' },
    { id: '2', name: 'Unverified Ready', first_name: 'U', last_name: 'Ready', gender: 'M', city: 'Toronto', verification_status: 'unverified' },
    { id: '3', name: 'Unverified Incomplete', first_name: 'U', last_name: 'Inc', gender: 'M', city: '', verification_status: 'unverified' },
    { id: '4', name: 'Verified Incomplete', first_name: 'V', last_name: 'Inc', gender: '', city: '', verification_status: 'verified' },
  ];

  it('deduplicates IDs and excludes already-verified and known-incomplete on verify', () => {
    const plan = planBulkVerification(['1', '2', '2', '3', '4', 'missing'], talents, VERIFICATION_STATUSES.VERIFIED);
    assert.deepEqual(plan.targets.map((t) => t.id), ['2']);
    assert.deepEqual(plan.skippedAlready.map((t) => t.id), ['1', '4']);
    assert.deepEqual(plan.skippedIncomplete.map((t) => t.id), ['3']);
    assert.equal(plan.skippedCount, 3);
    assert.ok(Object.isFrozen(plan));
    assert.ok(Object.isFrozen(plan.targets));
  });

  it('excludes already-unverified on revoke and allows revoking incomplete verified profiles', () => {
    const plan = planBulkVerification(['1', '2', '3', '4', '4'], talents, VERIFICATION_STATUSES.UNVERIFIED);
    assert.deepEqual(plan.targets.map((t) => t.id), ['1', '4']);
    assert.deepEqual(plan.skippedAlready.map((t) => t.id), ['2', '3']);
    assert.equal(plan.skippedIncomplete.length, 0);
    assert.equal(plan.skippedCount, 2);
  });

  it('enforces maximum concurrency of 4, handles partial failures, and never auto-retries', async () => {
    const targets = Array.from({ length: 12 }, (_, i) => ({ id: `id-${i + 1}`, name: `Talent ${i + 1}` }));
    let inFlight = 0;
    let peakConcurrency = 0;
    const invocationCount = new Map();
    const progressEvents = [];

    const outcome = await runBulkVerification({
      targets,
      targetStatus: VERIFICATION_STATUSES.VERIFIED,
      concurrency: 10, // Attempt to exceed cap — must still cap at 4
      onProgress: (p) => progressEvents.push(p),
      invokeRpc: async (id, status) => {
        invocationCount.set(id, (invocationCount.get(id) || 0) + 1);
        inFlight += 1;
        peakConcurrency = Math.max(peakConcurrency, inFlight);
        await new Promise((r) => setTimeout(r, 8));
        inFlight -= 1;

        if (id === 'id-3' || id === 'id-9') {
          throw formatVerificationError({ code: '23514', details: 'Missing: profile_photo' });
        }
        if (id === 'id-5') {
          return { profile_id: id, verification_status: status, changed: false };
        }
        return { profile_id: id, verification_status: status, changed: true };
      },
    });

    assert.equal(BULK_VERIFY_MAX_CONCURRENCY, 4);
    assert.ok(peakConcurrency <= 4, `Expected peak concurrency <= 4, got ${peakConcurrency}`);
    assert.equal(peakConcurrency, 4);
    assert.equal(outcome.changed.length, 9);
    assert.equal(outcome.unchanged.length, 1);
    assert.equal(outcome.failed.length, 2);
    assert.deepEqual(outcome.failed.map((f) => f.id).sort(), ['id-3', 'id-9']);
    assert.equal(progressEvents.length, 12);
    assert.equal(progressEvents[11].completed, 12);

    // Every target must have been called exactly once (no automatic mutation retries).
    for (const t of targets) {
      assert.equal(invocationCount.get(t.id), 1);
    }
  });

  it('formats consolidated toast and distinguishes refresh failure from verification failure', () => {
    const okToast = formatBulkVerificationToast({
      targetStatus: VERIFICATION_STATUSES.VERIFIED,
      changedCount: 3,
      unchangedCount: 1,
      skippedCount: 2,
      failedCount: 0,
      refreshFailed: false,
    });
    assert.equal(okToast.type, 'success');
    assert.equal(okToast.msg, 'Verification update: 3 verified, 1 unchanged, 2 skipped.');

    const refreshWarn = formatBulkVerificationToast({
      targetStatus: VERIFICATION_STATUSES.VERIFIED,
      changedCount: 2,
      unchangedCount: 0,
      skippedCount: 0,
      failedCount: 0,
      refreshFailed: true,
    });
    assert.equal(refreshWarn.type, 'warning');
    assert.match(refreshWarn.msg, /2 verified/);
    assert.match(refreshWarn.msg, /could not be refreshed/i);

    const partialWarn = formatBulkVerificationToast({
      targetStatus: VERIFICATION_STATUSES.VERIFIED,
      changedCount: 1,
      unchangedCount: 0,
      skippedCount: 1,
      failedCount: 2,
      refreshFailed: false,
    });
    assert.equal(partialWarn.type, 'warning');
    assert.equal(partialWarn.msg, 'Verification update: 1 verified, 1 skipped, 2 failed.');

    const allFail = formatBulkVerificationToast({
      targetStatus: VERIFICATION_STATUSES.VERIFIED,
      changedCount: 0,
      unchangedCount: 0,
      skippedCount: 0,
      failedCount: 2,
      refreshFailed: false,
    });
    assert.equal(allFail.type, 'error');
  });
});

describe('CH-009.6.6.4 — Selection lifecycle (Load More, filter reset, refresh pruning)', () => {
  it('preserves filter key across pagination offset changes (Load More) and changes on filter updates', () => {
    const page1 = { ...DEFAULT_STATE, pagination: { limit: 50, offset: 0 } };
    const page2 = { ...DEFAULT_STATE, pagination: { limit: 50, offset: 50 } };
    const filtered = {
      ...DEFAULT_STATE,
      facets: { ...DEFAULT_STATE.facets, verification_status: ['unverified'] },
      pagination: { limit: 50, offset: 0 },
    };

    const k1 = getSelectionFilterKey(page1);
    const k2 = getSelectionFilterKey(page2);
    const k3 = getSelectionFilterKey(filtered);

    assert.equal(k1, k2);
    assert.notEqual(k1, k3);
  });

  it('clears selection on filter change and prunes disappeared IDs after refresh', () => {
    const initial = { filterKey: 'k1', ids: new Set(['a', 'b', 'c']) };

    // Same filter key, candidate 'b' removed after refresh:
    const pruned = reconcileSelectedIds(initial, 'k1', new Set(['a', 'c', 'd']));
    assert.deepEqual([...pruned], ['a', 'c']);

    // Filter key changed:
    const reset = reconcileSelectedIds(initial, 'k2', new Set(['a', 'b', 'c']));
    assert.equal(reset.size, 0);
  });

  it('verifies mock RPC client rejects direct table updates', async () => {
    const { client, calls } = createMockRpcService(async (fnName, params) => ({
      data: { profile_id: params.p_profile_id, verification_status: params.p_status, changed: true },
      error: null,
    }));
    assert.throws(() => client.from('profiles'), /forbidden/i);
    const res = await client.rpc('set_talent_verification_status', {
      p_profile_id: 'u-1',
      p_status: 'verified',
    });
    assert.equal(calls.length, 1);
    assert.equal(res.data.changed, true);
  });
});
