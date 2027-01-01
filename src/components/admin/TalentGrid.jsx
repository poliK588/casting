import React, { useContext, useState } from 'react';
import { AppContext } from '../../context/AppContext';
import { useSearch } from '../../context/SearchContext';
import { SkillTag } from '../shared/UIHelpers';
import VerificationBadge from '../shared/StatusBadge';
import TalentCard from './TalentCard';
import Icon from '../shared/Icon';

// Neutral, locally rendered person outline (no external requests).
function PersonOutline({ size, strokeWidth }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="#CBD5E1"
      strokeWidth={strokeWidth} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
      <circle cx="12" cy="8" r="3.75" />
      <path d="M4.5 20.25a7.5 7.5 0 0115 0" />
    </svg>
  );
}

function TalentListRow({
  talent: t,
  selectionMode = false,
  selected = false,
  onToggleSelect = null,
  selectionDisabled = false,
}) {
  const { shortlist, toggleShortlist, setTalentModal } = useContext(AppContext);
  const inShortlist = shortlist.has(t.id);
  const [failedSrc, setFailedSrc] = useState(null);

  // Missing / blank image -> fallback avatar immediately (no onError needed).
  // Failure is tracked per URL so a new valid URL (e.g. after a refresh) is tried again.
  const imgSrc = typeof t.img === 'string' && t.img.trim() ? t.img.trim() : null;
  const showFallback = !imgSrc || failedSrc === imgSrc;

  return (
    <div
      className={`talent-card bg-white rounded-xl border shadow-sm flex items-center gap-4 px-4 py-3 transition-colors ${
        selectionMode && selected
          ? 'border-indigo-500 ring-1 ring-indigo-500/20 bg-indigo-50/20'
          : 'border-slate-100 hover:border-slate-200'
      }`}
    >
      {selectionMode && (
        <label
          onClick={(e) => e.stopPropagation()}
          className="inline-flex items-center justify-center flex-shrink-0 cursor-pointer"
          title={selected ? `Deselect ${t.name}` : `Select ${t.name}`}
        >
          <input
            type="checkbox"
            className="custom-cb"
            checked={selected}
            disabled={selectionDisabled}
            onChange={(e) => {
              e.stopPropagation();
              onToggleSelect?.(t.id);
            }}
            aria-label={`Select ${t.name}`}
          />
        </label>
      )}
      {showFallback ? (
        <div
          role="img"
          aria-label={`No photo uploaded for ${t.name}`}
          className="w-12 h-12 rounded-xl flex items-center justify-center flex-shrink-0"
          style={{ backgroundColor: '#F1F5F9' }}
        >
          <PersonOutline size={22} strokeWidth={1.1} />
        </div>
      ) : (
        <img
          src={imgSrc}
          alt={t.name}
          loading="lazy"
          onError={() => setFailedSrc(imgSrc)}
          className="w-12 h-12 rounded-xl object-cover object-top flex-shrink-0"
        />
      )}
      <div className="flex-1 min-w-0 grid items-center gap-4" style={{ gridTemplateColumns: '1.5fr 1.5fr 1fr 1fr' }}>
        <div className="min-w-0">
          <div className="flex items-center gap-1.5 min-w-0">
            <p className="text-sm font-bold text-slate-800 truncate">{t.name}</p>
            {t.verification_status === 'verified' && (
              <span className="flex-shrink-0">
                <VerificationBadge status="verified" type="verification" />
              </span>
            )}
          </div>
          <p className="text-[11px] text-slate-400">{t.age} yrs &bull; {t.city || '—'}</p>
        </div>
        <div className="flex flex-wrap gap-1">
          {(t.skillNames || []).slice(0, 3).map(s => <SkillTag key={s} skill={s} />)}
        </div>
        <div className="flex items-center gap-2">
          <span className="text-xs text-slate-600">{t.union_status || '—'}</span>
        </div>
        <div className="flex items-center gap-1">
          <span className="text-[11px] text-slate-400">{t.gender || '—'}</span>
        </div>
      </div>
      <div className="flex items-center gap-1.5 flex-shrink-0">
        <button onClick={() => setTalentModal?.(t)}
          className="h-7 px-2.5 flex items-center gap-1.5 border border-slate-200 rounded-lg text-xs text-slate-600 hover:bg-slate-50 hover:text-navy-900 transition-colors">
          <Icon name="eye" size={13} color="currentColor" /> View
        </button>
        <button onClick={() => toggleShortlist(t.id)}
          className={`h-7 px-2 border rounded-lg transition-colors ${inShortlist ? 'bg-accent text-white border-accent' : 'border-slate-200 text-slate-400 hover:bg-slate-50 hover:text-accent'}`}>
          <Icon name="starFill" size={13} color="currentColor" />
        </button>
      </div>
    </div>
  );
}

