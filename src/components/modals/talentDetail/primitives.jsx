import React, { useEffect, useRef } from 'react';
import Icon from '../../shared/Icon';

export const NotProvided = () => (
  <span className="text-slate-400 italic font-normal">Not provided</span>
);

export function Badge({ cls, icon, dot, title, children }) {
  return (
    <span
      title={title}
      className={`inline-flex items-center gap-1.5 text-[11px] font-semibold px-2.5 py-0.5 rounded-full border ${cls}`}
    >
      {dot && <span className={`w-1.5 h-1.5 rounded-full ${dot}`} aria-hidden="true" />}
      {icon && <Icon name={icon} size={12} color="currentColor" />}
      {children}
    </span>
  );
}

export function InfoCard({ id, icon, title, rightSlot, children }) {
  return (
    <section aria-labelledby={id} className="rounded-xl border border-slate-200/90 bg-white p-4">
      <div className="flex items-center justify-between gap-2 mb-3">
        <h3 id={id} className="flex items-center gap-2 text-[13px] font-bold text-slate-900">
          {icon && <Icon name={icon} size={14} color="#4f46e5" />}
          {title}
        </h3>
        {rightSlot}
      </div>
      {children}
    </section>
  );
}

export function InfoRow({ label, value }) {
  return (
    <div className="flex items-baseline justify-between gap-4 py-1 text-[13px]">
      <dt className="text-slate-400 font-medium flex-shrink-0">{label}</dt>
      <dd className="text-slate-800 font-semibold text-right break-words min-w-0">
        {value ?? <NotProvided />}
      </dd>
    </div>
  );
}

export function TabLoading({ label = 'Loading…' }) {
  return (
    <div className="flex items-center gap-2 py-3 text-xs text-slate-400">
      <svg className="animate-spin h-4 w-4 text-indigo-500 flex-shrink-0" fill="none" viewBox="0 0 24 24" aria-hidden="true">
        <circle className="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" strokeWidth="4" />
        <path className="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8V0C5.373 0 0 5.373 0 12h4z" />
      </svg>
      <span>{label}</span>
    </div>
  );
}

export function TabError({ message, onRetry }) {
  return (
    <div className="flex items-center justify-between gap-3 rounded-lg bg-red-50 border border-red-200 px-3 py-2.5">
      <p className="text-xs text-red-700 font-medium">
        {message || 'Failed to load data.'}
      </p>
      {onRetry && (
        <button
          type="button"
          onClick={onRetry}
          className="flex-shrink-0 text-xs font-bold text-red-700 bg-red-100 hover:bg-red-200 rounded-md px-2.5 py-1 transition-colors focus:outline-none focus-visible:ring-2 focus-visible:ring-red-400"
        >
          Retry
        </button>
      )}
    </div>
  );
}

export function PhotoPreviewLightbox({ photo, onClose }) {
  const closeRef = useRef(null);

  useEffect(() => {
    if (!photo) return;
    const prev = document.activeElement;
    closeRef.current?.focus();
    return () => {
      if (prev && typeof prev.focus === 'function' && document.contains(prev)) {
        prev.focus();
      }
    };
  }, [photo]);

  if (!photo) return null;

  return (
    <div
      role="dialog"
      aria-modal="true"
      aria-label={photo.title || 'Photo preview'}
      className="fixed inset-0 z-[70] flex items-center justify-center bg-slate-950/85 backdrop-blur-sm p-4 sm:p-8"
      onClick={onClose}
    >
      <div
        className="relative max-w-4xl max-h-[90vh] flex flex-col items-center gap-3"
        onClick={(e) => e.stopPropagation()}
      >
        <button
          ref={closeRef}
          type="button"
          onClick={onClose}
          aria-label="Close photo preview"
          className="self-end w-9 h-9 rounded-full bg-white/15 hover:bg-white/25 text-white flex items-center justify-center transition-colors focus:outline-none focus-visible:ring-2 focus-visible:ring-white"
        >
          <Icon name="close" size={18} color="currentColor" />
        </button>
        <img
          src={photo.url}
          alt={photo.title || 'Full-size preview'}
          className="max-w-full max-h-[78vh] w-auto h-auto rounded-2xl object-contain shadow-2xl bg-slate-900"
        />
        {(photo.title || photo.subtitle) && (
          <div className="text-center">
            {photo.title && <p className="text-sm font-bold text-white">{photo.title}</p>}
            {photo.subtitle && <p className="text-xs text-slate-300 mt-0.5">{photo.subtitle}</p>}
          </div>
        )}
      </div>
    </div>
  );
}
