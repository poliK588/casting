import React, { useState } from 'react';
import { useAuth } from '../context/AuthContext';
import { useSearch } from '../context/SearchContext';
import useAdminSelection from '../hooks/useAdminSelection';
import StatsBar from '../components/admin/StatsBar';
import ActiveFiltersBar from '../components/admin/ActiveFiltersBar';
import Toolbar from '../components/admin/Toolbar';
import BulkActionBar from '../components/admin/BulkActionBar';
import TalentGrid from '../components/admin/TalentGrid';
import TalentDetailModal from '../components/modals/TalentDetailModal';

export default function AdminDashboard() {
  const { profile: authProfile } = useAuth();
  const isAuthorizedAdmin = authProfile?.role === 'admin';
  const { results, state } = useSearch();
  const [isBulkRunning, setIsBulkRunning] = useState(false);

  const selection = useAdminSelection({
    results,
    searchState: state,
    isBusy: isBulkRunning,
  });

  const activeSelectionMode = isAuthorizedAdmin && selection.selectionMode;

  return (
    <div className="flex flex-col flex-1 h-full overflow-hidden w-full">
      <StatsBar />
      <ActiveFiltersBar />
      <Toolbar
        canSelect={isAuthorizedAdmin}
        selectionMode={activeSelectionMode}
        onEnterSelectionMode={selection.enterSelectionMode}
        isBulkRunning={isBulkRunning}
      />
      {activeSelectionMode && (
        <BulkActionBar
          selection={selection}
          isBulkRunning={isBulkRunning}
          setIsBulkRunning={setIsBulkRunning}
        />
      )}
      <div className="flex-1 overflow-y-auto">
        <TalentGrid
          selectionMode={activeSelectionMode}
          isSelected={selection.isSelected}
          onToggleSelect={selection.toggleSelect}
          selectionDisabled={isBulkRunning}
        />
      </div>
      <TalentDetailModal />
    </div>
  );
}


