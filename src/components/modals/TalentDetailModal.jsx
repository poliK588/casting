import React, { useCallback, useContext, useEffect, useRef, useState } from 'react';
import { AppContext } from '../../context/AppContext';
import { useAuth } from '../../context/AuthContext';
import { useSearch } from '../../context/SearchContext';
import { supabase } from '../../services/supabaseClient';
import { setTalentVerificationStatus } from '../../services/talentService';
import {
  VERIFICATION_STATUSES,
  getKnownMissingEligibility,
} from '../../utils/talentVerification';
import VerificationConfirmDialog from '../admin/VerificationConfirmDialog';
import { SkillTag } from '../shared/UIHelpers';
import Icon from '../shared/Icon';
import {
  Badge,
  InfoCard,
  InfoRow,
  PhotoPreviewLightbox,
  TabError,
  TabLoading,
} from './talentDetail/primitives';
import {
  AVAILABILITY,
  VERIFICATION,
  capitalize,
  cleanText,
  formatHeight,
  formatInches,
  getInitials,
  getPhotoUrls,
  isPresent,
  resolveMediaItem,
  resolveName,
  toFiniteNumber,
} from './talentDetail/helpers';
import SkillsTab from './talentDetail/SkillsTab';
import MediaTab from './talentDetail/MediaTab';
import VehicleTab from './talentDetail/VehicleTab';
import AvailabilityTab from './talentDetail/AvailabilityTab';
import DetailsTab from './talentDetail/DetailsTab';

/**
 * TalentDetailModal — Read-only Admin talent viewer.
 *
 * Opened via AppContext.talentModal (set by the View buttons in TalentCard /
 * TalentGrid list rows). Reuses search_talents fields wherever available and
 * lazily loads tab-specific read-only data from Supabase on tab open.
 */

const FOCUSABLE_SELECTOR =
  'a[href]:not([tabindex="-1"]), button:not([disabled]):not([tabindex="-1"]), input:not([disabled]):not([tabindex="-1"]), select:not([disabled]):not([tabindex="-1"]), textarea:not([disabled]):not([tabindex="-1"]), [tabindex]:not([tabindex="-1"])';

const TABS = [
  { id: 'overview', label: 'Overview' },
  { id: 'measurements', label: 'Measurements' },
  { id: 'skills', label: 'Skills' },
  { id: 'media', label: 'Media' },
  { id: 'vehicle', label: 'Vehicle' },
  { id: 'availability', label: 'Availability' },
  { id: 'details', label: 'Details' },
];

const MAX_VISIBLE_THUMBS = 4;
const IDLE_STATE = { status: 'idle', data: null, error: null };

function PortraitGallery({ photos, altName, initials }) {
  const [activeIdx, setActiveIdx] = useState(0);
  const [failedUrls, setFailedUrls] = useState(() => new Set());

  const safeIdx = activeIdx < photos.length ? activeIdx : 0;
  const activeUrl = photos[safeIdx] || null;
  const showImage = Boolean(activeUrl) && !failedUrls.has(activeUrl);
  const hasMultiple = photos.length > 1;
  const visibleThumbs = hasMultiple ? photos.slice(0, MAX_VISIBLE_THUMBS) : [];
  const overflowCount = Math.max(0, photos.length - MAX_VISIBLE_THUMBS);

  const markFailed = (url) => {
    setFailedUrls((prev) => {
      if (prev.has(url)) return prev;
      const next = new Set(prev);
      next.add(url);
      return next;
    });
  };

  return (
    <div className="flex flex-col gap-2.5">
      {/* Fixed-ratio rounded portrait card — never stretches with right column */}
      <div className="relative w-full aspect-[3/4] rounded-2xl overflow-hidden bg-slate-100 border border-slate-200/80">
        {showImage ? (
          <img
            src={activeUrl}
            alt={altName ? `Headshot of ${altName}` : 'Talent headshot'}
            onError={() => markFailed(activeUrl)}
            className="w-full h-full object-cover object-top"
          />
        ) : (
          <div className="w-full h-full flex flex-col items-center justify-center gap-2 text-slate-400">
            {initials ? (
              <span className="text-5xl font-extrabold text-slate-300 tracking-tight" aria-hidden="true">
                {initials}
              </span>
            ) : (
              <Icon name="user" size={52} color="#cbd5e1" />
            )}
            <span className="text-[11px] font-semibold uppercase tracking-wider">No photo</span>
          </div>
        )}

        {hasMultiple && (
          <span className="absolute top-2.5 right-2.5 px-2 py-0.5 rounded-full bg-slate-900/65 text-white text-[11px] font-semibold backdrop-blur-sm">
            {safeIdx + 1} / {photos.length}
          </span>
        )}
      </div>

      {/* Thumbnail strip — rendered ONLY when real additional photos exist */}
      {hasMultiple && (
        <div className="grid grid-cols-5 gap-1.5">
          {visibleThumbs.map((url, idx) => (
            <button
              key={url}
              type="button"
              onClick={() => setActiveIdx(idx)}
              aria-label={`View photo ${idx + 1} of ${photos.length}`}
              aria-pressed={idx === safeIdx}
              className={`relative aspect-square rounded-lg overflow-hidden bg-slate-100 border-2 transition-colors focus:outline-none focus-visible:ring-2 focus-visible:ring-indigo-500 ${
                idx === safeIdx ? 'border-indigo-600' : 'border-transparent hover:border-slate-300'
              }`}
            >
              {!failedUrls.has(url) ? (
                <img
                  src={url}
                  alt=""
                  onError={() => markFailed(url)}
                  className="w-full h-full object-cover object-top"
                />
              ) : (
                <div className="w-full h-full flex items-center justify-center">
                  <Icon name="user" size={16} color="#cbd5e1" />
                </div>
              )}
            </button>
          ))}
          {overflowCount > 0 && (
            <div
              className="aspect-square rounded-lg bg-slate-200/80 text-slate-600 text-xs font-bold flex items-center justify-center"
              aria-label={`${overflowCount} more photos`}
            >
              +{overflowCount}
            </div>
          )}
        </div>
      )}
    </div>
  );
}

