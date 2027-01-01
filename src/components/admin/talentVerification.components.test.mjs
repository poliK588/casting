import { describe, it, before, after } from 'node:test';
import assert from 'node:assert/strict';
import React from 'react';
import { renderToStaticMarkup } from 'react-dom/server';
import { createServer } from 'vite';

let server;
let AppContext;
let TalentCard;
let VerificationConfirmDialog;
let setTalentVerificationStatus;

before(async () => {
  server = await createServer({
    server: { middlewareMode: true, hmr: false },
    appType: 'custom',
    logLevel: 'silent',
    optimizeDeps: { noDiscovery: true },
  });
  ({ AppContext } = await server.ssrLoadModule('/src/context/AppContext.jsx'));
  ({ default: TalentCard } = await server.ssrLoadModule('/src/components/admin/TalentCard.jsx'));
  ({ default: VerificationConfirmDialog } = await server.ssrLoadModule('/src/components/admin/VerificationConfirmDialog.jsx'));
  ({ setTalentVerificationStatus } = await server.ssrLoadModule('/src/services/talentService.js'));
});

after(async () => {
  if (server) await server.close();
});

const mockAppValue = {
  shortlist: new Set(['t-verified']),
  toggleShortlist: () => {},
  setTalentModal: () => {},
  showToast: () => {},
};

const verifiedTalent = {
  id: 't-verified',
  name: 'Alice Verified',
  first_name: 'Alice',
  last_name: 'Verified',
  age: 28,
  city: 'Toronto',
  gender: 'Female',
  status: 'available',
  union_status: 'ACTRA',
  verification_status: 'verified',
  img: null,
  skillNames: ['Acting'],
};

const unverifiedTalent = {
  ...verifiedTalent,
  id: 't-unverified',
  name: 'Bob Unverified',
  verification_status: 'unverified',
};

describe('CH-009.6.6.4 — talentService.setTalentVerificationStatus (mocked Supabase RPC)', () => {
  it('calls set_talent_verification_status RPC and never touches profiles table directly', async () => {
    const calls = [];
    const mockClient = {
      from() {
        throw new Error('Must not call direct profiles update');
      },
      async rpc(name, params) {
        calls.push({ name, params });
        return {
          data: { profile_id: params.p_profile_id, verification_status: params.p_status, changed: true },
          error: null,
        };
      },
    };

    const res = await setTalentVerificationStatus('t-unverified', 'verified', mockClient);
    assert.deepEqual(res, {
      profile_id: 't-unverified',
      verification_status: 'verified',
      changed: true,
    });
    assert.equal(calls.length, 1);
    assert.equal(calls[0].name, 'set_talent_verification_status');
    assert.deepEqual(calls[0].params, { p_profile_id: 't-unverified', p_status: 'verified' });
  });

  it('rejects unsupported status client-side without calling RPC', async () => {
    let called = false;
    const mockClient = {
      async rpc() {
        called = true;
        return { data: null, error: null };
      },
    };
    await assert.rejects(
      () => setTalentVerificationStatus('t-1', 'pending', mockClient),
      (err) => err.code === '22023'
    );
    assert.equal(called, false);
  });

  it('surfaces 23514 eligibility error and 42501 unauthorized error cleanly', async () => {
    const eligClient = {
      async rpc() {
        return { data: null, error: { code: '23514', message: 'Not eligible', details: 'Missing: city, profile_photo' } };
      },
    };
    await assert.rejects(
      () => setTalentVerificationStatus('t-1', 'verified', eligClient),
      (err) => err.code === '23514' && /City, Profile photo/.test(err.message)
    );

    const authClient = {
      async rpc() {
        return { data: null, error: { code: '42501', message: 'Administrator privileges required' } };
      },
    };
    await assert.rejects(
      () => setTalentVerificationStatus('t-1', 'verified', authClient),
      (err) => err.code === '42501' && /Administrator privileges/.test(err.message)
    );
  });
});

describe('CH-009.6.6.4 — React component rendering (TalentCard & VerificationConfirmDialog)', () => {
  it('renders blue verification shield ONLY for verified talent and hides checkboxes in normal mode', () => {
    const verifiedHtml = renderToStaticMarkup(
      React.createElement(
        AppContext.Provider,
        { value: mockAppValue },
        React.createElement(TalentCard, { talent: verifiedTalent, selectionMode: false })
      )
    );
    assert.match(verifiedHtml, /title="Verified Talent"/);
    assert.doesNotMatch(verifiedHtml, /type="checkbox"/);

    const unverifiedHtml = renderToStaticMarkup(
      React.createElement(
        AppContext.Provider,
        { value: mockAppValue },
        React.createElement(TalentCard, { talent: unverifiedTalent, selectionMode: false })
      )
    );
    assert.doesNotMatch(unverifiedHtml, /title="Verified Talent"/);
    assert.doesNotMatch(unverifiedHtml, /type="checkbox"/);
  });

  it('renders selection checkbox & selected border in selection mode while preserving Shortlist independently', () => {
    const selectedHtml = renderToStaticMarkup(
      React.createElement(
        AppContext.Provider,
        { value: mockAppValue },
        React.createElement(TalentCard, {
          talent: unverifiedTalent, // NOT shortlisted, IS selected
          selectionMode: true,
          selected: true,
          onToggleSelect: () => {},
        })
      )
    );
    assert.match(selectedHtml, /type="checkbox"/);
    assert.match(selectedHtml, /aria-label="Select Bob Unverified"/);
    assert.match(selectedHtml, /checked=""/);
    assert.match(selectedHtml, /border-indigo-500/);
    // Shortlist remains independent: Bob is still not shortlisted
    assert.match(selectedHtml, /title="Add to shortlist"/);
  });

  it('renders VerificationConfirmDialog with target and skipped counts', () => {
    const html = renderToStaticMarkup(
      React.createElement(VerificationConfirmDialog, {
        open: true,
        title: 'Verify Selected Talents',
        message: 'Confirm manual verification for 2 selected talents?',
        details: [
          '2 candidates will be verified.',
          '1 skipped (already verified).',
          '1 skipped (incomplete profile).',
        ],
        confirmLabel: 'Verify (2)',
        onConfirm: () => {},
        onCancel: () => {},
      })
    );
    assert.match(html, /role="dialog"/);
    assert.match(html, /Verify Selected Talents/);
    assert.match(html, /2 candidates will be verified\./);
    assert.match(html, /1 skipped \(already verified\)\./);
    assert.match(html, /1 skipped \(incomplete profile\)\./);
    assert.match(html, /Verify \(2\)/);
    assert.match(html, /Cancel/);
  });
});