// Skeleton card for loading state
function SkeletonCard() {
  return (
    <div className="bg-white rounded-2xl border border-slate-100 overflow-hidden shadow-sm animate-pulse">
      <div className="bg-slate-100" style={{ aspectRatio: '3/4' }} />
      <div className="px-3 py-2.5 space-y-2">
        <div className="h-3.5 bg-slate-100 rounded w-3/4" />
        <div className="h-2.5 bg-slate-100 rounded w-1/2" />
        <div className="flex gap-1 pt-1">
          <div className="h-4 bg-slate-100 rounded-full w-12" />
          <div className="h-4 bg-slate-100 rounded-full w-10" />
        </div>
      </div>
    </div>
  );
}

// Loading overlay for flicker prevention (#12)
function LoadingOverlay() {
  return (
    <div className="absolute inset-0 bg-white/60 backdrop-blur-[1px] z-10 flex items-start justify-center pt-24 pointer-events-none">
      <div className="flex items-center gap-2.5 bg-white border border-slate-200 rounded-xl shadow-lg px-4 py-2.5">
        <svg className="animate-spin h-4 w-4 text-navy-700" fill="none" viewBox="0 0 24 24">
          <circle className="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" strokeWidth="4" />
          <path className="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8V0C5.373 0 0 5.373 0 12h4z" />
        </svg>
        <span className="text-xs font-semibold text-slate-600">Searching…</span>
      </div>
    </div>
  );
}

// Load More button
function LoadMoreBtn({ onClick, isAppending }) {
  return (
    <div className="flex justify-center py-4 pb-8">
      <button
        onClick={onClick}
        disabled={isAppending}
        className="flex items-center gap-2 h-9 px-6 bg-navy-900 hover:bg-navy-800 rounded-lg text-xs text-white font-bold transition-colors disabled:opacity-50"
      >
        {isAppending ? (
          <svg className="animate-spin h-4 w-4" fill="none" viewBox="0 0 24 24">
            <circle className="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" strokeWidth="4" />
            <path className="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8V0C5.373 0 0 5.373 0 12h4z" />
          </svg>
        ) : null}
        Load More
      </button>
    </div>
  );
}

// Stale-results warning banner when a new search fails while previous results remain visible
function StaleResultsWarning({ error, onRetry, loading }) {
  return (
    <div
      role="alert"
      className="mx-5 mt-5 px-4 py-3 bg-amber-50 border border-amber-200 rounded-xl flex items-center justify-between gap-3"
    >
      <div className="flex items-start gap-2.5 min-w-0">
        <div className="mt-0.5 flex-shrink-0">
          <Icon name="info" size={16} color="#d97706" />
        </div>
        <div className="min-w-0">
          <p className="text-xs font-bold text-amber-800">
            Unable to update search results. Previous results are still displayed.
          </p>
          {error && <p className="text-[11px] text-amber-700 mt-0.5 truncate">{error}</p>}
        </div>
      </div>
      <button
        type="button"
        onClick={onRetry}
        disabled={loading}
        className="flex-shrink-0 h-7 px-3 bg-amber-600 hover:bg-amber-700 text-white text-xs font-bold rounded-lg transition-colors disabled:opacity-50"
      >
        Retry
      </button>
    </div>
  );
}

// Inline pagination error near Load More
function LoadMoreErrorBanner({ error, onRetry, isAppending }) {
  return (
    <div className="flex justify-center py-4 pb-8 px-5">
      <div
        role="alert"
        className="w-full max-w-md px-4 py-2.5 bg-red-50 border border-red-200 rounded-xl flex items-center justify-between gap-3"
      >
        <div className="min-w-0">
          <p className="text-xs font-bold text-red-700">Unable to load more results.</p>
          {error && <p className="text-[11px] text-red-500 truncate">{error}</p>}
        </div>
        <button
          type="button"
          onClick={onRetry}
          disabled={isAppending}
          className="flex-shrink-0 h-7 px-3 bg-red-600 hover:bg-red-700 text-white text-xs font-bold rounded-lg transition-colors disabled:opacity-50"
        >
          Retry
        </button>
      </div>
    </div>
  );
}

