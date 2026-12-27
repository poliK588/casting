import { useState, useEffect, useCallback, useRef, useMemo } from 'react';
import { supabase } from '../services/supabaseClient';
import { executeTalentSearch } from '../services/talentService';
import { stateToUrl, urlToState, generateRequestKey, DEFAULT_STATE, HEIGHT_DEFAULT_RANGE, normalizeVehicle, DEFAULT_ELIGIBILITY, normalizeEligibility } from '../utils/queryCompiler';

const __DEV__ = import.meta.env.DEV;
const log = {
  info: (...args) => __DEV__ && console.log('[Search]', ...args),
  warn: (...args) => __DEV__ && console.warn('[Search]', ...args),
  error: (...args) => console.error('[Search]', ...args),
};

const CACHE_MAX = 80;
const CACHE_TTL = 45_000;
const STALE_AFTER_MS = 45_000;

// Key identifying the filter/search set, independent of pagination offset.
const getFiltersKey = (s) =>
  generateRequestKey({
    ...s,
    pagination: { limit: s.pagination.limit, offset: 0 },
  });

// Parses total_count from search_talents rows (non-negative safe integer or
// numeric string). Missing or malformed values return null (unknown, never 0).
export function parseTotalCount(value) {
  if (typeof value === 'number') {
    return Number.isSafeInteger(value) && value >= 0 ? value : null;
  }
  if (typeof value === 'string') {
    const trimmed = value.trim();
    if (!/^\d+$/.test(trimmed)) return null;
    const parsed = Number(trimmed);
    return Number.isSafeInteger(parsed) && parsed >= 0 ? parsed : null;
  }
  return null;
}

function extractTotalCount(rawRows, offset) {
  if (!Array.isArray(rawRows) || rawRows.length === 0) {
    return offset === 0 ? 0 : null;
  }
  return parseTotalCount(rawRows[0]?.total_count);
}

function stripTotalCount(rows) {
  return rows.map((row) => {
    if (!row || !Object.prototype.hasOwnProperty.call(row, 'total_count')) return row;
    const copy = { ...row };
    delete copy.total_count;
    return copy;
  });
}

class LRUCache {
  constructor(max = CACHE_MAX) {
    this._max = max;
    this._map = new Map();
  }
  get(key) {
    const entry = this._map.get(key);
    if (!entry) return null;
    if (Date.now() - entry.ts > CACHE_TTL) {
      this._map.delete(key);
      log.info('CACHE EXPIRED', key.slice(0, 40));
      return null;
    }
    this._map.delete(key);
    this._map.set(key, entry);
    log.info('CACHE HIT', key.slice(0, 40));
    return entry.data;
  }
  set(key, data) {
    if (this._map.has(key)) this._map.delete(key);
    this._map.set(key, { data, ts: Date.now() });
    if (this._map.size > this._max) {
      const oldest = this._map.keys().next().value;
      this._map.delete(oldest);
      log.info('CACHE EVICT (LRU)', this._map.size);
    }
  }
  clear() { this._map.clear(); }
}

