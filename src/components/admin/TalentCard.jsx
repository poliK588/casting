import React, { useContext, useState } from 'react';
import { AppContext } from '../../context/AppContext';
import { StatusBadge, UnionBadge, SkillTag } from '../shared/UIHelpers';
import VerificationBadge from '../shared/StatusBadge';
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

export default function TalentCard({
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
  // A broken URL falls back once; failure is tracked per URL so a new valid URL
  // (e.g. after a refresh) is tried again.
  const imgSrc = typeof t.img === 'string' && t.img.trim() ? t.img.trim() : null;
  const showFallback = !imgSrc || failedSrc === imgSrc;

  const skills = t.skillNames || [];

  return (
    <div
      className={`talent-card bg-white rounded-2xl border overflow-hidden shadow-sm flex flex-col cursor-default transition-colors ${
        selectionMode && selected
          ? 'border-indigo-500 ring-2 ring-indigo-500/20'
          : 'border-slate-100 hover:border-slate-200'
      }`}
    >
      {/* Headshot */}
      <div className="relative overflow-hidden group" style={{ aspectRatio: '3/4' }}>
        {showFallback ? (
          <div
            role="img"
            aria-label={`No photo uploaded for ${t.name}`}
            className="w-full h-full flex flex-col items-center justify-center"
            style={{ backgroundColor: '#F1F5F9' }}
          >
            <PersonOutline size={72} strokeWidth={0.7} />
            <span style={{ marginTop: 12, fontSize: 12, fontWeight: 500, color: '#64748B' }}>
              No photo uploaded
            </span>
          </div>
        ) : (
          <img
            src={imgSrc}
            alt={t.name}
            loading="lazy"
            onError={() => setFailedSrc(imgSrc)}
            className="w-full h-full object-cover object-top transition-transform duration-300 group-hover:scale-105"
          />
        )}
        <div className="absolute inset-0 bg-gradient-to-t from-black/65 via-transparent to-transparent opacity-0 group-hover:opacity-100 transition-opacity duration-200" />

        {/* Top badges */}
        <div className="absolute top-2 left-2 right-2 flex items-start justify-between gap-1.5">
          <div className="flex items-center gap-1.5 min-w-0">
            {selectionMode && (
              <label
                onClick={(e) => e.stopPropagation()}
                className="inline-flex items-center justify-center w-6 h-6 rounded-md bg-white/95 backdrop-blur-sm shadow-sm border border-slate-200/80 cursor-pointer flex-shrink-0"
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
            <StatusBadge status={t.status || 'available'} />
          </div>
          <button
            type="button"
            onClick={(e) => {
              e.stopPropagation();
              toggleShortlist(t.id);
            }}
            className={`w-7 h-7 rounded-full backdrop-blur-sm flex items-center justify-center shadow-sm transition-all border flex-shrink-0 ${inShortlist ? 'bg-accent text-white border-accent' : 'bg-white/90 text-slate-400 border-transparent hover:bg-white hover:text-accent'}`}
            title={inShortlist ? 'Remove from shortlist' : 'Add to shortlist'}
          >
            <Icon name="starFill" size={14} color="currentColor" />
          </button>
        </div>

        {/* Quick actions on hover */}
        <div className="card-actions absolute bottom-2 left-2 right-2 flex items-center gap-1.5 opacity-0 group-hover:opacity-100">
          <button onClick={() => setTalentModal?.(t)}
            className="flex-1 flex items-center justify-center gap-1 h-7 bg-white/95 backdrop-blur-sm rounded-lg text-[11px] font-bold text-navy-900 hover:bg-white transition-colors shadow-sm">
            <Icon name="eye" size={12} color="#0f172a" /> View
          </button>
          <button
            className="w-7 h-7 bg-white/95 backdrop-blur-sm rounded-lg flex items-center justify-center text-slate-500 hover:bg-white hover:text-navy-900 transition-colors shadow-sm">
            <Icon name="download" size={13} color="currentColor" />
          </button>
        </div>
      </div>

      {/* Card body */}
      <div className="px-3 py-2.5 flex flex-col gap-1.5">
        <div className="flex items-start justify-between gap-1">
          <div className="min-w-0">
            <div className="flex items-center gap-1 min-w-0">
              <p className="text-sm font-bold text-slate-800 truncate leading-tight">{t.name}</p>
              {t.verification_status === 'verified' && (
                <span className="flex-shrink-0">
                  <VerificationBadge status="verified" type="verification" />
                </span>
              )}
            </div>
            <p className="text-[11px] text-slate-400 mt-0.5">
              {t.age ? `${t.age} yrs` : '—'} &bull; {t.city || '—'}
            </p>
          </div>
          <UnionBadge union={t.union_status} />
        </div>
        {skills.length > 0 && (
          <div className="flex flex-wrap gap-1 pt-0.5">
            {skills.slice(0, 3).map(s => <SkillTag key={s} skill={s} />)}
            {skills.length > 3 && (
              <span className="inline-flex items-center px-2 py-0.5 bg-slate-100 text-slate-500 rounded-full text-[10px] font-semibold">
                +{skills.length - 3}
              </span>
            )}
          </div>
        )}
      </div>
    </div>
  );
}