const REF_RESOURCES = [
  { key: 'skills', label: 'Skills' },
  { key: 'languages', label: 'Languages' },
  { key: 'ethnicities', label: 'Ethnicities' },
  { key: 'userSkills', label: 'Skill data' },
];

export default function TalentGrid({
  selectionMode = false,
  isSelected = null,
  onToggleSelect = null,
  selectionDisabled = false,
} = {}) {
  const {
    results,
    loading,
    isAppending,
    isSearchEngineReady,
    refDataState,
    refDataErrors,
    retryResource,
    error,
    loadMoreError,
    retrySearch,
    retryLoadMore,
    hasMore,
    loadMore,
    clearFilters,
  } = useSearch();
  const { viewMode } = useContext(AppContext);

  // ── HARD RELIABILITY GATE ──
  // Show error recovery if any reference resource failed; otherwise show skeletons while loading.
  if (!isSearchEngineReady) {
    const failedResources = REF_RESOURCES.filter(r => refDataState?.[r.key] === 'error');
    const loadingResources = REF_RESOURCES.filter(r => refDataState?.[r.key] === 'loading');

    if (failedResources.length > 0) {
      const handleRetryAllFailed = () => {
        failedResources.forEach(r => retryResource(r.key));
      };

      return (
        <div
          role="alert"
          className="flex flex-col items-center justify-center py-24 px-5 text-center"
        >
          <div className="w-16 h-16 rounded-2xl bg-red-50 flex items-center justify-center mb-4">
            <Icon name="info" size={28} color="#ef4444" />
          </div>
          <p className="text-sm font-bold text-slate-700">Unable to load search data</p>
          <p className="text-xs text-slate-400 mt-1 max-w-md">
            Some required reference data failed to load. Retry the failed{' '}
            {failedResources.length === 1 ? 'resource' : 'resources'} to continue.
          </p>

          <div className="w-full max-w-md mt-5 space-y-2 text-left">
            {failedResources.map(({ key, label }) => (
              <div
                key={key}
                className="px-3 py-2 bg-red-50 border border-red-200 rounded-lg flex items-center justify-between gap-3"
              >
                <div className="min-w-0">
                  <p className="text-xs font-bold text-red-700 truncate">{label} failed to load</p>
                  {refDataErrors?.[key] && (
                    <p className="text-[11px] text-red-500 truncate">{refDataErrors[key]}</p>
                  )}
                </div>
                {failedResources.length > 1 && (
                  <button
                    type="button"
                    onClick={() => retryResource(key)}
                    className="flex-shrink-0 text-[11px] font-bold text-red-700 bg-red-100 hover:bg-red-200 rounded px-2.5 py-1 transition-colors"
                  >
                    Retry
                  </button>
                )}
              </div>
            ))}
          </div>

          {loadingResources.length > 0 && (
            <div className="flex items-center gap-2 mt-3 text-xs text-slate-400">
              <svg className="animate-spin h-3.5 w-3.5 text-slate-400" fill="none" viewBox="0 0 24 24">
                <circle className="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" strokeWidth="4" />
                <path className="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8V0C5.373 0 0 5.373 0 12h4z" />
              </svg>
              <span>Loading {loadingResources.map(r => r.label).join(', ')}…</span>
            </div>
          )}

          <button
            type="button"
            onClick={handleRetryAllFailed}
            className="mt-5 flex items-center gap-2 h-9 px-5 bg-navy-900 hover:bg-navy-800 text-white text-xs font-bold rounded-lg transition-colors"
          >
            {failedResources.length > 1 ? 'Retry all failed' : 'Retry'}
          </button>
        </div>
      );
    }

    return (
      <div className="p-5 grid gap-4" style={{ gridTemplateColumns: 'repeat(auto-fill, minmax(195px, 1fr))' }}>
        {Array.from({ length: 12 }).map((_, i) => <SkeletonCard key={i} />)}
      </div>
    );
  }

  // First load: no results yet, loading
  if (loading && results.length === 0) {
    return (
      <div className="p-5 grid gap-4" style={{ gridTemplateColumns: 'repeat(auto-fill, minmax(195px, 1fr))' }}>
        {Array.from({ length: 12 }).map((_, i) => <SkeletonCard key={i} />)}
      </div>
    );
  }

  // Error state with no results
  if (error && results.length === 0) {
    return (
      <div role="alert" className="flex flex-col items-center justify-center py-24 px-5 text-center">
        <div className="w-16 h-16 rounded-2xl bg-red-50 flex items-center justify-center mb-4">
          <Icon name="info" size={28} color="#ef4444" />
        </div>
        <p className="text-sm font-bold text-slate-700">Unable to load search results</p>
        <p className="text-xs text-slate-400 mt-1 max-w-xs">{error}</p>
        <div className="mt-4 flex flex-col items-center gap-2">
          <button
            type="button"
            onClick={retrySearch}
            disabled={loading}
            className="flex items-center gap-2 h-9 px-5 bg-navy-900 hover:bg-navy-800 text-white text-xs font-bold rounded-lg transition-colors disabled:opacity-50"
          >
            Retry
          </button>
          <button
            type="button"
            onClick={clearFilters}
            className="text-xs text-navy-700 font-semibold hover:underline transition-colors"
          >
            Reset filters
          </button>
        </div>
      </div>
    );
  }

  // Empty state (#10): clean zero-results with quick actions
  if (!loading && results.length === 0) {
    return (
      <div className="flex flex-col items-center justify-center py-24 text-center">
        <div className="w-16 h-16 rounded-2xl bg-slate-100 flex items-center justify-center mb-4">
          <Icon name="search" size={28} color="#cbd5e1" />
        </div>
        <p className="text-sm font-bold text-slate-500">No results found</p>
        <p className="text-xs text-slate-400 mt-1">Try adjusting your search criteria or clearing filters</p>
        <button
          onClick={clearFilters}
          className="mt-4 flex items-center gap-1.5 h-8 px-4 bg-navy-900 hover:bg-navy-800 text-white text-xs font-bold rounded-lg transition-colors"
        >
          <Icon name="close" size={12} color="white" />
          Clear all filters
        </button>
      </div>
    );
  }

  // ── RESULTS RENDERING ──
  // Flicker prevention (#11, #12): previous results remain visible.
  // Loading overlay appears on top without clearing them.

  const paginationFooter = !error && (
    loadMoreError ? (
      <LoadMoreErrorBanner error={loadMoreError} onRetry={retryLoadMore} isAppending={isAppending} />
    ) : hasMore ? (
      <LoadMoreBtn onClick={loadMore} isAppending={isAppending} />
    ) : null
  );

  // List view
  if (viewMode === 'list') {
    return (
      <div className="relative">
        {loading && results.length > 0 && <LoadingOverlay />}
        {error && results.length > 0 && (
          <StaleResultsWarning error={error} onRetry={retrySearch} loading={loading} />
        )}
        <div className="flex flex-col gap-2 p-5">
          {results.map(t => (
            <TalentListRow
              key={t.id}
              talent={t}
              selectionMode={selectionMode}
              selected={selectionMode && Boolean(isSelected?.(t.id))}
              onToggleSelect={onToggleSelect}
              selectionDisabled={selectionDisabled}
            />
          ))}
          {paginationFooter}
        </div>
      </div>
    );
  }

  // Grid view
  return (
    <div className="relative">
      {loading && results.length > 0 && <LoadingOverlay />}
      {error && results.length > 0 && (
        <StaleResultsWarning error={error} onRetry={retrySearch} loading={loading} />
      )}
      <div className="p-5 grid gap-4" style={{ gridTemplateColumns: 'repeat(auto-fill, minmax(195px, 1fr))' }}>
        {results.map(t => (
          <TalentCard
            key={t.id}
            talent={t}
            selectionMode={selectionMode}
            selected={selectionMode && Boolean(isSelected?.(t.id))}
            onToggleSelect={onToggleSelect}
            selectionDisabled={selectionDisabled}
          />
        ))}
      </div>
      {paginationFooter}
    </div>
  );
}
