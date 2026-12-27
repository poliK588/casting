import React, { createContext, useState, useCallback, useRef, useEffect } from 'react';

export const AppContext = createContext();

// Auto-dismiss duration per toast type (ms).
const TOAST_DURATIONS = { success: 3000, warning: 5000, error: 6000 };

/**
 * AppProvider — Pure UI state context.
 * Search/filter state has moved to SearchContext (admin-only).
 */
export function AppProvider({ children }) {
  const [shortlist, setShortlist] = useState(new Set());
  const [activeNav, setActiveNav] = useState(null);
  const [sidebarExpanded, setSidebarExpanded] = useState(true);
  const [viewMode, setViewMode] = useState('grid');

  const [talentModal, setTalentModal] = useState(null);
  const [showAddTalent, setShowAddTalent] = useState(false);
  const [showNewProject, setShowNewProject] = useState(false);

  const [toast, setToast] = useState(null);

  const toastTimerRef = useRef(null);

  // showToast(message, type = 'success') — type: 'success' | 'warning' | 'error'.
  // Unknown/omitted types fall back to 'success' so legacy showToast(message)
  // callers keep working unchanged.
  const showToast = useCallback((msg, type = 'success') => {
    const safeType = Object.prototype.hasOwnProperty.call(TOAST_DURATIONS, type) ? type : 'success';
    if (toastTimerRef.current) clearTimeout(toastTimerRef.current);
    setToast({ msg, type: safeType });
    toastTimerRef.current = setTimeout(() => {
      toastTimerRef.current = null;
      setToast(null);
    }, TOAST_DURATIONS[safeType]);
  }, []);

  // Clear any pending dismissal timer on unmount.
  useEffect(() => () => {
    if (toastTimerRef.current) {
      clearTimeout(toastTimerRef.current);
      toastTimerRef.current = null;
    }
  }, []);

  const toggleShortlist = useCallback((id) => {
    setShortlist(prev => {
      const next = new Set(prev);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });
  }, []);

  return (
    <AppContext.Provider value={{
      shortlist, toggleShortlist,
      activeNav, setActiveNav,
      sidebarExpanded, setSidebarExpanded,
      viewMode, setViewMode,
      talentModal, setTalentModal,
      showAddTalent, setShowAddTalent,
      showNewProject, setShowNewProject,
      toast, showToast,
    }}>
      {children}
    </AppContext.Provider>
  );
}
