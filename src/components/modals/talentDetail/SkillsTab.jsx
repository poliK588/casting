import React from 'react';
import { SkillTag } from '../../shared/UIHelpers';
import { InfoCard, InfoRow, NotProvided, TabError, TabLoading } from './primitives';
import { cleanText, formatBoolean } from './helpers';

export default function SkillsTab({ existingSkills, state, onRetry }) {
  const isLoading = state.status === 'loading';
  const hasError = state.status === 'error';
  const data = state.data;

  const skills = existingSkills.length > 0 ? existingSkills : (data?.skills || []);
  const languages = data?.languages || [];
  const profile = data?.profile || null;

  return (
    <div className="space-y-4">
      <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
        <InfoCard id="talent-skills-list" icon="star" title="Skills">
          {skills.length > 0 ? (
            <ul className="flex flex-wrap gap-1.5">
              {skills.map((s) => (
                <li key={s}><SkillTag skill={s} /></li>
              ))}
            </ul>
          ) : isLoading ? (
            <TabLoading label="Loading skills…" />
          ) : (
            <p className="text-sm text-slate-400 italic">No skills listed</p>
          )}
        </InfoCard>

        <InfoCard id="talent-skills-languages" icon="info" title="Languages">
          {isLoading ? (
            <TabLoading label="Loading languages…" />
          ) : data?.languagesError ? (
            <TabError message={data.languagesError} onRetry={onRetry} />
          ) : languages.length > 0 ? (
            <ul className="flex flex-wrap gap-1.5">
              {languages.map((lang) => (
                <li key={lang}>
                  <span className="inline-flex items-center px-2.5 py-0.5 bg-slate-100 text-slate-700 rounded-full text-[11px] font-semibold">
                    {lang}
                  </span>
                </li>
              ))}
            </ul>
          ) : (
            <p className="text-sm text-slate-400 italic">No languages listed</p>
          )}
        </InfoCard>
      </div>

      {hasError ? (
        <InfoCard id="talent-skills-error" icon="document" title="Experience & Bio">
          <TabError message={state.error} onRetry={onRetry} />
        </InfoCard>
      ) : (
        <>
          <InfoCard id="talent-skills-experience" icon="checkCircle" title="Practical Experience">
            {isLoading ? (
              <TabLoading label="Loading experience…" />
            ) : (
              <dl className="divide-y divide-slate-100">
                <InfoRow label="Driving Experience" value={formatBoolean(profile?.experience_driving)} />
                <InfoRow label="Bartending Experience" value={formatBoolean(profile?.experience_bartending)} />
                <InfoRow label="Serving Experience" value={formatBoolean(profile?.experience_serving)} />
              </dl>
            )}
          </InfoCard>

          <InfoCard id="talent-skills-credits" icon="document" title="Recent Credits">
            {isLoading ? (
              <TabLoading label="Loading credits…" />
            ) : cleanText(profile?.recent_credit) ? (
              <p className="text-[13px] text-slate-700 font-medium whitespace-pre-line break-words">
                {cleanText(profile.recent_credit)}
              </p>
            ) : (
              <p className="text-[13px]"><NotProvided /></p>
            )}
          </InfoCard>

          <InfoCard id="talent-skills-bio" icon="user" title="Description / Bio">
            {isLoading ? (
              <TabLoading label="Loading bio…" />
            ) : cleanText(profile?.description) ? (
              <p className="text-[13px] text-slate-700 leading-relaxed whitespace-pre-line break-words">
                {cleanText(profile.description)}
              </p>
            ) : (
              <p className="text-[13px]"><NotProvided /></p>
            )}
          </InfoCard>
        </>
      )}
    </div>
  );
}