// ── Overview tab ──
function OverviewPanel({ talent, details }) {
  const { age, height, weight, gender, location, skills, verification } = details;

  return (
    <div className="space-y-4">
      <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
        <InfoCard id="talent-overview-key" icon="info" title="Key Details">
          <dl className="divide-y divide-slate-100">
            <InfoRow label="Age" value={age !== null ? `${age}` : null} />
            <InfoRow label="Gender" value={gender} />
            <InfoRow label="Location" value={location} />
            <InfoRow label="Union Status" value={cleanText(talent.union_status)} />
            <InfoRow label="Verification" value={verification?.label ?? null} />
          </dl>
        </InfoCard>

        <InfoCard id="talent-overview-physical" icon="user" title="Physical Appearance">
          <dl className="divide-y divide-slate-100">
            <InfoRow label="Height" value={height} />
            <InfoRow label="Weight" value={weight !== null ? `${weight} lbs` : null} />
            <InfoRow label="Hair Color" value={cleanText(talent.hair_color)} />
            <InfoRow label="Eye Color" value={cleanText(talent.eye_color)} />
          </dl>
        </InfoCard>
      </div>

      <InfoCard id="talent-overview-skills" icon="star" title="Skills">
        {skills.length > 0 ? (
          <ul className="flex flex-wrap gap-1.5">
            {skills.map((s) => (
              <li key={s}><SkillTag skill={s} /></li>
            ))}
          </ul>
        ) : (
          <p className="text-sm text-slate-400 italic">No skills listed</p>
        )}
      </InfoCard>
    </div>
  );
}

// ── Measurements tab ──
function MeasurementsPanel({ talent, height, weight, measurements, onRetry }) {
  const extra = measurements.data;
  const isLoading = measurements.status === 'loading';
  const hasError = measurements.status === 'error';

  return (
    <div className="space-y-4">
      <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
        <InfoCard id="talent-meas-physical" icon="user" title="Physical Appearance">
          <dl className="divide-y divide-slate-100">
            <InfoRow label="Height" value={height} />
            <InfoRow label="Weight" value={weight !== null ? `${weight} lbs` : null} />
            <InfoRow label="Hair Color" value={cleanText(talent.hair_color)} />
            <InfoRow label="Hair Length" value={cleanText(talent.hair_length)} />
            <InfoRow label="Eye Color" value={cleanText(talent.eye_color)} />
          </dl>
        </InfoCard>

        <InfoCard id="talent-meas-clothing" icon="ruler" title="Clothing Sizes">
          <dl className="divide-y divide-slate-100">
            <InfoRow label="Shirt Size" value={cleanText(talent.shirt_size)} />
            <InfoRow label="Pant Size" value={cleanText(talent.pant_size)} />
            <InfoRow label="Shoe Size" value={cleanText(talent.shoe_size)} />
            <InfoRow label="Hat Size" value={cleanText(talent.hat_size)} />
          </dl>
        </InfoCard>
      </div>

      <InfoCard id="talent-meas-additional" icon="ruler" title="Additional Measurements">
        {isLoading ? (
          <TabLoading label="Loading additional measurements…" />
        ) : hasError ? (
          <TabError message={measurements.error} onRetry={onRetry} />
        ) : (
          <dl className="grid grid-cols-1 sm:grid-cols-2 gap-x-8 divide-y sm:divide-y-0 divide-slate-100">
            <div className="divide-y divide-slate-100">
              <InfoRow label="Waist" value={formatInches(extra?.waist_size_in)} />
              <InfoRow label="Neck" value={formatInches(extra?.neck_size_in)} />
            </div>
            <div className="divide-y divide-slate-100">
              <InfoRow label="Sleeve" value={formatInches(extra?.sleeve_size_in)} />
              <InfoRow label="Inseam" value={formatInches(extra?.inseam_size_in)} />
            </div>
          </dl>
        )}
      </InfoCard>
    </div>
  );
}

