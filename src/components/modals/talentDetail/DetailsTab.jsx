import React from 'react';
import Icon from '../../shared/Icon';
import { InfoCard, InfoRow, TabError, TabLoading } from './primitives';
import { cleanText, formatBoolean, formatDisplayDate } from './helpers';

function formatDisability(val) {
  if (typeof val === 'boolean') return formatBoolean(val);
  return cleanText(val);
}

export default function DetailsTab({ talent, isAuthorizedAdmin, state, onRetry }) {
  const isLoading = state.status === 'loading';
  const hasError = state.status === 'error';
  const data = state.data;
  const profile = data?.profile || null;
  const ethnicities = data?.ethnicities || [];
  const privateInfo = data?.privateInfo || null;
  const privateInfoStatus = data?.privateInfoStatus || 'not_requested';

  return (
    <div className="space-y-4">
      {hasError ? (
        <InfoCard id="talent-details-error" icon="info" title="Additional Details">
          <TabError message={state.error} onRetry={onRetry} />
        </InfoCard>
      ) : (
        <>
          <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
            <InfoCard id="talent-details-profile" icon="info" title="Additional Profile Info">
              {isLoading ? (
                <TabLoading label="Loading profile details…" />
              ) : (
                <dl className="divide-y divide-slate-100">
                  <InfoRow label="Age Range" value={cleanText(profile?.age_range)} />
                  <InfoRow
                    label="Ethnicity"
                    value={ethnicities.length > 0 ? ethnicities.join(', ') : null}
                  />
                  <InfoRow
                    label="Physical Disability"
                    value={formatDisability(profile?.physical_disability)}
                  />
                  <InfoRow label="Profile Created" value={formatDisplayDate(talent.created_at)} />
                  <InfoRow label="Last Updated" value={formatDisplayDate(talent.updated_at)} />
                </dl>
              )}
            </InfoCard>

            <InfoCard id="talent-details-rep" icon="shield" title="Representation">
              {isLoading ? (
                <TabLoading label="Loading representation…" />
              ) : (
                <dl className="divide-y divide-slate-100">
                  <InfoRow label="Agent / Agency" value={cleanText(profile?.agent_name)} />
                  <InfoRow label="Union Status" value={cleanText(talent.union_status)} />
                  {isAuthorizedAdmin && (
                    <InfoRow label="Union Number" value={cleanText(profile?.union_number)} />
                  )}
                </dl>
              )}
            </InfoCard>
          </div>

          {/* Clearly separated private contact & residential section */}
          <InfoCard
            id="talent-details-private"
            icon="lock"
            title="Private Information"
            rightSlot={
              <span className="inline-flex items-center gap-1 text-[10px] font-bold uppercase tracking-wider text-slate-500 bg-slate-100 border border-slate-200 px-2 py-0.5 rounded-full">
                <Icon name="lock" size={10} color="currentColor" />
                Admin Only
              </span>
            }
          >
            {!isAuthorizedAdmin ? (
              <div className="flex items-start gap-2.5 rounded-lg border border-slate-200 bg-slate-50 px-3 py-2.5 text-xs text-slate-600">
                <Icon name="lock" size={14} color="#64748b" className="mt-0.5 flex-shrink-0" />
                <span>Private contact and residential details require verified Admin authorization.</span>
              </div>
            ) : isLoading ? (
              <TabLoading label="Checking authorized private details…" />
            ) : (
              <div className="space-y-4">
                <dl className="divide-y divide-slate-100">
                  <InfoRow label="Date of Birth" value={formatDisplayDate(profile?.birth_date)} />
                  <InfoRow label="Contact Email" value={cleanText(profile?.contact_email)} />
                  <InfoRow label="Contact Phone" value={cleanText(profile?.contact_phone)} />
                </dl>

                <div className="border-t border-slate-100 pt-3">
                  <p className="text-[11px] font-bold uppercase tracking-wider text-slate-400 mb-2">
                    Private Contact &amp; Address Record
                  </p>
                  {privateInfoStatus === 'loaded' && privateInfo ? (
                    <dl className="divide-y divide-slate-100">
                      <InfoRow label="Private Phone" value={cleanText(privateInfo.phone)} />
                      <InfoRow label="Street Address" value={cleanText(privateInfo.street_address)} />
                      <InfoRow label="Unit Number" value={cleanText(privateInfo.unit_number)} />
                      <InfoRow label="Postal Code" value={cleanText(privateInfo.postal_code)} />
                    </dl>
                  ) : (
                    <div className="flex items-start gap-2.5 rounded-lg border border-amber-200/80 bg-amber-50/70 px-3 py-2.5 text-xs text-amber-800">
                      <Icon name="lock" size={14} color="currentColor" className="mt-0.5 flex-shrink-0" />
                      <span>
                        {privateInfoStatus === 'error'
                          ? (data?.privateInfoError || 'Private address record could not be read under current permissions.')
                          : 'Private phone and residential address are not accessible under current RLS permissions (or have not been submitted).'}
                      </span>
                    </div>
                  )}
                </div>
              </div>
            )}
          </InfoCard>
        </>
      )}
    </div>
  );
}
