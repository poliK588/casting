import React, { useState } from 'react';
import Icon from '../../shared/Icon';
import { InfoCard, InfoRow, TabError, TabLoading } from './primitives';
import { cleanText, resolvePublicImageUrl, toFiniteNumber } from './helpers';

function VehicleCard({ vehicle, index, onPreviewPhoto }) {
  const [imgErr, setImgErr] = useState(false);

  const make = cleanText(vehicle.make);
  const model = cleanText(vehicle.model);
  const year = toFiniteNumber(vehicle.year);
  const color = cleanText(vehicle.color);
  const photoUrl = resolvePublicImageUrl(vehicle.photo);
  const showPhoto = Boolean(photoUrl) && !imgErr;

  const title = [year, make, model].filter(Boolean).join(' ') || `Vehicle ${index + 1}`;

  return (
    <InfoCard id={`talent-vehicle-${vehicle.id}`} icon="car" title={title}>
      <div className="flex flex-col sm:flex-row gap-4 items-start">
        {/* Vehicle photo thumbnail with full-size preview */}
        <div className="w-full sm:w-36 flex-shrink-0">
          {showPhoto ? (
            <button
              type="button"
              onClick={() =>
                onPreviewPhoto({
                  url: photoUrl,
                  title,
                  subtitle: color ? `Color: ${color}` : null,
                })
              }
              aria-label={`Preview photo of ${title}`}
              className="group relative w-full aspect-[4/3] rounded-xl overflow-hidden border border-slate-200 bg-slate-100 focus:outline-none focus-visible:ring-2 focus-visible:ring-indigo-500"
            >
              <img
                src={photoUrl}
                alt={title}
                onError={() => setImgErr(true)}
                className="w-full h-full object-cover transition-transform duration-200 group-hover:scale-105"
              />
              <span className="absolute inset-0 bg-slate-900/0 group-hover:bg-slate-900/20 transition-colors flex items-center justify-center">
                <span className="opacity-0 group-hover:opacity-100 transition-opacity w-8 h-8 rounded-full bg-white/90 text-slate-800 flex items-center justify-center shadow">
                  <Icon name="eye" size={14} color="currentColor" />
                </span>
              </span>
            </button>
          ) : (
            <div className="w-full aspect-[4/3] rounded-xl border border-slate-200 bg-slate-50 flex flex-col items-center justify-center gap-1 text-slate-400">
              <Icon name="car" size={22} color="#cbd5e1" />
              <span className="text-[10px] font-semibold uppercase tracking-wider">No photo</span>
            </div>
          )}
        </div>

        <dl className="flex-1 min-w-0 w-full divide-y divide-slate-100">
          <InfoRow label="Make" value={make} />
          <InfoRow label="Model" value={model} />
          <InfoRow label="Year" value={year !== null ? String(year) : null} />
          <InfoRow label="Color" value={color} />
        </dl>
      </div>
    </InfoCard>
  );
}

export default function VehicleTab({ state, onRetry, onPreviewPhoto }) {
  if (state.status === 'loading') {
    return (
      <InfoCard id="talent-vehicle-loading" icon="car" title="Vehicles">
        <TabLoading label="Loading vehicles…" />
      </InfoCard>
    );
  }

  if (state.status === 'error') {
    return (
      <InfoCard id="talent-vehicle-error" icon="car" title="Vehicles">
        <TabError message={state.error} onRetry={onRetry} />
      </InfoCard>
    );
  }

  const vehicles = state.data || [];

  if (vehicles.length === 0) {
    return (
      <InfoCard id="talent-vehicle-empty" icon="car" title="Vehicles">
        <p className="text-sm text-slate-400 italic">No vehicles on file.</p>
      </InfoCard>
    );
  }

  return (
    <div className="space-y-4">
      {vehicles.map((vehicle, index) => (
        <VehicleCard
          key={vehicle.id}
          vehicle={vehicle}
          index={index}
          onPreviewPhoto={onPreviewPhoto}
        />
      ))}
    </div>
  );
}