// ── Dialog (mounted only while a talent is selected) ──
function TalentDetailDialog({ talent, onClose }) {
  const { shortlist, toggleShortlist, setTalentModal, showToast } = useContext(AppContext);
  const { profile: authProfile } = useAuth();
  const { refreshResults, state: searchState } = useSearch();
  const isAuthorizedAdmin = authProfile?.role === 'admin';

  const [activeTab, setActiveTab] = useState('overview');
  const [previewPhoto, setPreviewPhoto] = useState(null);
  const [confirmAction, setConfirmAction] = useState(null); // 'verified' | 'unverified' | null
  const [isVerifying, setIsVerifying] = useState(false);
  const [verifyError, setVerifyError] = useState(null);
  const isVerifyingRef = useRef(false);

  // Per-tab lazy fetch state (cached per talent instance; reset on talent change via key)
  const [measurements, setMeasurements] = useState(IDLE_STATE);
  const [skillsState, setSkillsState] = useState(IDLE_STATE);
  const [mediaState, setMediaState] = useState(IDLE_STATE);
  const [vehicleState, setVehicleState] = useState(IDLE_STATE);
  const [availabilityState, setAvailabilityState] = useState(IDLE_STATE);
  const [detailsState, setDetailsState] = useState(IDLE_STATE);

  // Availability month navigation + per-month cache
  const now = new Date();
  const [availYear, setAvailYear] = useState(now.getFullYear());
  const [availMonth, setAvailMonth] = useState(now.getMonth() + 1);
  const availCacheRef = useRef(new Map());

  const panelRef = useRef(null);
  const closeBtnRef = useRef(null);
  const backdropPressRef = useRef(false);
  const tabRefs = useRef({});

  const hasExistingSkills = Array.isArray(talent.skillNames);

  const handleSelectTab = useCallback((tabId) => {
    setActiveTab(tabId);
    if (!talent.id) return;

    if (tabId === 'measurements') {
      setMeasurements((prev) => (prev.status === 'idle' ? { status: 'loading', data: null, error: null } : prev));
    } else if (tabId === 'skills') {
      setSkillsState((prev) => (prev.status === 'idle' ? { status: 'loading', data: null, error: null } : prev));
    } else if (tabId === 'media') {
      setMediaState((prev) => (prev.status === 'idle' ? { status: 'loading', data: null, error: null } : prev));
    } else if (tabId === 'vehicle') {
      setVehicleState((prev) => (prev.status === 'idle' ? { status: 'loading', data: null, error: null } : prev));
    } else if (tabId === 'availability') {
      setAvailabilityState((prev) => (prev.status === 'idle' ? { status: 'loading', data: null, error: null } : prev));
    } else if (tabId === 'details') {
      setDetailsState((prev) => (prev.status === 'idle' ? { status: 'loading', data: null, error: null } : prev));
    }
  }, [talent.id]);

  const handleTabKeyDown = useCallback((e, currentId) => {
    const idx = TABS.findIndex((t) => t.id === currentId);
    if (idx === -1) return;

    let nextIdx = null;
    if (e.key === 'ArrowRight') nextIdx = (idx + 1) % TABS.length;
    else if (e.key === 'ArrowLeft') nextIdx = (idx - 1 + TABS.length) % TABS.length;
    else if (e.key === 'Home') nextIdx = 0;
    else if (e.key === 'End') nextIdx = TABS.length - 1;
    else return;

    e.preventDefault();
    const nextTab = TABS[nextIdx];
    handleSelectTab(nextTab.id);
    tabRefs.current[nextTab.id]?.focus();
  }, [handleSelectTab]);

  // Month change helper for Availability tab
  const navigateMonth = (delta) => {
    let nextMonth = availMonth + delta;
    let nextYear = availYear;
    if (nextMonth < 1) { nextMonth = 12; nextYear -= 1; }
    else if (nextMonth > 12) { nextMonth = 1; nextYear += 1; }

    setAvailYear(nextYear);
    setAvailMonth(nextMonth);

    const cacheKey = `${nextYear}-${String(nextMonth).padStart(2, '0')}`;
    const cached = availCacheRef.current.get(cacheKey);
    if (cached) {
      setAvailabilityState({ status: 'loaded', data: cached, error: null });
    } else if (talent.id) {
      setAvailabilityState({ status: 'loading', data: null, error: null });
    }
  };

  // ── 1. Measurements lazy fetch ──
  useEffect(() => {
    if (measurements.status !== 'loading' || !talent.id) return;
    const controller = new AbortController();
    let active = true;

    supabase
      .from('profiles')
      .select('waist_size_in, neck_size_in, sleeve_size_in, inseam_size_in')
      .eq('id', talent.id)
      .abortSignal(controller.signal)
      .maybeSingle()
      .then(({ data, error }) => {
        if (!active) return;
        if (error) {
          setMeasurements({ status: 'error', data: null, error: error.message || 'Failed to load additional measurements.' });
          return;
        }
        setMeasurements({ status: 'loaded', data: data || null, error: null });
      })
      .catch((err) => {
        if (!active || err?.name === 'AbortError') return;
        setMeasurements({ status: 'error', data: null, error: err?.message || 'Failed to load additional measurements.' });
      });

    return () => { active = false; controller.abort(); };
  }, [measurements.status, talent.id]);

  // ── 2. Skills & Experience lazy fetch ──
  useEffect(() => {
    if (skillsState.status !== 'loading' || !talent.id) return;
    const controller = new AbortController();
    let active = true;

    const profileReq = supabase
      .from('profiles')
      .select('recent_credit, description, experience_driving, experience_bartending, experience_serving')
      .eq('id', talent.id)
      .abortSignal(controller.signal)
      .maybeSingle();

    const langReq = supabase
      .from('user_languages')
      .select('language_id, languages(name)')
      .eq('user_id', talent.id)
      .abortSignal(controller.signal);

    const skillReq = hasExistingSkills
      ? Promise.resolve({ data: null, error: null })
      : supabase
          .from('user_skills')
          .select('skill_id, skills(name)')
          .eq('user_id', talent.id)
          .abortSignal(controller.signal);

    Promise.all([profileReq, langReq, skillReq])
      .then(([profileRes, langRes, skillRes]) => {
        if (!active) return;
        if (profileRes.error && langRes.error) {
          setSkillsState({ status: 'error', data: null, error: profileRes.error.message || 'Failed to load skills and experience.' });
          return;
        }
        const languages = (langRes.data || [])
          .map((row) => cleanText(row?.languages?.name))
          .filter(Boolean);
        const fetchedSkills = (skillRes.data || [])
          .map((row) => cleanText(row?.skills?.name))
          .filter(Boolean);

        setSkillsState({
          status: profileRes.error ? 'error' : 'loaded',
          data: {
            profile: profileRes.data || null,
            languages,
            languagesError: langRes.error ? (langRes.error.message || 'Failed to load languages.') : null,
            skills: fetchedSkills,
          },
          error: profileRes.error ? (profileRes.error.message || 'Failed to load experience details.') : null,
        });
      })
      .catch((err) => {
        if (!active || err?.name === 'AbortError') return;
        setSkillsState({ status: 'error', data: null, error: err?.message || 'Failed to load skills and experience.' });
      });

    return () => { active = false; controller.abort(); };
  }, [skillsState.status, talent.id, hasExistingSkills]);

  // ── 3. Media lazy fetch (strictly media_context = 'profile', ready, non-deleted) ──
  useEffect(() => {
    if (mediaState.status !== 'loading' || !talent.id) return;
    const controller = new AbortController();
    let active = true;

    supabase
      .from('media')
      .select('id, type, url, storage_path, bucket_id, provider, status, media_context, is_primary, display_order, original_filename, mime_type, file_size_bytes')
      .eq('profile_id', talent.id)
      .eq('media_context', 'profile')
      .eq('status', 'ready')
      .is('deleted_at', null)
      .order('is_primary', { ascending: false })
      .order('display_order', { ascending: true })
      .abortSignal(controller.signal)
      .then(async ({ data, error }) => {
        if (!active) return;
        if (error) {
          setMediaState({ status: 'error', data: null, error: error.message || 'Failed to load profile media.' });
          return;
        }
        const resolved = await Promise.all((data || []).map(resolveMediaItem));
        if (!active) return;
        setMediaState({ status: 'loaded', data: resolved.filter(Boolean), error: null });
      })
      .catch((err) => {
        if (!active || err?.name === 'AbortError') return;
        setMediaState({ status: 'error', data: null, error: err?.message || 'Failed to load profile media.' });
      });

    return () => { active = false; controller.abort(); };
  }, [mediaState.status, talent.id]);

  // ── 4. Vehicles lazy fetch (talent_vehicles + linked vehicle photo only) ──
  useEffect(() => {
    if (vehicleState.status !== 'loading' || !talent.id) return;
    const controller = new AbortController();
    let active = true;

    supabase
      .from('talent_vehicles')
      .select('id, make, model, year, color, photo_media_id, photo:media!talent_vehicles_photo_media_id_fkey(id, url, storage_path, bucket_id, provider, status, deleted_at)')
      .eq('profile_id', talent.id)
      .order('created_at', { ascending: true })
      .abortSignal(controller.signal)
      .then(({ data, error }) => {
        if (!active) return;
        if (error) {
          setVehicleState({ status: 'error', data: null, error: error.message || 'Failed to load vehicles.' });
          return;
        }
        setVehicleState({ status: 'loaded', data: data || [], error: null });
      })
      .catch((err) => {
        if (!active || err?.name === 'AbortError') return;
        setVehicleState({ status: 'error', data: null, error: err?.message || 'Failed to load vehicles.' });
      });

    return () => { active = false; controller.abort(); };
  }, [vehicleState.status, talent.id]);

  // ── 5. Availability lazy fetch + honest RLS restriction detection ──
  useEffect(() => {
    if (availabilityState.status !== 'loading' || !talent.id) return;
    const controller = new AbortController();
    let active = true;

    const paddedMonth = String(availMonth).padStart(2, '0');
    const lastDay = new Date(availYear, availMonth, 0).getDate();
    const startDate = `${availYear}-${paddedMonth}-01`;
    const endDate = `${availYear}-${paddedMonth}-${String(lastDay).padStart(2, '0')}`;
    const cacheKey = `${availYear}-${paddedMonth}`;

    const knownNonFree =
      (toFiniteNumber(talent.busy_days) || 0) > 0 ||
      (toFiniteNumber(talent.partial_days) || 0) > 0 ||
      talent.status === 'busy' ||
      talent.status === 'partial';

    supabase
      .from('talent_availability')
      .select('date, status')
      .eq('talent_id', talent.id)
      .gte('date', startDate)
      .lte('date', endDate)
      .abortSignal(controller.signal)
      .then(async ({ data, error }) => {
        if (!active) return;
        if (error) {
          setAvailabilityState({ status: 'error', data: null, error: error.message || 'Failed to load availability.' });
          return;
        }

        const rows = data || [];
        // If search_talents confirmed non-free days exist, verify whether direct RLS blocks all rows
        if (rows.length === 0 && knownNonFree) {
          const checkRes = await supabase
            .from('talent_availability')
            .select('date')
            .eq('talent_id', talent.id)
            .limit(1)
            .abortSignal(controller.signal);
          if (!active) return;
          if (!checkRes.error && (checkRes.data || []).length === 0) {
            setAvailabilityState({
              status: 'restricted',
              data: null,
              error: 'Day-by-day availability is restricted under current database RLS permissions. The search-window summary above remains accurate.',
            });
            return;
          }
        }

        const map = {};
        rows.forEach((row) => { map[row.date] = row.status; });
        const payload = { map, unverifiedRls: rows.length === 0 && !knownNonFree };
        availCacheRef.current.set(cacheKey, payload);
        setAvailabilityState({ status: 'loaded', data: payload, error: null });
      })
      .catch((err) => {
        if (!active || err?.name === 'AbortError') return;
        setAvailabilityState({ status: 'error', data: null, error: err?.message || 'Failed to load availability.' });
      });

    return () => { active = false; controller.abort(); };
  }, [availabilityState.status, talent.id, talent.busy_days, talent.partial_days, talent.status, availYear, availMonth]);

  // ── 6. Details lazy fetch (never requests private fields unless confirmed Admin) ──
  useEffect(() => {
    if (detailsState.status !== 'loading' || !talent.id) return;
    const controller = new AbortController();
    let active = true;

    const profileCols = isAuthorizedAdmin
      ? 'age_range, agent_name, physical_disability, union_number, birth_date, contact_email, contact_phone, auth_id'
      : 'age_range, agent_name, physical_disability';

    const profileReq = supabase
      .from('profiles')
      .select(profileCols)
      .eq('id', talent.id)
      .abortSignal(controller.signal)
      .maybeSingle();

    const ethReq = supabase
      .from('user_ethnicities')
      .select('ethnicity_id, ethnicities(name)')
      .eq('user_id', talent.id)
      .abortSignal(controller.signal);

    Promise.all([profileReq, ethReq])
      .then(async ([profileRes, ethRes]) => {
        if (!active) return;
        if (profileRes.error) {
          setDetailsState({ status: 'error', data: null, error: profileRes.error.message || 'Failed to load profile details.' });
          return;
        }

        const profileData = profileRes.data || null;
        const ethnicities = (ethRes.data || [])
          .map((row) => cleanText(row?.ethnicities?.name))
          .filter(Boolean);

        let privateInfo = null;
        let privateInfoStatus = 'not_requested';
        let privateInfoError = null;

        if (isAuthorizedAdmin && profileData?.auth_id) {
          const privRes = await supabase
            .from('profile_private_info')
            .select('phone, street_address, unit_number, postal_code')
            .eq('auth_id', profileData.auth_id)
            .abortSignal(controller.signal)
            .maybeSingle();
          if (!active) return;

          if (privRes.error) {
            privateInfoStatus = 'error';
            privateInfoError = privRes.error.message || 'Private contact record is restricted.';
          } else {
            privateInfo = privRes.data || null;
            privateInfoStatus = privateInfo ? 'loaded' : 'restricted_or_empty';
          }
        }

        setDetailsState({
          status: 'loaded',
          data: {
            profile: profileData,
            ethnicities,
            privateInfo,
            privateInfoStatus,
            privateInfoError,
          },
          error: null,
        });
      })
      .catch((err) => {
        if (!active || err?.name === 'AbortError') return;
        setDetailsState({ status: 'error', data: null, error: err?.message || 'Failed to load profile details.' });
      });

    return () => { active = false; controller.abort(); };
  }, [detailsState.status, talent.id, isAuthorizedAdmin]);

  // Initial focus, body scroll lock, and focus restore on close
  useEffect(() => {
    const previouslyFocused = document.activeElement;
    const prevOverflow = document.body.style.overflow;
    document.body.style.overflow = 'hidden';
    closeBtnRef.current?.focus();

    return () => {
      document.body.style.overflow = prevOverflow;
      if (previouslyFocused && typeof previouslyFocused.focus === 'function' && document.contains(previouslyFocused)) {
        previouslyFocused.focus();
      }
    };
  }, []);

  // Escape to close (lightbox first, then modal) + Tab focus trap
  useEffect(() => {
    const onKeyDown = (e) => {
      if (e.key === 'Escape') {
        e.stopPropagation();
        if (confirmAction) {
          if (!isVerifyingRef.current) setConfirmAction(null);
        } else if (previewPhoto) {
          setPreviewPhoto(null);
        } else {
          onClose();
        }
        return;
      }
      if (e.key !== 'Tab' || !panelRef.current) return;

      if (confirmAction) {
        // Let the confirmation dialog manage its own Tab focus.
        return;
      }

      if (previewPhoto) {
        // Keep focus within the lightbox close button while photo preview is open
        e.preventDefault();
        return;
      }

      const nodes = Array.from(panelRef.current.querySelectorAll(FOCUSABLE_SELECTOR));
      if (nodes.length === 0) {
        e.preventDefault();
        return;
      }
      const first = nodes[0];
      const last = nodes[nodes.length - 1];
      const active = document.activeElement;
      const outside = !panelRef.current.contains(active);

      if (e.shiftKey && (active === first || outside)) {
        e.preventDefault();
        last.focus();
      } else if (!e.shiftKey && (active === last || outside)) {
        e.preventDefault();
        first.focus();
      }
    };
    document.addEventListener('keydown', onKeyDown);
    return () => document.removeEventListener('keydown', onKeyDown);
  }, [onClose, previewPhoto, confirmAction]);

  // ── Derived display values ──
  const name = resolveName(talent);
  const initials = name.isFallback ? '' : getInitials(name.text);
  const photos = getPhotoUrls(talent);

  const age = toFiniteNumber(talent.age);
  const weight = toFiniteNumber(talent.weight_lbs);
  const height = formatHeight(talent.height_ft, talent.height_in);
  const gender = cleanText(talent.gender);
  const location = [cleanText(talent.city), cleanText(talent.province)].filter(Boolean).join(', ') || null;
  const skills = Array.isArray(talent.skillNames) ? talent.skillNames.filter(isPresent) : [];

  const availability = AVAILABILITY[talent.status] || null;
  const verificationKey = cleanText(talent.verification_status);
  const verification = verificationKey
    ? (VERIFICATION[verificationKey] || { label: capitalize(verificationKey), cls: 'bg-slate-100 text-slate-500 border-slate-200', icon: 'info' })
    : null;
  const union = cleanText(talent.union_status);

  const summaryItems = [
    gender,
    age !== null ? `Age ${age}` : null,
    height,
    weight !== null ? `${weight} lbs` : null,
  ].filter(Boolean);

  const inShortlist = shortlist.has(talent.id);
  const isVerified = verificationKey === VERIFICATION_STATUSES.VERIFIED;
  const knownEligibility = isVerified
    ? { knownIncomplete: false, missingLabels: [], reason: null }
    : getKnownMissingEligibility(talent, {
        detailsData: detailsState.status === 'loaded' ? detailsState.data : null,
        mediaData: mediaState.status === 'loaded' ? mediaState.data : undefined,
        searchEligibilityFilter: searchState?.eligibility ?? null,
      });

  const handleConfirmVerification = async () => {
    if (!confirmAction || isVerifyingRef.current || !talent?.id) return;
    const targetStatus = confirmAction;
    isVerifyingRef.current = true;
    setIsVerifying(true);
    setVerifyError(null);

    try {
      const result = await setTalentVerificationStatus(talent.id, targetStatus);
      setConfirmAction(null);

      // Update currently open modal immediately.
      setTalentModal((prev) =>
        prev && prev.id === talent.id
          ? { ...prev, verification_status: result.verification_status }
          : prev
      );

      // Refresh search results; never confuse a refresh error with verification failure.
      let refreshFailed = false;
      try {
        const refreshed = await refreshResults();
        if (refreshed === false) refreshFailed = true;
      } catch {
        refreshFailed = true;
      }

      const verb = result.verification_status === VERIFICATION_STATUSES.VERIFIED ? 'verified' : 'unverified';
      if (refreshFailed) {
        showToast?.(
          `Talent marked as ${verb}, but search results could not be refreshed. Please refresh manually.`,
          'warning'
        );
      } else if (result.changed) {
        showToast?.(
          result.verification_status === VERIFICATION_STATUSES.VERIFIED
            ? 'Talent verified successfully.'
            : 'Talent verification revoked.',
          'success'
        );
      } else {
        showToast?.(`Talent is already ${verb}.`, 'success');
      }
    } catch (err) {
      setConfirmAction(null);
      const message = err?.message || 'Unable to update verification status.';
      setVerifyError(message);
      showToast?.(message, 'error');
    } finally {
      isVerifyingRef.current = false;
      setIsVerifying(false);
    }
  };

  // Close only when a click both starts and ends on the backdrop
  const handleBackdropMouseDown = (e) => {
    backdropPressRef.current = e.target === e.currentTarget;
  };
  const handleBackdropClick = (e) => {
    if (backdropPressRef.current && e.target === e.currentTarget) onClose();
    backdropPressRef.current = false;
  };

  return (
    <div
      className="fixed inset-0 z-[60] flex items-center justify-center bg-navy-900/60 backdrop-blur-sm p-4 sm:p-6"
      onMouseDown={handleBackdropMouseDown}
      onClick={handleBackdropClick}
    >
      <div
        ref={panelRef}
        role="dialog"
        aria-modal="true"
        aria-labelledby="talent-detail-title"
        className="bg-white rounded-2xl shadow-2xl w-full max-w-5xl max-h-[90vh] flex flex-col overflow-hidden"
      >
        {/* ── Top modal bar ── */}
        <div className="flex items-center justify-between px-6 py-4 border-b border-slate-100 flex-shrink-0">
          <span className="text-base font-extrabold text-slate-900 tracking-tight">Talent Profile</span>
          <button
            ref={closeBtnRef}
            type="button"
            onClick={onClose}
            aria-label="Close talent details"
            className="w-8 h-8 flex items-center justify-center rounded-lg text-slate-400 hover:bg-slate-100 hover:text-slate-700 transition-colors focus:outline-none focus-visible:ring-2 focus-visible:ring-indigo-500"
          >
            <Icon name="close" size={18} color="currentColor" />
          </button>
        </div>

        {/* ── Main two-column body ── */}
        <div className="flex-1 min-h-0 flex flex-col md:flex-row gap-6 p-6 overflow-y-auto md:overflow-hidden">
          {/* ── Left column: fixed-ratio portrait card + actions ── */}
          <div className="w-full max-w-[280px] mx-auto md:mx-0 md:w-[272px] lg:w-[290px] flex-shrink-0 flex flex-col gap-3">
            <PortraitGallery
              photos={photos}
              altName={name.isFallback ? '' : name.text}
              initials={initials}
            />

            {/* Working action buttons below portrait gallery */}
            <button
              type="button"
              onClick={() => toggleShortlist(talent.id)}
              aria-pressed={inShortlist}
              className={`w-full h-10 px-4 flex items-center justify-center gap-2 rounded-xl text-sm font-bold border transition-colors focus:outline-none focus-visible:ring-2 focus-visible:ring-indigo-500 ${
                inShortlist
                  ? 'bg-amber-50 text-amber-700 border-amber-200 hover:bg-amber-100'
                  : 'bg-indigo-600 text-white border-indigo-600 hover:bg-indigo-700'
              }`}
            >
              <Icon name="starFill" size={15} color="currentColor" />
              {inShortlist ? 'Shortlisted' : 'Shortlist'}
            </button>

            {isAuthorizedAdmin && (
              <div className="flex flex-col gap-1.5">
                {isVerified ? (
                  <button
                    type="button"
                    onClick={() => {
                      setVerifyError(null);
                      setConfirmAction(VERIFICATION_STATUSES.UNVERIFIED);
                    }}
                    disabled={isVerifying}
                    className="w-full h-9 px-3.5 flex items-center justify-center gap-2 rounded-xl text-xs font-bold border border-amber-200 bg-amber-50/70 text-amber-800 hover:bg-amber-100 transition-colors disabled:opacity-50 disabled:cursor-not-allowed focus:outline-none focus-visible:ring-2 focus-visible:ring-amber-500"
                  >
                    {isVerifying ? (
                      <svg className="animate-spin h-3.5 w-3.5" fill="none" viewBox="0 0 24 24" aria-hidden="true">
                        <circle className="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" strokeWidth="4" />
                        <path className="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8V0C5.373 0 0 5.373 0 12h4z" />
                      </svg>
                    ) : (
                      <Icon name="shield" size={14} color="currentColor" />
                    )}
                    {isVerifying ? 'Revoking…' : 'Revoke Verification'}
                  </button>
                ) : (
                  <button
                    type="button"
                    onClick={() => {
                      setVerifyError(null);
                      setConfirmAction(VERIFICATION_STATUSES.VERIFIED);
                    }}
                    disabled={isVerifying || knownEligibility.knownIncomplete}
                    title={knownEligibility.reason || 'Verify this talent profile'}
                    className="w-full h-9 px-3.5 flex items-center justify-center gap-2 rounded-xl text-xs font-bold border border-indigo-200 bg-indigo-50 text-indigo-700 hover:bg-indigo-100 transition-colors disabled:opacity-50 disabled:cursor-not-allowed focus:outline-none focus-visible:ring-2 focus-visible:ring-indigo-500"
                  >
                    {isVerifying ? (
                      <svg className="animate-spin h-3.5 w-3.5" fill="none" viewBox="0 0 24 24" aria-hidden="true">
                        <circle className="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" strokeWidth="4" />
                        <path className="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8V0C5.373 0 0 5.373 0 12h4z" />
                      </svg>
                    ) : (
                      <Icon name="shield" size={14} color="currentColor" />
                    )}
                    {isVerifying ? 'Verifying…' : 'Verify Talent'}
                  </button>
                )}

                {!isVerified && knownEligibility.knownIncomplete && knownEligibility.reason && (
                  <p className="text-[11px] text-slate-500 leading-snug px-1">
                    {knownEligibility.reason}
                  </p>
                )}

                {verifyError && (
                  <p
                    role="alert"
                    className="text-[11px] font-medium text-red-700 bg-red-50 border border-red-200 rounded-lg px-2.5 py-1.5 leading-snug"
                  >
                    {verifyError}
                  </p>
                )}
              </div>
            )}
          </div>

          {/* ── Right column: header + tabs + independently scrollable details ── */}
          <div className="flex-1 min-w-0 min-h-0 flex flex-col">
            {/* Talent identity header */}
            <div className="flex-shrink-0 pb-4">
              <div className="flex flex-wrap items-center gap-2.5">
                <h2
                  id="talent-detail-title"
                  className={`text-2xl font-extrabold tracking-tight leading-tight ${
                    name.isFallback ? 'text-slate-400 italic' : 'text-slate-900'
                  }`}
                >
                  {name.text}
                </h2>
                {verification && (
                  <Badge cls={verification.cls} icon={verification.icon}>
                    {verification.label}
                  </Badge>
                )}
              </div>

              {(location || union || availability) && (
                <div className="mt-2 flex flex-wrap items-center gap-2 text-xs text-slate-600">
                  {location && (
                    <span className="inline-flex items-center gap-1 font-medium text-slate-600 mr-1">
                      <Icon name="pin" size={13} color="#64748b" />
                      {location}
                    </span>
                  )}
                  {union && (
                    <Badge cls="bg-slate-50 text-slate-700 border-slate-200" icon="shield">
                      {union}
                    </Badge>
                  )}
                  {availability && (
                    <Badge cls={availability.cls} dot={availability.dot} title="Based on the dates in the current search">
                      {availability.label}
                    </Badge>
                  )}
                </div>
              )}

              {summaryItems.length > 0 && (
                <p className="mt-2.5 text-[13px] font-semibold text-slate-700">
                  {summaryItems.join('  •  ')}
                </p>
              )}
            </div>

            {/* Pill tabs */}
            <div
              role="tablist"
              aria-label="Talent profile sections"
              className="flex flex-wrap gap-1.5 pb-4 flex-shrink-0"
            >
              {TABS.map((tab) => {
                const isSelected = activeTab === tab.id;
                return (
                  <button
                    key={tab.id}
                    ref={(el) => { tabRefs.current[tab.id] = el; }}
                    type="button"
                    role="tab"
                    id={`talent-tab-${tab.id}`}
                    aria-selected={isSelected}
                    aria-controls={`talent-tabpanel-${tab.id}`}
                    tabIndex={isSelected ? 0 : -1}
                    onClick={() => handleSelectTab(tab.id)}
                    onKeyDown={(e) => handleTabKeyDown(e, tab.id)}
                    className={`px-3.5 py-1.5 rounded-lg text-xs transition-colors focus:outline-none focus-visible:ring-2 focus-visible:ring-indigo-500 ${
                      isSelected
                        ? 'font-semibold bg-indigo-600 text-white shadow-xs'
                        : 'font-medium bg-slate-100 text-slate-600 hover:bg-slate-200/80 hover:text-slate-900 cursor-pointer'
                    }`}
                  >
                    {tab.label}
                  </button>
                );
              })}
            </div>

            {/* Independently scrollable tab content */}
            <div
              role="tabpanel"
              id={`talent-tabpanel-${activeTab}`}
              aria-labelledby={`talent-tab-${activeTab}`}
              className="flex-1 md:min-h-0 md:overflow-y-auto md:pr-1"
            >
              {activeTab === 'overview' && (
                <OverviewPanel
                  talent={talent}
                  details={{ age, height, weight, gender, location, skills, verification }}
                />
              )}
              {activeTab === 'measurements' && (
                <MeasurementsPanel
                  talent={talent}
                  height={height}
                  weight={weight}
                  measurements={measurements}
                  onRetry={() => talent.id && setMeasurements({ status: 'loading', data: null, error: null })}
                />
              )}
              {activeTab === 'skills' && (
                <SkillsTab
                  existingSkills={skills}
                  state={skillsState}
                  onRetry={() => talent.id && setSkillsState({ status: 'loading', data: null, error: null })}
                />
              )}
              {activeTab === 'media' && (
                <MediaTab
                  state={mediaState}
                  onRetry={() => talent.id && setMediaState({ status: 'loading', data: null, error: null })}
                  onPreviewPhoto={setPreviewPhoto}
                />
              )}
              {activeTab === 'vehicle' && (
                <VehicleTab
                  state={vehicleState}
                  onRetry={() => talent.id && setVehicleState({ status: 'loading', data: null, error: null })}
                  onPreviewPhoto={setPreviewPhoto}
                />
              )}
              {activeTab === 'availability' && (
                <AvailabilityTab
                  talent={talent}
                  year={availYear}
                  month={availMonth}
                  state={availabilityState}
                  onPrevMonth={() => navigateMonth(-1)}
                  onNextMonth={() => navigateMonth(1)}
                  onRetry={() => talent.id && setAvailabilityState({ status: 'loading', data: null, error: null })}
                />
              )}
              {activeTab === 'details' && (
                <DetailsTab
                  talent={talent}
                  isAuthorizedAdmin={isAuthorizedAdmin}
                  state={detailsState}
                  onRetry={() => talent.id && setDetailsState({ status: 'loading', data: null, error: null })}
                />
              )}
            </div>
          </div>
        </div>
      </div>

      {/* Full-size photo preview lightbox (reused by Media and Vehicle tabs) */}
      <PhotoPreviewLightbox photo={previewPhoto} onClose={() => setPreviewPhoto(null)} />

      {/* Individual verification / revocation confirmation dialog */}
      <VerificationConfirmDialog
        open={Boolean(confirmAction)}
        title={
          confirmAction === VERIFICATION_STATUSES.VERIFIED
            ? 'Verify Talent'
            : 'Revoke Verification'
        }
        message={
          confirmAction === VERIFICATION_STATUSES.VERIFIED
            ? `Mark ${name.text} as a verified talent?`
            : `Revoke verification for ${name.text}? Their profile will return to unverified status.`
        }
        confirmLabel={
          confirmAction === VERIFICATION_STATUSES.VERIFIED
            ? (isVerifying ? 'Verifying…' : 'Verify Talent')
            : (isVerifying ? 'Revoking…' : 'Revoke Verification')
        }
        confirmTone={confirmAction === VERIFICATION_STATUSES.UNVERIFIED ? 'danger' : 'primary'}
        busy={isVerifying}
        onConfirm={handleConfirmVerification}
        onCancel={() => {
          if (!isVerifyingRef.current) setConfirmAction(null);
        }}
      />
    </div>
  );
}

export default function TalentDetailModal() {
  const { talentModal, setTalentModal } = useContext(AppContext);
  const handleClose = useCallback(() => setTalentModal(null), [setTalentModal]);

  if (!talentModal) return null;

  // key resets all tab/fetch/photo state whenever a different talent is opened
  return <TalentDetailDialog key={talentModal.id} talent={talentModal} onClose={handleClose} />;
}
