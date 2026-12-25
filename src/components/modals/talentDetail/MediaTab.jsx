import React, { useState } from 'react';
import Icon from '../../shared/Icon';
import { InfoCard, TabError, TabLoading } from './primitives';
import { cleanText, formatFileSize } from './helpers';

function PhotoThumb({ item, onPreview }) {
  const [failed, setFailed] = useState(false);
  const label = cleanText(item.original_filename) || 'Portfolio photo';

  if (!item.resolvedUrl || failed) {
    return (
      <div className="aspect-square rounded-xl border border-slate-200 bg-slate-50 flex flex-col items-center justify-center gap-1.5 text-slate-400 p-2 text-center">
        <Icon name="user" size={24} color="#cbd5e1" />
        <span className="text-[10px] font-semibold">Unavailable</span>
      </div>
    );
  }

  return (
    <button
      type="button"
      onClick={() =>
        onPreview({
          url: item.resolvedUrl,
          title: item.is_primary ? 'Primary Headshot' : label,
          subtitle: formatFileSize(item.file_size_bytes),
        })
      }
      aria-label={`Preview ${label}`}
      className="group relative aspect-square rounded-xl overflow-hidden border border-slate-200 bg-slate-100 focus:outline-none focus-visible:ring-2 focus-visible:ring-indigo-500"
    >
      <img
        src={item.resolvedUrl}
        alt={label}
        onError={() => setFailed(true)}
        className="w-full h-full object-cover object-top transition-transform duration-200 group-hover:scale-105"
      />
      {item.is_primary && (
        <span className="absolute top-2 left-2 px-2 py-0.5 rounded-full bg-indigo-600/90 text-white text-[10px] font-bold uppercase tracking-wide shadow-xs">
          Primary
        </span>
      )}
      <span className="absolute inset-0 bg-slate-900/0 group-hover:bg-slate-900/20 transition-colors flex items-center justify-center">
        <span className="opacity-0 group-hover:opacity-100 transition-opacity w-8 h-8 rounded-full bg-white/90 text-slate-800 flex items-center justify-center shadow">
          <Icon name="eye" size={14} color="currentColor" />
        </span>
      </span>
    </button>
  );
}

function RestrictedMediaNotice({ kind, item }) {
  const name = cleanText(item.original_filename) || item.storage_path?.split('/').pop() || `${kind} file`;
  return (
    <div className="flex items-start gap-3 rounded-xl border border-amber-200/80 bg-amber-50/70 px-3.5 py-3">
      <div className="w-8 h-8 rounded-lg bg-amber-100 text-amber-700 flex items-center justify-center flex-shrink-0 mt-0.5">
        <Icon name="lock" size={14} color="currentColor" />
      </div>
      <div className="min-w-0 flex-1">
        <p className="text-xs font-bold text-slate-800 truncate">{name}</p>
        <p className="text-[11px] text-amber-800 mt-0.5">
          {kind} playback is unavailable under current storage permissions.
        </p>
      </div>
    </div>
  );
}

export default function MediaTab({ state, onRetry, onPreviewPhoto }) {
  if (state.status === 'loading') {
    return (
      <InfoCard id="talent-media-loading" icon="grid" title="Profile Media">
        <TabLoading label="Loading profile media…" />
      </InfoCard>
    );
  }

  if (state.status === 'error') {
    return (
      <InfoCard id="talent-media-error" icon="grid" title="Profile Media">
        <TabError message={state.error} onRetry={onRetry} />
      </InfoCard>
    );
  }

  const items = state.data || [];
  const photos = items.filter((m) => m.type === 'image');
  const videos = items.filter((m) => m.type === 'video');
  const audio = items.filter((m) => m.type === 'audio');

  if (items.length === 0) {
    return (
      <InfoCard id="talent-media-empty" icon="grid" title="Profile Media">
        <p className="text-sm text-slate-400 italic">No profile media uploaded.</p>
      </InfoCard>
    );
  }

  return (
    <div className="space-y-4">
      <InfoCard
        id="talent-media-photos"
        icon="grid"
        title="Photos"
        rightSlot={<span className="text-[11px] font-semibold text-slate-400">{photos.length}</span>}
      >
        {photos.length > 0 ? (
          <div className="grid grid-cols-2 sm:grid-cols-3 gap-3">
            {photos.map((photo) => (
              <PhotoThumb key={photo.id} item={photo} onPreview={onPreviewPhoto} />
            ))}
          </div>
        ) : (
          <p className="text-sm text-slate-400 italic">No portfolio photos uploaded.</p>
        )}
      </InfoCard>

      <InfoCard
        id="talent-media-videos"
        icon="play"
        title="Videos"
        rightSlot={<span className="text-[11px] font-semibold text-slate-400">{videos.length}</span>}
      >
        {videos.length > 0 ? (
          <div className="space-y-3">
            {videos.map((vid) => {
              const title = cleanText(vid.original_filename) || vid.storage_path?.split('/').pop() || 'Video';
              if (vid.restricted || !vid.resolvedUrl) {
                return <RestrictedMediaNotice key={vid.id} kind="Video" item={vid} />;
              }
              return (
                <div key={vid.id} className="rounded-xl border border-slate-200 overflow-hidden bg-slate-950">
                  <video
                    src={vid.resolvedUrl}
                    controls
                    preload="metadata"
                    className="w-full aspect-video object-contain bg-black"
                  />
                  <div className="flex items-center justify-between gap-2 px-3 py-2 bg-white border-t border-slate-100">
                    <span className="text-xs font-semibold text-slate-700 truncate">{title}</span>
                    {vid.is_primary && (
                      <span className="text-[10px] font-bold uppercase tracking-wide text-indigo-700 bg-indigo-50 border border-indigo-200 px-2 py-0.5 rounded-full flex-shrink-0">
                        Showreel
                      </span>
                    )}
                  </div>
                </div>
              );
            })}
          </div>
        ) : (
          <p className="text-sm text-slate-400 italic">No videos uploaded.</p>
        )}
      </InfoCard>

      <InfoCard
        id="talent-media-audio"
        icon="play"
        title="Audio"
        rightSlot={<span className="text-[11px] font-semibold text-slate-400">{audio.length}</span>}
      >
        {audio.length > 0 ? (
          <div className="space-y-2.5">
            {audio.map((clip) => {
              const title = cleanText(clip.original_filename) || clip.storage_path?.split('/').pop() || 'Audio clip';
              if (clip.restricted || !clip.resolvedUrl) {
                return <RestrictedMediaNotice key={clip.id} kind="Audio" item={clip} />;
              }
              return (
                <div key={clip.id} className="rounded-xl border border-slate-200 bg-slate-50/70 p-3 space-y-2">
                  <div className="flex items-center justify-between gap-2">
                    <span className="text-xs font-semibold text-slate-700 truncate">{title}</span>
                    {formatFileSize(clip.file_size_bytes) && (
                      <span className="text-[11px] text-slate-400 flex-shrink-0">
                        {formatFileSize(clip.file_size_bytes)}
                      </span>
                    )}
                  </div>
                  <audio src={clip.resolvedUrl} controls preload="metadata" className="w-full h-9" />
                </div>
              );
            })}
          </div>
        ) : (
          <p className="text-sm text-slate-400 italic">No audio clips uploaded.</p>
        )}
      </InfoCard>
    </div>
  );
}
