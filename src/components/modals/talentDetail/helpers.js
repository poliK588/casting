import { supabase } from '../../../services/supabaseClient';

// search_talents returns 'available' | 'partial' | 'busy'
export const AVAILABILITY = {
  available: { label: 'Available', cls: 'bg-emerald-50 text-emerald-700 border-emerald-200', dot: 'bg-emerald-500' },
  partial: { label: 'Partially Available', cls: 'bg-amber-50 text-amber-700 border-amber-200', dot: 'bg-amber-500' },
  busy: { label: 'Booked', cls: 'bg-red-50 text-red-600 border-red-200', dot: 'bg-red-500' },
};

export const VERIFICATION = {
  verified: { label: 'Verified', cls: 'bg-indigo-50 text-indigo-700 border-indigo-200', icon: 'checkCircle' },
  unverified: { label: 'Unverified', cls: 'bg-slate-100 text-slate-500 border-slate-200', icon: 'info' },
};

// ── Value helpers (never fabricate data) ──
export const isPresent = (v) =>
  v !== null && v !== undefined && !(typeof v === 'string' && v.trim() === '');

export const toFiniteNumber = (v) => {
  if (!isPresent(v)) return null;
  const n = Number(v);
  return Number.isFinite(n) ? n : null;
};

export const cleanText = (v) => (isPresent(v) ? String(v).trim() : null);

export const capitalize = (s) => (s ? s.charAt(0).toUpperCase() + s.slice(1) : s);

export function formatHeight(ft, inch) {
  const f = toFiniteNumber(ft);
  const i = toFiniteNumber(inch);
  if (f === null && i === null) return null;
  if (f === null) return `${i}"`;
  return i === null ? `${f}'` : `${f}'${i}"`;
}

export function formatInches(val) {
  const n = toFiniteNumber(val);
  return n !== null ? `${n}"` : null;
}

export function formatBoolean(val) {
  if (val === true) return 'Yes';
  if (val === false) return 'No';
  return null;
}

export function formatDisplayDate(val) {
  const raw = cleanText(val);
  if (!raw) return null;
  // Preserve YYYY-MM-DD dates without timezone shift
  if (/^\d{4}-\d{2}-\d{2}$/.test(raw)) {
    const [y, m, d] = raw.split('-').map(Number);
    const dt = new Date(y, m - 1, d);
    if (!Number.isNaN(dt.getTime())) {
      return dt.toLocaleDateString('en-US', { year: 'numeric', month: 'short', day: 'numeric' });
    }
  }
  const dt = new Date(raw);
  if (Number.isNaN(dt.getTime())) return raw;
  return dt.toLocaleDateString('en-US', { year: 'numeric', month: 'short', day: 'numeric' });
}

export function formatFileSize(bytes) {
  const n = toFiniteNumber(bytes);
  if (n === null || n < 0) return null;
  if (n < 1024) return `${n} B`;
  if (n < 1024 * 1024) return `${(n / 1024).toFixed(1)} KB`;
  return `${(n / (1024 * 1024)).toFixed(1)} MB`;
}

// first_name + last_name → talent.name (unless the 'Unknown' placeholder) → 'Unnamed Talent'
export function resolveName(talent) {
  const fromParts = [cleanText(talent.first_name), cleanText(talent.last_name)].filter(Boolean).join(' ');
  if (fromParts) return { text: fromParts, isFallback: false };
  const name = cleanText(talent.name);
  if (name && name !== 'Unknown') return { text: name, isFallback: false };
  return { text: 'Unnamed Talent', isFallback: true };
}

export function getInitials(text) {
  return text
    .split(/\s+/)
    .filter(Boolean)
    .slice(0, 2)
    .map((n) => n.charAt(0).toUpperCase())
    .join('');
}

// Collect real photo URLs without inventing or duplicating images
export function getPhotoUrls(talent) {
  const urls = [];
  const primary = cleanText(talent.image_url);
  if (primary) urls.push(primary);
  if (Array.isArray(talent.photos)) {
    for (const item of talent.photos) {
      const url = cleanText(typeof item === 'string' ? item : item?.url);
      if (url && !urls.includes(url)) urls.push(url);
    }
  }
  return urls;
}

// Resolve a public storage URL for talent-images (matches AuthContext.jsx)
export function resolvePublicImageUrl(mediaRow) {
  if (!mediaRow) return null;
  if (mediaRow.deleted_at) return null;
  if (mediaRow.status && mediaRow.status !== 'ready') return null;

  if (mediaRow.provider === 'supabase' && mediaRow.storage_path && mediaRow.bucket_id === 'talent-images') {
    const { data } = supabase.storage.from('talent-images').getPublicUrl(mediaRow.storage_path);
    return data?.publicUrl || cleanText(mediaRow.url);
  }
  return cleanText(mediaRow.url);
}

// Resolve runtime URL for any media item, respecting Storage RLS for private buckets
export async function resolveMediaItem(item) {
  if (!item) return null;

  if (item.provider === 'supabase' && item.storage_path && item.bucket_id) {
    if (item.bucket_id === 'talent-images') {
      const { data } = supabase.storage.from('talent-images').getPublicUrl(item.storage_path);
      const url = data?.publicUrl || cleanText(item.url);
      return { ...item, resolvedUrl: url, restricted: !url, accessError: url ? null : 'Image URL unavailable.' };
    }

    if (item.bucket_id === 'talent-videos' || item.bucket_id === 'talent-audio') {
      try {
        const { data, error } = await supabase.storage
          .from(item.bucket_id)
          .createSignedUrl(item.storage_path, 3600);
        if (error || !data?.signedUrl) {
          return {
            ...item,
            resolvedUrl: null,
            restricted: true,
            accessError: error?.message || 'Playback unavailable under current storage permissions.',
          };
        }
        return { ...item, resolvedUrl: data.signedUrl, restricted: false, accessError: null };
      } catch (err) {
        return {
          ...item,
          resolvedUrl: null,
          restricted: true,
          accessError: err?.message || 'Playback unavailable under current storage permissions.',
        };
      }
    }
  }

  const fallbackUrl = cleanText(item.url);
  return {
    ...item,
    resolvedUrl: fallbackUrl,
    restricted: !fallbackUrl,
    accessError: fallbackUrl ? null : 'Media URL unavailable.',
  };
}
