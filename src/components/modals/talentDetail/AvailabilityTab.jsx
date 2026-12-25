import React from 'react';
import { calculateOverallStatus } from '../../../services/talentService';
import Icon from '../../shared/Icon';
import { Badge, InfoCard, TabError, TabLoading } from './primitives';
import { AVAILABILITY, toFiniteNumber } from './helpers';

const DAYS_OF_WEEK = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

function buildMonthGrid(year, month, map) {
  const today = new Date();
  const daysInMonth = new Date(year, month, 0).getDate();
  const firstDayOfWeek = new Date(year, month - 1, 1).getDay();

  const cells = [];
  for (let i = 0; i < firstDayOfWeek; i++) cells.push(null);
  for (let day = 1; day <= daysInMonth; day++) {
    const dateStr = `${year}-${String(month).padStart(2, '0')}-${String(day).padStart(2, '0')}`;
    const isToday =
      day === today.getDate() &&
      month === today.getMonth() + 1 &&
      year === today.getFullYear();
    cells.push({
      day,
      dateStr,
      status: map[dateStr] || 'free',
      isToday,
    });
  }
  while (cells.length % 7 !== 0) cells.push(null);
  return cells;
}

export default function AvailabilityTab({
  talent,
  year,
  month,
  state,
  onPrevMonth,
  onNextMonth,
  onRetry,
}) {
  const searchStatus = AVAILABILITY[talent.status] || null;
  const busyDays = toFiniteNumber(talent.busy_days);
  const partialDays = toFiniteNumber(talent.partial_days);

  const monthName = new Date(year, month - 1).toLocaleString('en-US', { month: 'long' });
  const isLoading = state.status === 'loading';
  const hasError = state.status === 'error';
  const isRestricted = state.status === 'restricted';

  const availabilityMap = state.data?.map || {};
  const monthOverall = state.status === 'loaded'
    ? calculateOverallStatus(availabilityMap, year, month)
    : null;
  const monthOverallBadge = monthOverall ? AVAILABILITY[monthOverall] : null;
  const cells = buildMonthGrid(year, month, availabilityMap);

  return (
    <div className="space-y-4">
      {/* Search-window summary from search_talents */}
      <InfoCard id="talent-avail-summary" icon="calendar" title="Current Search Window">
        <div className="flex flex-wrap items-center justify-between gap-3">
          <div className="flex flex-wrap items-center gap-2">
            {searchStatus ? (
              <Badge cls={searchStatus.cls} dot={searchStatus.dot}>
                {searchStatus.label}
              </Badge>
            ) : (
              <span className="text-xs text-slate-400 italic">Not provided</span>
            )}
            <span className="text-xs text-slate-500">
              {busyDays !== null && partialDays !== null
                ? `${busyDays} busy day${busyDays === 1 ? '' : 's'} • ${partialDays} partial day${partialDays === 1 ? '' : 's'}`
                : 'Based on active search dates'}
            </span>
          </div>
        </div>
      </InfoCard>

      {/* Monthly read-only calendar */}
      <InfoCard
        id="talent-avail-calendar"
        icon="calendar"
        title="Monthly Calendar (Read-Only)"
        rightSlot={
          !isRestricted && (
            <div className="flex items-center gap-1.5">
              <button
                type="button"
                onClick={onPrevMonth}
                disabled={isLoading}
                aria-label="Previous month"
                className="w-7 h-7 flex items-center justify-center rounded-lg border border-slate-200 text-slate-500 hover:bg-slate-50 hover:text-slate-800 disabled:opacity-40 transition-colors focus:outline-none focus-visible:ring-2 focus-visible:ring-indigo-500"
              >
                <svg width="12" height="12" fill="none" stroke="currentColor" strokeWidth="2.2" viewBox="0 0 24 24">
                  <path strokeLinecap="round" strokeLinejoin="round" d="M15 19l-7-7 7-7" />
                </svg>
              </button>
              <span className="text-xs font-bold text-slate-700 min-w-[116px] text-center">
                {monthName} {year}
              </span>
              <button
                type="button"
                onClick={onNextMonth}
                disabled={isLoading}
                aria-label="Next month"
                className="w-7 h-7 flex items-center justify-center rounded-lg border border-slate-200 text-slate-500 hover:bg-slate-50 hover:text-slate-800 disabled:opacity-40 transition-colors focus:outline-none focus-visible:ring-2 focus-visible:ring-indigo-500"
              >
                <svg width="12" height="12" fill="none" stroke="currentColor" strokeWidth="2.2" viewBox="0 0 24 24">
                  <path strokeLinecap="round" strokeLinejoin="round" d="M9 5l7 7-7 7" />
                </svg>
              </button>
            </div>
          )
        }
      >
        {isLoading ? (
          <TabLoading label={`Loading ${monthName} ${year} availability…`} />
        ) : hasError ? (
          <TabError message={state.error} onRetry={onRetry} />
        ) : isRestricted ? (
          <div className="flex items-start gap-3 rounded-xl border border-amber-200 bg-amber-50/70 px-3.5 py-3">
            <div className="w-8 h-8 rounded-lg bg-amber-100 text-amber-700 flex items-center justify-center flex-shrink-0 mt-0.5">
              <Icon name="lock" size={14} color="currentColor" />
            </div>
            <div className="min-w-0">
              <p className="text-xs font-bold text-slate-800">Detailed Calendar Restricted</p>
              <p className="text-xs text-amber-800 mt-0.5 leading-relaxed">
                {state.error ||
                  'Day-by-day availability cannot be read under current database RLS permissions. The search-window summary above remains accurate.'}
              </p>
            </div>
          </div>
        ) : (
          <div className="space-y-3">
            {monthOverallBadge && (
              <div className="flex items-center justify-between text-xs text-slate-500">
                <span>Month overview</span>
                <Badge cls={monthOverallBadge.cls} dot={monthOverallBadge.dot}>
                  {monthOverallBadge.label}
                </Badge>
              </div>
            )}

            <div className="grid grid-cols-7 gap-1 text-center">
              {DAYS_OF_WEEK.map((d) => (
                <div key={d} className="text-[10px] font-bold uppercase tracking-wider text-slate-400 py-1">
                  {d}
                </div>
              ))}
              {cells.map((cell, idx) => {
                if (!cell) return <div key={`empty-${idx}`} className="h-8" />;
                const statusCls =
                  cell.status === 'busy'
                    ? 'bg-red-50 text-red-700 border-red-200'
                    : cell.status === 'partial'
                      ? 'bg-amber-50 text-amber-700 border-amber-200'
                      : 'bg-emerald-50/80 text-emerald-700 border-emerald-200/70';
                return (
                  <div
                    key={cell.dateStr}
                    title={`${cell.dateStr}: ${cell.status === 'free' ? 'Available' : cell.status}`}
                    className={`h-8 rounded-lg border flex items-center justify-center text-xs font-semibold ${statusCls} ${
                      cell.isToday ? 'ring-2 ring-indigo-500 ring-offset-1' : ''
                    }`}
                  >
                    {cell.day}
                  </div>
                );
              })}
            </div>

            <div className="flex flex-wrap items-center justify-between gap-2 pt-1 text-[11px] text-slate-500">
              <div className="flex items-center gap-3">
                <span className="inline-flex items-center gap-1.5">
                  <span className="w-2.5 h-2.5 rounded bg-emerald-100 border border-emerald-300" /> Free
                </span>
                <span className="inline-flex items-center gap-1.5">
                  <span className="w-2.5 h-2.5 rounded bg-amber-100 border border-amber-300" /> Partial
                </span>
                <span className="inline-flex items-center gap-1.5">
                  <span className="w-2.5 h-2.5 rounded bg-red-100 border border-red-300" /> Busy
                </span>
              </div>
              {state.data?.unverifiedRls && (
                <span className="text-[10px] text-slate-400 italic">
                  No blocked dates returned for this month.
                </span>
              )}
            </div>
          </div>
        )}
      </InfoCard>
    </div>
  );
}
