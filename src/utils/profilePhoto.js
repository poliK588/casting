// Helpers for automatic primary profile-photo selection (CH-009.6.1.1).
//
// "Valid profile image" = image / profile context / ready / not soft-deleted /
// owned by the profile. This is deliberately independent of gallery size, so
// videos, audio and vehicle photos never influence the decision.

export const isValidProfileImage = (item, profileId) =>
  !!item &&
  item.type === 'image' &&
  item.media_context === 'profile' &&
  item.status === 'ready' &&
  !item.deleted_at &&
  (!profileId || item.profile_id === profileId);

// Authoritative check against the database (not frontend state). Falls back to
// the already-loaded gallery only if the query itself fails.
export async function hasValidProfileImage(supabase, profileId, fallbackItems = []) {
  try {
    const { count, error } = await supabase
      .from('media')
      .select('id', { count: 'exact', head: true })
      .eq('profile_id', profileId)
      .eq('media_context', 'profile')
      .eq('type', 'image')
      .eq('status', 'ready')
      .is('deleted_at', null);
    if (error) throw error;
    return (count ?? 0) > 0;
  } catch (err) {
    console.warn('Primary photo check fell back to loaded gallery:', err?.message || err);
    return (fallbackItems || []).some((m) => isValidProfileImage(m, profileId));
  }
}

// Single-winner claim shared by every upload in one batch. JS is single-threaded,
// so tryClaim() is atomic across concurrently running uploads.
export function createPrimaryPhotoClaim(alreadyHasValidImage) {
  let claimed = !!alreadyHasValidImage;
  return {
    tryClaim() {
      if (claimed) return false;
      claimed = true;
      return true;
    },
    // Called only by the winner when promotion failed, so the next
    // successfully uploaded image can take over.
    release() {
      claimed = false;
    },
  };
}

// Marks an already-inserted image as primary and syncs profiles.image_url.
// If the profile sync fails, the media flag is reverted so the two stay consistent.
export async function promoteToPrimaryProfilePhoto(supabase, { profileId, mediaId, url }) {
  const { error: mediaErr } = await supabase
    .from('media')
    .update({ is_primary: true })
    .eq('id', mediaId)
    .eq('profile_id', profileId);
  if (mediaErr) return { ok: false, error: mediaErr };

  const { error: profileErr } = await supabase
    .from('profiles')
    .update({ image_url: url })
    .eq('id', profileId);
  if (profileErr) {
    await supabase.from('media').update({ is_primary: false }).eq('id', mediaId).eq('profile_id', profileId);
    return { ok: false, error: profileErr };
  }
  return { ok: true };
}
