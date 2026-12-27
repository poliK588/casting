import React, { useContext } from 'react';
import { AppContext } from '../../context/AppContext';
import Icon from '../shared/Icon';

// Icon + badge colour per toast type (existing icons only).
const TOAST_STYLES = {
  success: { badge: 'bg-emerald-500', icon: 'checkCircle', role: 'status', live: 'polite' },
  warning: { badge: 'bg-amber-500',   icon: 'info',        role: 'status', live: 'polite' },
  error:   { badge: 'bg-red-500',     icon: 'close',       role: 'alert',  live: 'assertive' },
};

export default function Toast() {
  const { toast } = useContext(AppContext);
  if (!toast) return null;

  const style = TOAST_STYLES[toast.type] || TOAST_STYLES.success;

  return (
    <div role={style.role} aria-live={style.live} aria-atomic="true"
      className="fixed bottom-6 right-6 z-[300] flex items-center gap-3 bg-slate-900 text-white pl-4 pr-5 py-3 rounded-xl shadow-2xl text-sm font-[600] max-w-sm"
      style={{ animation: 'slideUp .2s cubic-bezier(.4,0,.2,1)' }}>
      <div className={`w-6 h-6 ${style.badge} rounded-full flex items-center justify-center flex-shrink-0`}>
        <Icon name={style.icon} size={14} color="white" />
      </div>
      {toast.msg}
    </div>
  );
}
