import React, { useEffect, useRef } from 'react';
import Icon from '../shared/Icon';

/**
 * Compact, accessible confirmation dialog reused for individual and bulk
 * verification / revocation actions.
 */
export default function VerificationConfirmDialog({
  open,
  title,
  message,
  details = [],
  confirmLabel = 'Confirm',
  confirmTone = 'primary', // 'primary' | 'danger'
  confirmDisabled = false,
  busy = false,
  onConfirm,
  onCancel,
}) {
  const cancelBtnRef = useRef(null);

  useEffect(() => {
    if (!open) return;
    cancelBtnRef.current?.focus();

    const handleKeyDown = (e) => {
      if (e.key === 'Escape' && !busy) {
        e.stopPropagation();
        onCancel?.();
      }
    };
    document.addEventListener('keydown', handleKeyDown);
    return () => document.removeEventListener('keydown', handleKeyDown);
  }, [open, busy, onCancel]);

  if (!open) return null;

  const confirmCls = confirmTone === 'danger'
    ? 'bg-amber-600 hover:bg-amber-700 text-white'
    : 'bg-indigo-600 hover:bg-indigo-700 text-white';

  return (
    <div
      className="fixed inset-0 z-[120] flex items-center justify-center bg-navy-900/60 backdrop-blur-sm p-4"
      onClick={(e) => {
        if (e.target === e.currentTarget && !busy) onCancel?.();
      }}
    >
      <div
        role="dialog"
        aria-modal="true"
        aria-labelledby="verification-confirm-title"
        className="bg-white rounded-2xl shadow-2xl border border-slate-100 w-full max-w-md p-5"
      >
        <div className="flex items-start gap-3">
          <div
            className={`w-9 h-9 rounded-xl flex items-center justify-center flex-shrink-0 ${
              confirmTone === 'danger' ? 'bg-amber-50 text-amber-600' : 'bg-indigo-50 text-indigo-600'
            }`}
          >
            <Icon name="shield" size={18} color="currentColor" />
          </div>
          <div className="min-w-0 flex-1">
            <h3
              id="verification-confirm-title"
              className="text-sm font-extrabold text-slate-900"
            >
              {title}
            </h3>
            <p className="mt-1 text-xs text-slate-600 leading-relaxed">{message}</p>
          </div>
        </div>

        {details.length > 0 && (
          <ul className="mt-3 rounded-xl bg-slate-50 border border-slate-200/80 px-3.5 py-2.5 space-y-1 text-xs text-slate-600">
            {details.map((line, idx) => (
              <li key={idx} className="flex items-start gap-1.5">
                <span className="text-slate-400 select-none">&bull;</span>
                <span>{line}</span>
              </li>
            ))}
          </ul>
        )}

        <div className="mt-5 flex items-center justify-end gap-2">
          <button
            ref={cancelBtnRef}
            type="button"
            onClick={onCancel}
            disabled={busy}
            className="h-8 px-3.5 rounded-lg border border-slate-200 text-xs font-semibold text-slate-600 hover:bg-slate-50 transition-colors disabled:opacity-50"
          >
            Cancel
          </button>
          <button
            type="button"
            onClick={onConfirm}
            disabled={busy || confirmDisabled}
            className={`h-8 px-4 rounded-lg text-xs font-bold inline-flex items-center gap-1.5 transition-colors disabled:opacity-50 disabled:cursor-not-allowed ${confirmCls}`}
          >
            {busy && (
              <svg className="animate-spin h-3.5 w-3.5" fill="none" viewBox="0 0 24 24" aria-hidden="true">
                <circle className="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" strokeWidth="4" />
                <path className="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8V0C5.373 0 0 5.373 0 12h4z" />
              </svg>
            )}
            {confirmLabel}
          </button>
        </div>
      </div>
    </div>
  );
}
