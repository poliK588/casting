import React, { useState, useEffect, useRef, useCallback, useContext } from 'react';
import { saveAvailability, getAvailability } from '../../services/talentService';
import { AppContext } from '../../context/AppContext';

const STATUS_CYCLE = ['free', 'busy', 'partial'];

const getMonthPrefix = (y, m) => `${y}-${String(m).padStart(2, '0')}-`;

const normalizeMonthMap = (map, y, m) => {
  const prefix = getMonthPrefix(y, m);
  const normalized = {};
  Object.entries(map || {}).forEach(([date, status]) => {
    if (date.startsWith(prefix) && (status === 'busy' || status === 'partial')) {
      normalized[date] = status;
    }
  });
  return normalized;
};

const hasUnsavedMonthChanges = (savedMap, currentMap, y, m) => {
  const a = normalizeMonthMap(savedMap, y, m);
  const b = normalizeMonthMap(currentMap, y, m);
  const keysA = Object.keys(a);
  const keysB = Object.keys(b);
  if (keysA.length !== keysB.length) return true;
  return keysA.some((key) => a[key] !== b[key]);
};

const getAdjacentMonth = (y, m, delta) => {
  if (delta < 0) return m === 1 ? { year: y - 1, month: 12 } : { year: y, month: m - 1 };
  return m === 12 ? { year: y + 1, month: 1 } : { year: y, month: m + 1 };
};

