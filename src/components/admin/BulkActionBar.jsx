import React, { useContext, useEffect, useRef, useState } from 'react';
import { AppContext } from '../../context/AppContext';
import { useSearch } from '../../context/SearchContext';
import { setTalentVerificationStatus } from '../../services/talentService';
import {
  VERIFICATION_STATUSES,
  BULK_VERIFY_MAX_CONCURRENCY,
  planBulkVerification,
  runBulkVerification,
  formatBulkVerificationToast,
} from '../../utils/talentVerification';
import VerificationConfirmDialog from './VerificationConfirmDialog';
import Icon from '../shared/Icon';

/**
 * Contextual bulk action toolbar displayed only in Admin selection mode.
 */
export default function BulkActionBar({
  selection,
  isBulkRunning,
  setIsBulkRunning,
  invokeVerification = setTalentVerificationStatus,
}) {
  const { showToast } = useContext(AppContext);
  const { results, state, refreshResults } = useSearch();
  const selectAllRef = useRef(null);
  const runningRef = useRef(false);

  const [pendingPlan, setPendingPlan] = useState(null);
  const [progress, setProgress] = useState(null); // { completed, total, targetStatus }

  useEffect(() => {
    if (selectAllRef.current) {
      selectAllRef.current.indeterminate = selection.someLoadedSelected;
    }
  }, [selection.someLoadedSelected]);

  const openConfirmation = (targetStatus) => {
    if (runningRef.current || isBulkRunning || selection.selectedCount === 0) return;
    const plan = planBulkVerification(selection.selectedIds, results, targetStatus, {
      searchEligibilityFilter: state?.eligibility ?? null,
    });
    setPendingPlan(plan);
  };

  const handleConfirmBulk = async () => {
    if (!pendingPlan || runningRef.current || isBulkRunning) return;
    if (pendingPlan.targets.length === 0) {
      setPendingPlan(null);
      return;
    }

    // Freeze snapshot before launching any RPC calls.
    const frozenPlan = pendingPlan;
    setPendingPlan(null);
    runningRef.current = true;
    setIsBulkRunning(true);
    setProgress({ completed: 0, total: frozenPlan.targets.length, targetStatus: frozenPlan.targetStatus });

    try {
      const outcome = await runBulkVerification({
        targets: frozenPlan.targets,
        targetStatus: frozenPlan.targetStatus,
        invokeRpc: invokeVerification,
        concurrency: BULK_VERIFY_MAX_CONCURRENCY,
        onProgress: ({ completed, total }) => {
          setProgress({ completed, total, targetStatus: frozenPlan.targetStatus });
        },
      });

      const succeededCount = outcome.changed.length + outcome.unchanged.length;
      let refreshFailed = false;

      // Refresh search results ONCE for the entire batch if any operation succeeded.
      if (succeededCount > 0) {
        try {
          const refreshed = await refreshResults();
          if (refreshed === false) refreshFailed = true;
        } catch {
          refreshFailed = true;
        }
      }

      const toast = formatBulkVerificationToast({
        targetStatus: frozenPlan.targetStatus,
        changedCount: outcome.changed.length,
        unchangedCount: outcome.unchanged.length,
        skippedCount: frozenPlan.skippedCount,
        failedCount: outcome.failed.length,
        refreshFailed,
      });
      showToast?.(toast.msg, toast.type);

      if (outcome.failed.length === 0) {
        // Complete success: exit selection mode and clear selection.
        runningRef.current = false;
        setIsBulkRunning(false);
        setProgress(null);
        // Directly clear and exit (selection.exitSelectionMode checks isBusy from closure,
        // so pass a clean reset via replaceSelection + exit on next tick or dedicated setter).
        selection.forceExitSelectionMode();
      } else {
        // Partial or total failure: retain only failed candidates for inspection/retry.
        selection.replaceSelection(outcome.failed.map((f) => f.id));
      }
    } finally {
      runningRef.current = false;
      setIsBulkRunning(false);
      setProgress(null);
    }
  };

  const confirmDetails = [];
  if (pendingPlan) {
    const isVerify = pendingPlan.targetStatus === VERIFICATION_STATUSES.VERIFIED;
    confirmDetails.push(
      `${pendingPlan.targets.length} candidate${pendingPlan.targets.length === 1 ? '' : 's'} will be ${isVerify ? 'verified' : 'revoked'}.`
    );
    if (pendingPlan.skippedAlready.length > 0) {
      confirmDetails.push(
        `${pendingPlan.skippedAlready.length} skipped (already ${isVerify ? 'verified' : 'unverified'}).`
      );
    }
    if (pendingPlan.skippedIncomplete.length > 0) {
      confirmDetails.push(
        `${pendingPlan.skippedIncomplete.length} skipped (incomplete profile).`
      );
    }
  }

  return (
    <>
      <div
        role="region"
        aria-label="Bulk talent verification controls"
        className="flex flex-wrap items-center justify-between gap-2 px-5 py-2 bg-indigo-50/70 border-b border-indigo-200/80 flex-shrink-0"
      >
        <div className="flex items-center gap-3 min-w-0">
          <label className="inline-flex items-center gap-2 text-xs font-semibold text-slate-700 cursor-pointer select-none">
            <input
              ref={selectAllRef}
              type="checkbox"
              className="custom-cb"
              checked={selection.allLoadedSelected}
              onChange={selection.toggleSelectAllLoaded}
              disabled={isBulkRunning || selection.loadedCount === 0}
              aria-label="Select all loaded candidates"
            />
            <span>Select all loaded ({selection.loadedCount})</span>
          </label>

          <span className="inline-flex items-center px-2 py-0.5 rounded-full bg-indigo-100 text-indigo-800 text-xs font-bold">
            {selection.selectedCount} selected
          </span>

          {progress && (
            <span className="inline-flex items-center gap-1.5 text-xs font-semibold text-indigo-700" role="status" aria-live="polite">
              <svg className="animate-spin h-3.5 w-3.5" fill="none" viewBox="0 0 24 24" aria-hidden="true">
                <circle className="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" strokeWidth="4" />
                <path className="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8V0C5.373 0 0 5.373 0 12h4z" />
              </svg>
              {progress.targetStatus === VERIFICATION_STATUSES.VERIFIED ? 'Verifying' : 'Revoking'} {progress.completed} of {progress.total}…
            </span>
          )}
        </div>

        <div className="flex items-center gap-2 flex-wrap">
          <button
            type="button"
            onClick={() => openConfirmation(VERIFICATION_STATUSES.VERIFIED)}
            disabled={isBulkRunning || selection.selectedCount === 0}
            className="h-7 px-3 inline-flex items-center gap-1.5 rounded-lg bg-indigo-600 hover:bg-indigo-700 text-white text-xs font-bold transition-colors disabled:opacity-50 disabled:cursor-not-allowed"
          >
            <Icon name="shield" size={12} color="currentColor" />
            Verify Selected
          </button>

          <button
            type="button"
            onClick={() => openConfirmation(VERIFICATION_STATUSES.UNVERIFIED)}
            disabled={isBulkRunning || selection.selectedCount === 0}
            className="h-7 px-3 inline-flex items-center gap-1.5 rounded-lg border border-amber-300 bg-white hover:bg-amber-50 text-amber-800 text-xs font-bold transition-colors disabled:opacity-50 disabled:cursor-not-allowed"
          >
            Revoke Verification
          </button>

          <button
            type="button"
            onClick={selection.clearSelection}
            disabled={isBulkRunning || selection.selectedCount === 0}
            className="h-7 px-2.5 rounded-lg text-xs font-semibold text-slate-600 hover:bg-white/80 hover:text-slate-900 transition-colors disabled:opacity-50 disabled:cursor-not-allowed"
          >
            Clear selection
          </button>

          <button
            type="button"
            onClick={selection.exitSelectionMode}
            disabled={isBulkRunning}
            className="h-7 px-2.5 rounded-lg border border-slate-200 bg-white hover:bg-slate-50 text-xs font-semibold text-slate-600 transition-colors disabled:opacity-50 disabled:cursor-not-allowed"
          >
            Cancel
          </button>
        </div>
      </div>

      <VerificationConfirmDialog
        open={Boolean(pendingPlan)}
        title={
          pendingPlan?.targetStatus === VERIFICATION_STATUSES.VERIFIED
            ? 'Verify Selected Talents'
            : 'Revoke Talent Verification'
        }
        message={
          pendingPlan?.targets.length > 0
            ? pendingPlan.targetStatus === VERIFICATION_STATUSES.VERIFIED
              ? `Confirm manual verification for ${pendingPlan.targets.length} selected talent${pendingPlan.targets.length === 1 ? '' : 's'}?`
              : `Confirm revoking verification for ${pendingPlan.targets.length} selected talent${pendingPlan.targets.length === 1 ? '' : 's'}?`
            : 'No eligible candidates in the current selection require changes.'
        }
        details={confirmDetails}
        confirmLabel={
          pendingPlan?.targetStatus === VERIFICATION_STATUSES.VERIFIED
            ? `Verify (${pendingPlan?.targets.length || 0})`
            : `Revoke (${pendingPlan?.targets.length || 0})`
        }
        confirmTone={pendingPlan?.targetStatus === VERIFICATION_STATUSES.UNVERIFIED ? 'danger' : 'primary'}
        confirmDisabled={!pendingPlan || pendingPlan.targets.length === 0}
        busy={isBulkRunning}
        onConfirm={handleConfirmBulk}
        onCancel={() => setPendingPlan(null)}
      />
    </>
  );
}
