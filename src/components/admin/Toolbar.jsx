import React, { useContext } from 'react';
import { AppContext } from '../../context/AppContext';
import { useSearch } from '../../context/SearchContext';
import Icon from '../shared/Icon';

function formatResultCounter(loadedCount, totalCount) {
  const hasConsistentTotal =
    typeof totalCount === 'number' &&
    Number.isSafeInteger(totalCount) &&
    totalCount >= 0 &&
    totalCount >= loadedCount &&
    !(loadedCount === 0 && totalCount > 0);

  if (!hasConsistentTotal) {
    return `Showing ${loadedCount} talent${loadedCount !== 1 ? 's' : ''}`;
  }
  if (totalCount === 0) return '0 talents';
  if (totalCount === 1 && loadedCount === 1) return '1 talent';
  return `Showing ${loadedCount} of ${totalCount} talents`;
}

export default function Toolbar({
  canSelect = false,
  selectionMode = false,
  onEnterSelectionMode = null,
  isBulkRunning = false,
} = {}) {
  const { results, totalCount, refreshResults, isRefreshing, loading, isAppending, isSearchEngineReady } = useSearch();
  const refreshDisabled = !isSearchEngineReady || loading || isAppending || isRefreshing || isBulkRunning;
  const selectDisabled = !isSearchEngineReady || results.length === 0 || isBulkRunning;
  const { viewMode, setViewMode } = useContext(AppContext);
  const counterLabel = formatResultCounter(results.length, totalCount);

  return (
    <div className="flex items-center justify-between px-5 h-11 border-b border-slate-200 bg-white flex-shrink-0 gap-2">
      <div className="flex items-center gap-2 min-w-0">
        <span className="text-xs text-slate-400">Talent Database</span>
        <Icon name="chevRight" size={12} color="#cbd5e1" />
        <span className="text-xs font-bold text-slate-700">All Talent</span>
        <span className="ml-1 text-xs text-slate-400 bg-slate-100 rounded-full px-2 py-0.5 flex-shrink-0">
          {counterLabel}
        </span>
        <button
          type="button"
          onClick={() => refreshResults()}
          disabled={refreshDisabled}
          title="Refresh results"
          aria-label="Refresh results"
          aria-busy={isRefreshing}
          className="h-6 w-6 flex-shrink-0 flex items-center justify-center rounded-md text-slate-400 hover:bg-slate-100 hover:text-navy-700 transition-colors disabled:opacity-50 disabled:cursor-not-allowed"
        >
          <svg
            className={isRefreshing ? 'animate-spin' : ''}
            width="13" height="13" viewBox="0 0 24 24" fill="none"
            stroke="currentColor" strokeWidth="2" aria-hidden="true"
          >
            <path strokeLinecap="round" strokeLinejoin="round" d="M4 4v5h.582m15.356 2A8.001 8.001 0 004.582 9m0 0H9m11 11v-5h-.581m0 0a8.003 8.003 0 01-15.357-2m15.357 2H15" />
          </svg>
        </button>
      </div>
      <div className="flex items-center gap-2">
        {canSelect && !selectionMode && (
          <button
            type="button"
            onClick={onEnterSelectionMode}
            disabled={selectDisabled}
            className="flex items-center gap-1.5 h-7 px-3 border border-slate-200 rounded-lg text-xs font-semibold text-slate-700 hover:bg-slate-50 hover:border-slate-300 transition-colors disabled:opacity-50 disabled:cursor-not-allowed"
          >
            <Icon name="checkCircle" size={12} color="currentColor" />
            Select
          </button>
        )}

        {/* View toggle */}
        <div className="flex items-center border border-slate-200 rounded-lg overflow-hidden">
          <button onClick={() => setViewMode('grid')}
            className={`h-7 w-8 flex items-center justify-center transition-colors ${viewMode === 'grid' ? 'bg-navy-50 text-navy-700' : 'text-slate-400 hover:bg-slate-50'}`}>
            <Icon name="grid" size={13} color="currentColor" />
          </button>
          <button onClick={() => setViewMode('list')}
            className={`h-7 w-8 flex items-center justify-center border-l border-slate-200 transition-colors ${viewMode === 'list' ? 'bg-navy-50 text-navy-700' : 'text-slate-400 hover:bg-slate-50'}`}>
            <Icon name="listView" size={13} color="currentColor" />
          </button>
        </div>

        {/* Import/Export Placeholders */}
        <button className="flex items-center gap-1.5 h-7 px-3 border border-slate-200 rounded-lg text-xs text-slate-600 hover:bg-slate-50 transition-colors">
          <Icon name="upload" size={12} color="currentColor" />
          Import
        </button>
        <button className="flex items-center gap-1.5 h-7 px-3 border border-slate-200 rounded-lg text-xs text-slate-600 hover:bg-slate-50 transition-colors">
          <Icon name="download" size={12} color="currentColor" />
          Export
        </button>
      </div>
    </div>
  );
}
