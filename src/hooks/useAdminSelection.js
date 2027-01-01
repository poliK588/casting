import { useState, useMemo, useCallback } from 'react';
import { generateRequestKey } from '../utils/queryCompiler.js';

/**
 * Computes a stable key representing active search/filter criteria,
 * independent of pagination offset so Load More preserves selection.
 */
export function getSelectionFilterKey(searchState) {
  if (!searchState) return '';
  return generateRequestKey({
    ...searchState,
    pagination: {
      limit: searchState.pagination?.limit ?? 50,
      offset: 0,
    },
  });
}

/**
 * Pure helper: reconciles selected IDs against the current filter key and
 * currently loaded candidate IDs.
 */
export function reconcileSelectedIds(selectionState, currentFilterKey, loadedIdSet) {
  if (!selectionState || selectionState.filterKey !== currentFilterKey) {
    return new Set();
  }
  const next = new Set();
  for (const id of selectionState.ids) {
    if (loadedIdSet.has(id)) {
      next.add(id);
    }
  }
  return next;
}

/**
 * Lightweight administrative multi-selection hook, strictly scoped to
 * AdminDashboard and completely independent from AppContext.shortlist.
 */
export default function useAdminSelection({ results = [], searchState, isBusy = false } = {}) {
  const filterKey = useMemo(() => getSelectionFilterKey(searchState), [searchState]);
  const loadedIds = useMemo(
    () => (results || []).map((t) => t?.id).filter(Boolean),
    [results]
  );
  const loadedIdSet = useMemo(() => new Set(loadedIds), [loadedIds]);

  const [selectionMode, setSelectionMode] = useState(false);
  const [selectionState, setSelectionState] = useState(() => ({
    filterKey,
    ids: new Set(),
  }));

  // Automatically resets on filter change and prunes IDs removed on refresh.
  const selectedIds = useMemo(
    () => reconcileSelectedIds(selectionState, filterKey, loadedIdSet),
    [selectionState, filterKey, loadedIdSet]
  );

  const selectedCount = selectedIds.size;
  const loadedCount = loadedIds.length;
  const allLoadedSelected = loadedCount > 0 && selectedCount === loadedCount;
  const someLoadedSelected = selectedCount > 0 && selectedCount < loadedCount;

  const enterSelectionMode = useCallback(() => {
    if (isBusy) return;
    setSelectionMode(true);
  }, [isBusy]);

  const exitSelectionMode = useCallback(() => {
    if (isBusy) return;
    setSelectionMode(false);
    setSelectionState({ filterKey, ids: new Set() });
  }, [isBusy, filterKey]);

  // Used by BulkActionBar immediately upon complete batch success before React
  // re-renders isBusy back to false.
  const forceExitSelectionMode = useCallback(() => {
    setSelectionMode(false);
    setSelectionState({ filterKey, ids: new Set() });
  }, [filterKey]);

  const clearSelection = useCallback(() => {
    if (isBusy) return;
    setSelectionState({ filterKey, ids: new Set() });
  }, [isBusy, filterKey]);

  const toggleSelect = useCallback((id) => {
    if (isBusy || !id || !loadedIdSet.has(id)) return;
    setSelectionState((prev) => {
      const base = prev.filterKey === filterKey ? prev.ids : new Set();
      const next = new Set();
      for (const existing of base) {
        if (loadedIdSet.has(existing)) next.add(existing);
      }
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return { filterKey, ids: next };
    });
  }, [isBusy, filterKey, loadedIdSet]);

  const toggleSelectAllLoaded = useCallback(() => {
    if (isBusy) return;
    setSelectionState((prev) => {
      const current = reconcileSelectedIds(prev, filterKey, loadedIdSet);
      if (loadedIds.length > 0 && current.size === loadedIds.length) {
        return { filterKey, ids: new Set() };
      }
      return { filterKey, ids: new Set(loadedIds) };
    });
  }, [isBusy, filterKey, loadedIdSet, loadedIds]);

  const replaceSelection = useCallback((nextIds) => {
    setSelectionState({
      filterKey,
      ids: new Set((nextIds || []).filter(Boolean)),
    });
  }, [filterKey]);

  const isSelected = useCallback((id) => selectedIds.has(id), [selectedIds]);

  return {
    selectionMode,
    selectedIds,
    selectedCount,
    loadedCount,
    allLoadedSelected,
    someLoadedSelected,
    isSelected,
    enterSelectionMode,
    exitSelectionMode,
    forceExitSelectionMode,
    toggleSelect,
    toggleSelectAllLoaded,
    clearSelection,
    replaceSelection,
  };
}