export default function useSearchState() {
  const [refDataState, setRefDataState] = useState({
    skills: 'loading', languages: 'loading', ethnicities: 'loading', userSkills: 'loading'
  });
  const [refDataErrors, setRefDataErrors] = useState({
    skills: null, languages: null, ethnicities: null, userSkills: null
  });
  
  const [dictionaries, setDictionaries] = useState({
    skills: [], languages: [], ethnicities: []
  });
  const [userSkillMap, setUserSkillMap] = useState({});
  const refLoaded = useRef(false);

  const loadDictionary = useCallback(async (table) => {
    try {
      log.info(`INIT ${table}...`);
      const { data, error } = await supabase.from(table).select('id, name').order('name');
      if (error) throw error;
      setDictionaries(prev => ({ ...prev, [table]: data || [] }));
      setRefDataState(p => ({ ...p, [table]: 'ready' }));
      log.info(`INIT ${table} DONE`);
    } catch (err) {
      log.error(`INIT ${table} FAILED`, err.message);
      setRefDataState(p => ({ ...p, [table]: 'error' }));
      setRefDataErrors(p => ({ ...p, [table]: err.message }));
    }
  }, []);

  const loadUserSkills = useCallback(async () => {
    try {
      log.info('INIT user_skills...');
      const { data, error } = await supabase.from('user_skills').select('user_id, skill_id');
      if (error) throw error;
      const map = {};
      (data || []).forEach(row => {
        if (!map[row.user_id]) map[row.user_id] = [];
        map[row.user_id].push(row.skill_id);
      });
      setUserSkillMap(map);
      setRefDataState(p => ({ ...p, userSkills: 'ready' }));
      log.info('INIT user_skills DONE');
    } catch (err) {
      log.error('INIT user_skills FAILED', err.message);
      setRefDataState(p => ({ ...p, userSkills: 'error' }));
      setRefDataErrors(p => ({ ...p, userSkills: err.message }));
    }
  }, []);

  // Refresh-time variant: never touches refDataState, so a failure keeps the
  // previously loaded mapping and does not knock the engine back to "not ready".
  const refreshUserSkills = useCallback(async () => {
    try {
      const { data, error } = await supabase.from('user_skills').select('user_id, skill_id');
      if (error) throw error;
      const map = {};
      (data || []).forEach(row => {
        if (!map[row.user_id]) map[row.user_id] = [];
        map[row.user_id].push(row.skill_id);
      });
      return map;
    } catch (err) {
      log.warn('REFRESH user_skills FAILED — keeping previous mapping', err?.message);
      return null;
    }
  }, []);

  const retryResource = useCallback((resource) => {
    log.info('RETRY', resource);
    setRefDataState(p => ({ ...p, [resource]: 'loading' }));
    setRefDataErrors(p => ({ ...p, [resource]: null }));
    if (resource === 'userSkills') loadUserSkills();
    else loadDictionary(resource);
  }, [loadDictionary, loadUserSkills]);

  useEffect(() => {
    if (refLoaded.current) return;
    refLoaded.current = true;
    Promise.allSettled([
      loadDictionary('skills'),
      loadDictionary('languages'),
      loadDictionary('ethnicities'),
      loadUserSkills()
    ]);
  }, [loadDictionary, loadUserSkills]);

  const isSearchEngineReady = useMemo(() => {
    return Object.values(refDataState).every(s => s === 'ready');
  }, [refDataState]);

  const skillNameMap = useMemo(() => {
    const map = {};
    dictionaries.skills.forEach(s => { map[s.id] = s.name; });
    return map;
  }, [dictionaries.skills]);

  const [state, setState] = useState(() => urlToState(window.location.search));
  const [results, setResults] = useState([]);
  const [totalCount, setTotalCount] = useState(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState(null);
  const [loadMoreError, setLoadMoreError] = useState(null);
  const [hasMore, setHasMore] = useState(false);
  const [isAppending, setIsAppending] = useState(false);

  const requestIdRef = useRef(0);
  const abortRef = useRef(null);
  const debounceRef = useRef(null);
  const urlDebounceRef = useRef(null);
  const cacheRef = useRef(new LRUCache(CACHE_MAX));
  const inFlightKeyRef = useRef(null);
  const latestStateRef = useRef(state);
  latestStateRef.current = state;
  const loadedFiltersKeyRef = useRef(null);
  const isLoadingRef = useRef(false);
  const isAppendingRef = useRef(false);

  const [isRefreshing, setIsRefreshing] = useState(false);
  const isRefreshingRef = useRef(false);
  // Timestamp of the last successful network fetch backing the displayed results.
  const lastFetchedAtRef = useRef(null);

  const isReadyRef = useRef(false);
  isReadyRef.current = isSearchEngineReady;

  const endRefreshState = useCallback(() => {
    if (isRefreshingRef.current) {
      isRefreshingRef.current = false;
      setIsRefreshing(false);
    }
  }, []);

  const syncUrl = useCallback((newState) => {
    if (urlDebounceRef.current) clearTimeout(urlDebounceRef.current);
    urlDebounceRef.current = setTimeout(() => {
      const url = stateToUrl(newState);
      const currentUrl = window.location.search || '';
      if (url !== currentUrl) {
        window.history.replaceState(null, '', window.location.pathname + url);
      }
    }, 300);
  }, []);

  const executeSearch = useCallback(async (searchState, append = false) => {
    if (!isReadyRef.current) {
      log.warn('BLOCKED: Engine not ready');
      return;
    }

    const key = generateRequestKey(searchState);
    const requestFiltersKey = getFiltersKey(searchState);

    if (inFlightKeyRef.current === key) {
      log.info('DEDUP: identical request already in-flight');
      return;
    }

    if (append) {
      if (isAppendingRef.current || isLoadingRef.current) {
        log.info('DEDUP: append blocked while request in-flight');
        return;
      }
      if (loadedFiltersKeyRef.current !== null && loadedFiltersKeyRef.current !== requestFiltersKey) {
        log.warn('PAGINATION INTEGRITY VIOLATION: filters changed');
        return;
      }
    }

    if (!append) {
      const cached = cacheRef.current.get(key);
      if (cached) {
        // A cache hit supersedes any in-flight request: invalidate it so its
        // late response or error can never overwrite the cached results.
        requestIdRef.current++;
        if (abortRef.current) abortRef.current.abort();
        inFlightKeyRef.current = null;
        isAppendingRef.current = false;
        setIsAppending(false);
        endRefreshState();
        lastFetchedAtRef.current = cached.fetchedAt ?? lastFetchedAtRef.current;
        loadedFiltersKeyRef.current = requestFiltersKey;
        setResults(cached.rows);
        setTotalCount(cached.totalCount ?? null);
        setHasMore(cached.hasMore);
        isLoadingRef.current = false;
        setLoading(false);
        setError(null);
        setLoadMoreError(null);
        return;
      }
    }

    const thisRequestId = ++requestIdRef.current;
    inFlightKeyRef.current = key;

    if (abortRef.current) abortRef.current.abort();
    const controller = new AbortController();
    abortRef.current = controller;

    if (!append) {
      endRefreshState();
      isLoadingRef.current = true;
      setLoading(true);
      setError(null);
      setLoadMoreError(null);
    } else {
      isAppendingRef.current = true;
      setIsAppending(true);
      setLoadMoreError(null);
    }

    log.info('SEARCH START', { id: thisRequestId, append });

    try {
      const data = await executeTalentSearch(searchState, controller.signal);

      if (thisRequestId !== requestIdRef.current) {
        log.warn('STALE response discarded');
        return;
      }

      const liveFiltersKey = getFiltersKey(latestStateRef.current);
      if (liveFiltersKey !== requestFiltersKey) {
        log.warn('STALE filters mismatch discarded');
        return;
      }

      if (append && loadedFiltersKeyRef.current !== null && loadedFiltersKeyRef.current !== requestFiltersKey) {
        log.warn('PAGINATION INTEGRITY VIOLATION');
        return;
      }

      const rows = data || [];
      const limit = searchState.pagination.limit;
      const moreAvailable = rows.length > limit;
      const displayRows = stripTotalCount(moreAvailable ? rows.slice(0, limit) : rows);
      const nextTotalCount = append ? null : extractTotalCount(rows, searchState.pagination.offset);

      const fetchedAt = Date.now();
      cacheRef.current.set(key, {
        rows: displayRows,
        hasMore: moreAvailable,
        totalCount: nextTotalCount,
        fetchedAt,
      });

      setHasMore(moreAvailable);
      if (append) {
        setResults(prev => {
          const seen = new Set(prev.map(r => r.id));
          const uniqueNew = displayRows.filter(r => !seen.has(r.id));
          return [...prev, ...uniqueNew];
        });
        setState(prev => {
          if (getFiltersKey(prev) !== requestFiltersKey) return prev;
          const next = {
            ...prev,
            pagination: { ...prev.pagination, offset: searchState.pagination.offset },
          };
          latestStateRef.current = next;
          syncUrl(next);
          return next;
        });
        setLoadMoreError(null);
      } else {
        loadedFiltersKeyRef.current = requestFiltersKey;
        lastFetchedAtRef.current = fetchedAt;
        setResults(displayRows);
        setTotalCount(nextTotalCount);
        setError(null);
        setLoadMoreError(null);
      }

      log.info('SEARCH DONE', { id: thisRequestId, rows: displayRows.length });
    } catch (err) {
      if (err?.name === 'AbortError') return;
      if (thisRequestId !== requestIdRef.current) return;
      log.error('SEARCH ERROR', err?.message);
      if (append) {
        setLoadMoreError(err?.message || 'Failed to load more results');
      } else {
        setError(err?.message || 'Search failed');
      }
    } finally {
      if (thisRequestId === requestIdRef.current) {
        isLoadingRef.current = false;
        isAppendingRef.current = false;
        setLoading(false);
        setIsAppending(false);
        if (inFlightKeyRef.current === key) inFlightKeyRef.current = null;
      }
    }
  }, [syncUrl, endRefreshState]);

  const triggerSearch = useCallback((newState, immediate = false) => {
    latestStateRef.current = newState;
    setLoadMoreError(null);
    syncUrl(newState);
    if (debounceRef.current) clearTimeout(debounceRef.current);

    if (immediate) {
      executeSearch(newState);
    } else {
      debounceRef.current = setTimeout(() => {
        debounceRef.current = null;
        executeSearch(newState);
      }, 500);
    }
  }, [syncUrl, executeSearch]);

  const setSearch = useCallback((value) => {
    setState(prev => {
      const next = { ...prev, search: value, pagination: { ...prev.pagination, offset: 0 } };
      triggerSearch(next, false);
      return next;
    });
  }, [triggerSearch]);

  const setAgeRange = useCallback((range) => {
    setState(prev => {
      const next = { ...prev, range: { ...prev.range, age: range }, pagination: { ...prev.pagination, offset: 0 } };
      triggerSearch(next, false);
      return next;
    });
  }, [triggerSearch]);

  const setWeightRange = useCallback((range) => {
    setState(prev => {
      const next = { ...prev, range: { ...prev.range, weight: range }, pagination: { ...prev.pagination, offset: 0 } };
      triggerSearch(next, false);
      return next;
    });
  }, [triggerSearch]);

  const setHeightRange = useCallback((range) => {
    setState(prev => {
      const next = { ...prev, range: { ...prev.range, height: range }, pagination: { ...prev.pagination, offset: 0 } };
      triggerSearch(next, false);
      return next;
    });
  }, [triggerSearch]);

  const setDates = useCallback((dates) => {
    setState(prev => {
      const next = {
        ...prev,
        dates: { ...DEFAULT_STATE.dates, ...dates },
        pagination: { ...prev.pagination, offset: 0 },
      };
      triggerSearch(next, true);
      return next;
    });
  }, [triggerSearch]);

  const setEligibility = useCallback((value) => {
    const normalized = normalizeEligibility(value);
    setState(prev => {
      if (normalizeEligibility(prev.eligibility) === normalized) return prev;
      const next = {
        ...prev,
        eligibility: normalized,
        pagination: { ...prev.pagination, offset: 0 },
      };
      triggerSearch(next, true);
      return next;
    });
  }, [triggerSearch]);

  const toggleFacet = useCallback((facetKey, value) => {
    setState(prev => {
      const currentValues = prev.facets[facetKey] || [];
      const newValues = currentValues.includes(value)
        ? currentValues.filter(v => v !== value)
        : [...currentValues, value];
      const next = {
        ...prev,
        facets: { ...prev.facets, [facetKey]: newValues },
        pagination: { ...prev.pagination, offset: 0 },
      };
      triggerSearch(next, true);
      return next;
    });
  }, [triggerSearch]);

  const clearFilters = useCallback(() => {
    const next = structuredClone(DEFAULT_STATE);
    setState(next);
    triggerSearch(next, true);
  }, [triggerSearch]);

  // ── Vehicle filters ──
  // Tri-state toggles search immediately; typed fields (model, years) are debounced.
  // Selecting "Has Vehicle = No" clears all per-vehicle attributes, since they
  // cannot apply to talents without a vehicle.
  const setVehicleFilter = useCallback((patch) => {
    setState(prev => {
      const prevVehicle = prev.vehicle || DEFAULT_STATE.vehicle;
      let vehicle = { ...prevVehicle, ...patch };
      let facets = prev.facets;

      if (patch.has_vehicle === false) {
        vehicle = { ...DEFAULT_STATE.vehicle, has_vehicle: false };
        facets = { ...prev.facets, vehicle_make: [], vehicle_color: [] };
      }

      const next = {
        ...prev,
        vehicle,
        facets,
        pagination: { ...prev.pagination, offset: 0 },
      };

      const typedKeys = ['model', 'year_min', 'year_max'];
      const isTyped = Object.keys(patch).some(k => typedKeys.includes(k));
      triggerSearch(next, !isTyped);
      return next;
    });
  }, [triggerSearch]);

  const loadMore = useCallback(() => {
    if (!isReadyRef.current) return;
    if (isAppendingRef.current || isLoadingRef.current || isRefreshingRef.current) return;
    const current = latestStateRef.current;
    const currentFiltersKey = getFiltersKey(current);
    if (loadedFiltersKeyRef.current !== null && loadedFiltersKeyRef.current !== currentFiltersKey) {
      return;
    }
    const next = {
      ...current,
      pagination: { ...current.pagination, offset: current.pagination.offset + current.pagination.limit },
    };
    executeSearch(next, true);
  }, [executeSearch]);

  // Re-fetches every currently loaded page from Supabase (bypassing the cache)
  // and refreshes the user-skills map. Previous results stay on screen until the
  // complete new set is ready, so a failure never clears them.
  const refreshResults = useCallback(async () => {
    if (!isReadyRef.current) return false;
    if (isLoadingRef.current || isAppendingRef.current || isRefreshingRef.current) return false;

    if (debounceRef.current) clearTimeout(debounceRef.current);
    debounceRef.current = null;

    const base = latestStateRef.current;
    const limit = base.pagination.limit;
    const pages = Math.max(1, Math.floor(base.pagination.offset / limit) + 1);
    const filtersKey = getFiltersKey(base);

    const myId = ++requestIdRef.current;
    inFlightKeyRef.current = null;
    if (abortRef.current) abortRef.current.abort();
    const controller = new AbortController();
    abortRef.current = controller;

    isRefreshingRef.current = true;
    setIsRefreshing(true);
    setError(null);
    setLoadMoreError(null);
    cacheRef.current.clear();
    log.info('REFRESH START', { id: myId, pages });

    const skillsPromise = refreshUserSkills();

    try {
      let rows = [];
      let more = false;
      let lastOffset = 0;
      let refreshedTotalCount = null;
      const pageEntries = [];

      for (let i = 0; i < pages; i++) {
        const pageState = { ...base, pagination: { ...base.pagination, offset: i * limit } };
        const data = await executeTalentSearch(pageState, controller.signal);
        if (myId !== requestIdRef.current) return false;

        const fetched = data || [];
        if (i === 0) {
          refreshedTotalCount = extractTotalCount(fetched, 0);
        }
        more = fetched.length > limit;
        const display = stripTotalCount(more ? fetched.slice(0, limit) : fetched);
        pageEntries.push([
          generateRequestKey(pageState),
          { rows: display, hasMore: more, totalCount: i === 0 ? refreshedTotalCount : null },
        ]);

        const seen = new Set(rows.map(r => r.id));
        rows = rows.concat(display.filter(r => !seen.has(r.id)));
        lastOffset = i * limit;
        if (!more) break;
      }

      const skillMap = await skillsPromise;
      if (myId !== requestIdRef.current) return false;
      if (getFiltersKey(latestStateRef.current) !== filtersKey) return false;

      const fetchedAt = Date.now();
      pageEntries.forEach(([k, d]) => cacheRef.current.set(k, { ...d, fetchedAt }));
      lastFetchedAtRef.current = fetchedAt;
      loadedFiltersKeyRef.current = filtersKey;

      if (skillMap) setUserSkillMap(skillMap); // on failure keep the previous mapping
      setResults(rows);
      setTotalCount(refreshedTotalCount);
      setHasMore(more);
      setError(null);
      setLoadMoreError(null);
      if (lastOffset !== base.pagination.offset) {
        setState(prev => {
          if (getFiltersKey(prev) !== filtersKey) return prev;
          const next = { ...prev, pagination: { ...prev.pagination, offset: lastOffset } };
          latestStateRef.current = next;
          syncUrl(next);
          return next;
        });
      }
      log.info('REFRESH DONE', { id: myId, rows: rows.length });
      return true;
    } catch (err) {
      if (err?.name === 'AbortError') return false;
      if (myId !== requestIdRef.current) return false;
      log.error('REFRESH ERROR', err?.message);
      setError(err?.message || 'Refresh failed');
      return false;
    } finally {
      if (myId === requestIdRef.current) {
        isRefreshingRef.current = false;
        setIsRefreshing(false);
      }
    }
  }, [refreshUserSkills, syncUrl]);

  const retrySearch = useCallback(() => {
    if (!isReadyRef.current) return;
    if (isLoadingRef.current || isRefreshingRef.current) return;
    // Multiple pages are loaded: reload all of them rather than replacing the
    // list with a single later page.
    if (latestStateRef.current.pagination.offset > 0) {
      refreshResults();
      return;
    }
    if (debounceRef.current) clearTimeout(debounceRef.current);
    executeSearch(latestStateRef.current, false);
  }, [executeSearch, refreshResults]);

  // Automatic refresh when the tab becomes visible again and data is stale.
  useEffect(() => {
    const onVisibility = () => {
      if (document.visibilityState !== 'visible') return;
      if (!isReadyRef.current) return;
      const last = lastFetchedAtRef.current;
      if (last == null) return;
      if (Date.now() - last <= STALE_AFTER_MS) return;
      refreshResults();
    };
    document.addEventListener('visibilitychange', onVisibility);
    return () => document.removeEventListener('visibilitychange', onVisibility);
  }, [refreshResults]);

  const retryLoadMore = useCallback(() => {
    if (!isReadyRef.current) return;
    if (isAppendingRef.current || isLoadingRef.current) return;
    loadMore();
  }, [loadMore]);

  const activeFilters = useMemo(() => {
    const chips = [];
    const s = state;

    const elig = normalizeEligibility(s.eligibility);
    if (elig !== DEFAULT_ELIGIBILITY) {
      const eligLabel = elig === 'eligible' ? 'Ready for Casting' : 'Incomplete';
      chips.push({
        key: 'eligibility',
        label: `Profile Status: ${eligLabel}`,
        remove: () => setEligibility(DEFAULT_ELIGIBILITY),
      });
    }

    if (s.search && s.search.length >= 2) {
      chips.push({ key: 'search', label: `"${s.search}"`, remove: () => setSearch('') });
    }

    if (s.range.age[0] !== 18 || s.range.age[1] !== 65) {
      chips.push({ key: 'age', label: `Age ${s.range.age[0]}–${s.range.age[1]}`, remove: () => setAgeRange([18, 65]) });
    }

    if (s.range.height[0] !== HEIGHT_DEFAULT_RANGE[0] || s.range.height[1] !== HEIGHT_DEFAULT_RANGE[1]) {
      chips.push({ key: 'height', label: `Height ${s.range.height[0]}″–${s.range.height[1]}″`, remove: () => setHeightRange([...HEIGHT_DEFAULT_RANGE]) });
    }
    
    if (s.range.weight[0] !== 100 || s.range.weight[1] !== 300) {
      chips.push({ key: 'weight', label: `Weight ${s.range.weight[0]}–${s.range.weight[1]}`, remove: () => setWeightRange([100, 300]) });
    }

    if (s.dates?.exact) {
      chips.push({ key: 'date_exact', label: `Date: ${s.dates.exact}`, remove: () => setDates({ exact: null }) });
    } else if (s.dates?.from && s.dates?.to) {
      chips.push({ key: 'date_range', label: `${s.dates.from} → ${s.dates.to}`, remove: () => setDates({ from: null, to: null }) });
    }

    Object.keys(s.facets).forEach(facetKey => {
      if (facetKey === 'skills' || facetKey === 'languages' || facetKey === 'ethnicities') {
        s.facets[facetKey].forEach(id => {
          const dict = dictionaries[facetKey] || [];
          const item = dict.find(x => x.id === id);
          chips.push({ key: `${facetKey}:${id}`, label: item?.name || id.slice(0, 8), remove: () => toggleFacet(facetKey, id) });
        });
      } else if (facetKey === 'vehicle_make' || facetKey === 'vehicle_color') {
        // Prefixed so vehicle values never look like appearance values (e.g. "Black")
        const prefix = facetKey === 'vehicle_make' ? 'Make' : 'Vehicle Color';
        s.facets[facetKey].forEach(v => {
          chips.push({ key: `${facetKey}:${v}`, label: `${prefix}: ${v}`, remove: () => toggleFacet(facetKey, v) });
        });
      } else {
        s.facets[facetKey].forEach(v => {
          chips.push({ key: `${facetKey}:${v}`, label: v.charAt(0).toUpperCase() + v.slice(1), remove: () => toggleFacet(facetKey, v) });
        });
      }
    });

    // ── Vehicle chips (use normalized values so partially-typed years don't show) ──
    const veh = normalizeVehicle(s.vehicle);
    if (veh.has_vehicle !== null) {
      chips.push({ key: 'vehicle:has', label: `Has Vehicle: ${veh.has_vehicle ? 'Yes' : 'No'}`, remove: () => setVehicleFilter({ has_vehicle: null }) });
    }
    if (veh.model.trim()) {
      chips.push({ key: 'vehicle:model', label: `Model: ${veh.model.trim()}`, remove: () => setVehicleFilter({ model: '' }) });
    }
    if (veh.year_min !== null || veh.year_max !== null) {
      let yearLabel;
      if (veh.year_min !== null && veh.year_max !== null) {
        yearLabel = veh.year_min === veh.year_max ? `${veh.year_min}` : `${veh.year_min}–${veh.year_max}`;
      } else if (veh.year_min !== null) {
        yearLabel = `${veh.year_min}+`;
      } else {
        yearLabel = `≤ ${veh.year_max}`;
      }
      chips.push({ key: 'vehicle:year', label: `Vehicle Year: ${yearLabel}`, remove: () => setVehicleFilter({ year_min: null, year_max: null }) });
    }
    if (veh.has_photo !== null) {
      chips.push({ key: 'vehicle:photo', label: `Vehicle Photo: ${veh.has_photo ? 'Yes' : 'No'}`, remove: () => setVehicleFilter({ has_photo: null }) });
    }

    return chips;
  }, [state, dictionaries, setEligibility, setSearch, setAgeRange, setHeightRange, setWeightRange, setDates, toggleFacet, setVehicleFilter]);

  const enrichedResults = useMemo(() => {
    if (!isSearchEngineReady) return [];
    const usm = userSkillMap;
    const snm = skillNameMap;
    return results.map(profile => ({
      ...profile,
      name: [profile.first_name, profile.last_name].filter(Boolean).join(' ') || 'Unknown',
      img: profile.image_url,
      skillNames: (usm[profile.id] || []).map(sid => snm[sid]).filter(Boolean),
    }));
  }, [results, isSearchEngineReady, userSkillMap, skillNameMap]);

  const initialSearchFired = useRef(false);
  useEffect(() => {
    if (!isSearchEngineReady) return;
    if (initialSearchFired.current) return;
    initialSearchFired.current = true;
    log.info('ENGINE READY — initial search');
    executeSearch(state);
  }, [isSearchEngineReady, executeSearch, state]);

  useEffect(() => {
    return () => {
      if (debounceRef.current) clearTimeout(debounceRef.current);
      if (urlDebounceRef.current) clearTimeout(urlDebounceRef.current);
      if (abortRef.current) abortRef.current.abort();
      cacheRef.current.clear();
    };
  }, []);

  return {
    state,
    results: enrichedResults,
    totalCount,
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
    refreshResults,
    isRefreshing,
    hasMore,
    refData: dictionaries,
    skillNameMap,
    setSearch,
    setAgeRange,
    setHeightRange,
    setWeightRange,
    setDates,
    setEligibility,
    toggleFacet,
    setVehicleFilter,
    clearFilters,
    loadMore,
    activeFilters,
  };
}