export default function AvailabilityModal({ talentId, year, month, initialMap, onSave, onSaved, onClose }) {
  const { showToast } = useContext(AppContext) || {};
  const [viewYear, setViewYear] = useState(year);
  const [viewMonth, setViewMonth] = useState(month);
  const [savedMonthMap, setSavedMonthMap] = useState(() => normalizeMonthMap(initialMap, year, month));
  const [localMap, setLocalMap] = useState(() => normalizeMonthMap(initialMap, year, month));
  const [isSaving, setIsSaving] = useState(false);
  const [saveError, setSaveError] = useState('');
  const [pendingNav, setPendingNav] = useState(null);
  const [isDragging, setIsDragging] = useState(false);
  const [dragStatus, setDragStatus] = useState(null);
  const gridRef = useRef(null);
  const isInitialMountRef = useRef(true);

  const daysRow = ['S', 'M', 'T', 'W', 'T', 'F', 'S'];
  const today = new Date();

  // ── Load data when navigating months (month-by-month, no multi-month drafts) ──
  const loadMonth = useCallback(async () => {
    if (!talentId) return;
    if (isInitialMountRef.current) {
      isInitialMountRef.current = false;
      const init = normalizeMonthMap(initialMap, year, month);
      setSavedMonthMap(init);
      setLocalMap({ ...init });
      return;
    }
    const data = await getAvailability(talentId, viewYear, viewMonth);
    const map = {};
    (data || []).forEach(row => { map[row.date] = row.status; });
    const normalized = normalizeMonthMap(map, viewYear, viewMonth);
    setSavedMonthMap(normalized);
    setLocalMap({ ...normalized });
  }, [talentId, viewYear, viewMonth, year, month, initialMap]);

  useEffect(() => { loadMonth(); }, [loadMonth]);

  // ── Calendar generation ──
  const daysInMonth = new Date(viewYear, viewMonth, 0).getDate();
  const firstDayOfWeek = new Date(viewYear, viewMonth - 1, 1).getDay();
  const monthName = new Date(viewYear, viewMonth - 1).toLocaleString('en-US', { month: 'long' });

  const grid = [];
  for (let i = 0; i < firstDayOfWeek; i++) grid.push(null);
  for (let d = 1; d <= daysInMonth; d++) grid.push(d);
  while (grid.length % 7 !== 0) grid.push(null);

  const getDateStr = (day) => `${viewYear}-${String(viewMonth).padStart(2, '0')}-${String(day).padStart(2, '0')}`;
  const getStatus = (day) => localMap[getDateStr(day)] || 'free';

  // ── Click: cycle status ──
  const cycleDay = (day) => {
    const dateStr = getDateStr(day);
    const current = localMap[dateStr] || 'free';
    const nextIdx = (STATUS_CYCLE.indexOf(current) + 1) % STATUS_CYCLE.length;
    const nextStatus = STATUS_CYCLE[nextIdx];
    setLocalMap(prev => ({ ...prev, [dateStr]: nextStatus }));
  };

  // ── Drag: set all dragged days to same status ──
  const handleMouseDown = (day) => {
    if (!day) return;
    const dateStr = getDateStr(day);
    const current = localMap[dateStr] || 'free';
    const nextIdx = (STATUS_CYCLE.indexOf(current) + 1) % STATUS_CYCLE.length;
    const nextStatus = STATUS_CYCLE[nextIdx];
    setDragStatus(nextStatus);
    setIsDragging(true);
    setLocalMap(prev => ({ ...prev, [dateStr]: nextStatus }));
  };

  const handleMouseEnter = (day) => {
    if (!isDragging || !day || dragStatus === null) return;
    const dateStr = getDateStr(day);
    setLocalMap(prev => ({ ...prev, [dateStr]: dragStatus }));
  };

  const handleMouseUp = () => {
    setIsDragging(false);
    setDragStatus(null);
  };

  useEffect(() => {
    document.addEventListener('mouseup', handleMouseUp);
    return () => document.removeEventListener('mouseup', handleMouseUp);
  }, []);

  // ── Lock body scroll ──
  useEffect(() => {
    document.body.style.overflow = 'hidden';
    return () => { document.body.style.overflow = ''; };
  }, []);

  // ── Close on Escape (dismiss confirmation dialog first if open) ──
  useEffect(() => {
    const handleKey = (e) => {
      if (e.key !== 'Escape' || isSaving) return;
      if (pendingNav) {
        setPendingNav(null);
        setSaveError('');
      } else {
        onClose();
      }
    };
    document.addEventListener('keydown', handleKey);
    return () => document.removeEventListener('keydown', handleKey);
  }, [onClose, pendingNav, isSaving]);

  // ── Month nav with unsaved-changes guard ──
  const requestMonthChange = (delta) => {
    if (isSaving) return;
    const target = getAdjacentMonth(viewYear, viewMonth, delta);
    if (hasUnsavedMonthChanges(savedMonthMap, localMap, viewYear, viewMonth)) {
      setSaveError('');
      setPendingNav(target);
      return;
    }
    setSaveError('');
    setViewYear(target.year);
    setViewMonth(target.month);
  };

  const prevMonth = () => requestMonthChange(-1);
  const nextMonth = () => requestMonthChange(1);

  // ── Confirmation dialog actions ──
  const handleSaveAndContinue = async () => {
    if (!talentId || isSaving || !pendingNav) return;
    setIsSaving(true);
    setSaveError('');
    try {
      await saveAvailability(talentId, localMap);
      const target = pendingNav;
      setSavedMonthMap(normalizeMonthMap(localMap, viewYear, viewMonth));
      setPendingNav(null);
      setViewYear(target.year);
      setViewMonth(target.month);
      onSaved?.();
      showToast?.('Availability saved successfully.');
    } catch (err) {
      console.error('Failed to save availability:', err);
      setSaveError(err?.message || 'Failed to save availability. Please try again.');
    } finally {
      setIsSaving(false);
    }
  };

  const handleDiscardAndContinue = () => {
    if (isSaving || !pendingNav) return;
    const target = pendingNav;
    setPendingNav(null);
    setSaveError('');
    setLocalMap({ ...savedMonthMap });
    setViewYear(target.year);
    setViewMonth(target.month);
  };

  const handleCancelNav = () => {
    if (isSaving) return;
    setPendingNav(null);
    setSaveError('');
  };

  // ── Save ──
  const handleSave = async () => {
    if (!talentId || isSaving) return;
    setIsSaving(true);
    setSaveError('');
    try {
      await saveAvailability(talentId, localMap);
      const normalized = normalizeMonthMap(localMap, viewYear, viewMonth);
      setSavedMonthMap(normalized);
      showToast?.('Availability saved successfully.');
      onSave(normalized);
    } catch (err) {
      console.error('Failed to save availability:', err);
      setSaveError(err?.message || 'Failed to save availability. Please try again.');
    } finally {
      setIsSaving(false);
    }
  };

  // ── Day cell color logic ──
  const getCellClasses = (day) => {
    if (!day) return 'bg-transparent';
    const status = getStatus(day);
    const isToday = day === today.getDate() && viewMonth === today.getMonth() + 1 && viewYear === today.getFullYear();
    let cls = 'rounded-lg flex items-center justify-center text-sm font-semibold cursor-pointer select-none transition-colors duration-100 ';
    if (status === 'free') cls += 'bg-emerald-500/15 text-emerald-300 hover:bg-emerald-500/25';
    else if (status === 'busy') cls += 'bg-red-500/15 text-red-300 hover:bg-red-500/25';
    else if (status === 'partial') cls += 'bg-amber-500/15 text-amber-300 hover:bg-amber-500/25';
    if (isToday) cls += ' ring-2 ring-indigo-400 ring-offset-1 ring-offset-transparent';
    return cls;
  };

  return (
    <div
      className="fixed inset-0 z-[200] modal-backdrop flex items-center justify-center p-4"
      style={{
        background: 'rgba(15, 23, 42, 0.25)',
        backdropFilter: 'blur(24px)',
        WebkitBackdropFilter: 'blur(24px)',
      }}
      onClick={onClose}
    >
      <div
        className="glass-panel modal-panel w-full max-w-xl flex flex-col overflow-hidden"
        style={{ borderRadius: '1.25rem' }}
        onClick={(e) => e.stopPropagation()}
      >
        {/* ── Header ── */}
        <div className="flex items-center justify-between px-6 pt-5 pb-3">
          <div>
            <h2 className="text-lg font-bold text-white tracking-tight">Set Availability</h2>
            <p className="text-xs mt-0.5" style={{ color: 'var(--color-navy-400)' }}>Click or drag days to cycle: Free → Busy → Partial</p>
          </div>
          <button
            onClick={onClose}
            className="w-9 h-9 rounded-xl flex items-center justify-center transition-colors cursor-pointer bg-white/5 hover:bg-white/10"
          >
            <svg width="18" height="18" fill="none" strokeWidth="2.5" viewBox="0 0 24 24" style={{ stroke: 'var(--color-navy-100)' }}>
              <path strokeLinecap="round" d="M18 6L6 18M6 6l12 12"/>
            </svg>
          </button>
        </div>

        {/* ── Month navigation ── */}
        <div className="flex items-center justify-center gap-4 px-6 pb-3">
          <button onClick={prevMonth} className="w-8 h-8 flex items-center justify-center rounded-lg hover:bg-white/5 transition-colors text-white/40 hover:text-white cursor-pointer">
            <svg width="14" height="14" fill="none" stroke="currentColor" strokeWidth="2.5" viewBox="0 0 24 24"><path strokeLinecap="round" d="M15 19l-7-7 7-7"/></svg>
          </button>
          <span className="text-sm font-bold text-white tracking-wide min-w-[140px] text-center">
            {monthName} {viewYear}
          </span>
          <button onClick={nextMonth} className="w-8 h-8 flex items-center justify-center rounded-lg hover:bg-white/5 transition-colors text-white/40 hover:text-white cursor-pointer">
            <svg width="14" height="14" fill="none" stroke="currentColor" strokeWidth="2.5" viewBox="0 0 24 24"><path strokeLinecap="round" d="M9 5l7 7-7 7"/></svg>
          </button>
        </div>

        {/* ── Calendar grid ── */}
        <div className="px-6 pb-2" ref={gridRef}>
          {/* Day-of-week headers */}
          <div className="grid grid-cols-7 gap-1.5 mb-1.5">
            {daysRow.map((d, i) => (
              <div key={i} className="h-8 flex items-center justify-center text-[10px] font-bold text-white/30 uppercase tracking-wider">{d}</div>
            ))}
          </div>
          {/* Day cells */}
          <div className="grid grid-cols-7 gap-1.5">
            {grid.map((day, i) => (
              <div
                key={i}
                className={`h-[44px] ${getCellClasses(day)}`}
                onMouseDown={() => day && handleMouseDown(day)}
                onMouseEnter={() => day && handleMouseEnter(day)}
              >
                {day || ''}
              </div>
            ))}
          </div>
        </div>

        {/* ── Legend ── */}
        <div className="flex items-center justify-center gap-5 px-6 py-3">
          <div className="flex items-center gap-1.5 text-[10px] font-medium text-white/40">
            <div className="w-3 h-3 rounded bg-emerald-500/15" /> Free
          </div>
          <div className="flex items-center gap-1.5 text-[10px] font-medium text-white/40">
            <div className="w-3 h-3 rounded bg-amber-500/15" /> Partial
          </div>
          <div className="flex items-center gap-1.5 text-[10px] font-medium text-white/40">
            <div className="w-3 h-3 rounded bg-red-500/15" /> Busy
          </div>
        </div>

        {/* ── Save Error (main modal) ── */}
        {saveError && !pendingNav && (
          <div role="alert" className="mx-6 mb-3 p-3 bg-red-500/10 border border-red-500/30 text-red-300 text-xs font-semibold rounded-xl">
            {saveError}
          </div>
        )}

        {/* ── Actions ── */}
        <div className="flex items-center justify-end gap-3 px-6 pb-5 pt-1 border-t border-white/7">
          <button
            onClick={onClose}
            disabled={isSaving}
            className="h-9 px-5 rounded-xl text-xs font-bold text-white/60 hover:text-white hover:bg-white/5 transition-colors cursor-pointer disabled:opacity-50"
          >
            Cancel
          </button>
          <button
            onClick={handleSave}
            disabled={isSaving}
            className="btn-primary h-9 px-6 !rounded-xl text-xs font-bold flex items-center gap-2 disabled:opacity-50"
          >
            {isSaving ? (
              <svg className="animate-spin h-4 w-4 text-white" fill="none" viewBox="0 0 24 24">
                <circle className="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" strokeWidth="4" />
                <path className="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8V0C5.373 0 0 5.373 0 12h4zm2 5.291A7.962 7.962 0 014 12H0c0 3.042 1.135 5.824 3 7.938l3-2.647z" />
              </svg>
            ) : (
              <svg width="14" height="14" fill="none" stroke="currentColor" strokeWidth="2" viewBox="0 0 24 24"><path strokeLinecap="round" d="M5 13l4 4L19 7"/></svg>
            )}
            {isSaving ? 'Saving...' : 'Save'}
          </button>
        </div>
      </div>

      {/* ── Unsaved Changes Confirmation Dialog ── */}
      {pendingNav && (
        <div
          role="dialog"
          aria-modal="true"
          aria-labelledby="unsaved-availability-title"
          className="fixed inset-0 z-[210] flex items-center justify-center bg-black/60 backdrop-blur-sm p-4"
          onClick={(e) => { e.stopPropagation(); handleCancelNav(); }}
        >
          <div
            className="glass-panel !rounded-2xl p-6 max-w-md w-full border border-white/10 shadow-2xl"
            onClick={(e) => e.stopPropagation()}
          >
            <div className="flex items-start gap-3 mb-4">
              <div className="w-10 h-10 rounded-xl bg-amber-500/15 text-amber-400 flex items-center justify-center flex-shrink-0">
                <svg width="20" height="20" fill="none" stroke="currentColor" strokeWidth="2" viewBox="0 0 24 24">
                  <path strokeLinecap="round" strokeLinejoin="round" d="M12 9v4m0 4h.01M10.29 3.86L1.82 18a2 2 0 001.71 3h16.94a2 2 0 001.71-3L13.71 3.86a2 2 0 00-3.42 0z" />
                </svg>
              </div>
              <div>
                <h3 id="unsaved-availability-title" className="text-base font-bold text-white">
                  Unsaved Changes
                </h3>
                <p className="text-xs text-white/60 mt-1 leading-relaxed">
                  You have unsaved availability changes for {monthName} {viewYear}. Would you like to save them before switching months?
                </p>
              </div>
            </div>

            {saveError && (
              <div role="alert" className="mb-4 p-3 bg-red-500/10 border border-red-500/30 text-red-300 text-xs font-semibold rounded-xl">
                {saveError}
              </div>
            )}

            <div className="flex flex-wrap items-center justify-end gap-2 pt-3 border-t border-white/10">
              <button
                type="button"
                onClick={handleCancelNav}
                disabled={isSaving}
                className="h-9 px-4 rounded-xl border border-white/10 text-xs font-bold text-white/70 hover:text-white hover:bg-white/5 transition-colors cursor-pointer disabled:opacity-50"
              >
                Cancel
              </button>
              <button
                type="button"
                onClick={handleDiscardAndContinue}
                disabled={isSaving}
                className="h-9 px-4 rounded-xl bg-red-500/15 border border-red-500/30 text-xs font-bold text-red-300 hover:bg-red-500/25 transition-colors cursor-pointer disabled:opacity-50"
              >
                Discard Changes
              </button>
              <button
                type="button"
                onClick={handleSaveAndContinue}
                disabled={isSaving}
                className="btn-primary h-9 px-4 !rounded-xl text-xs font-bold flex items-center gap-2 disabled:opacity-50"
              >
                {isSaving ? 'Saving...' : 'Save & Continue'}
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
