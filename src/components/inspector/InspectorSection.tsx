import { useId, useState } from 'react';
import type { ReactNode } from 'react';
import { ChevronRight, RefreshCw } from 'lucide-react';
import type { LucideIcon } from 'lucide-react';

export function GraphCluster({ filled = false }: { filled?: boolean }) {
  return <svg width="13" height="13" viewBox="0 0 14 14" aria-hidden="true" className={filled ? undefined : 'ax-inspector-section-icon'}
    stroke="currentColor" strokeWidth="1.1" fill={filled ? 'currentColor' : 'none'}>
    <circle cx="7" cy="7" r="1.35" />
    <circle cx="7" cy="2.6" r="1.35" /><circle cx="7" cy="11.4" r="1.35" />
    <circle cx="3.2" cy="4.8" r="1.35" /><circle cx="3.2" cy="9.2" r="1.35" />
    <circle cx="10.8" cy="4.8" r="1.35" /><circle cx="10.8" cy="9.2" r="1.35" />
  </svg>;
}

export function PadFlow({ grouped = false }: { grouped?: boolean }) {
  return <svg width="14" height="12" viewBox="0 0 14 12" aria-hidden="true" className={grouped ? 'ax-inspector-section-icon' : undefined}
    stroke="currentColor" strokeWidth="1.15" strokeLinejoin="round" fill="none">
    {grouped ? <>
      <rect x="1" y="1.6" width="3.3" height="3.5" rx=".7" />
      <rect x="1" y="6.9" width="3.3" height="3.5" rx=".7" />
      <rect x="6.2" y="1.6" width="6.8" height="8.8" rx="1" />
    </> : <>
      <rect x="3.5" y=".95" width="7" height="3.3" rx=".8" />
      <path d="M7 4.25V6H2.9v2.2M7 6h4.1v2.2" />
      <rect x="1" y="8.2" width="3.8" height="2.8" rx=".75" />
      <rect x="9.2" y="8.2" width="3.8" height="2.8" rx=".75" />
    </>}
  </svg>;
}

interface SectionProps { title: string; icon: LucideIcon | 'cluster' | 'pad'; children: ReactNode; }
export function InspectorSection({ title, icon: Icon, children }: SectionProps) {
  const [expanded, setExpanded] = useState(true);
  const contentId = useId();
  return <section className="ax-inspector-section">
    <button className="ax-inspector-section-heading" type="button" aria-expanded={expanded}
      aria-controls={contentId} onClick={() => setExpanded((value) => !value)}>
      <ChevronRight size={10} strokeWidth={2.8} className={expanded ? 'is-expanded' : ''} aria-hidden="true" />
      {Icon === 'cluster' ? <GraphCluster /> : Icon === 'pad' ? <PadFlow grouped />
        : <Icon size={12} strokeWidth={2.25} className="ax-inspector-section-icon" aria-hidden="true" />}
      <span>{title}</span>
    </button>
    <div id={contentId} hidden={!expanded} className="ax-inspector-section-body">{children}</div>
  </section>;
}

export function InspectorLoadState({ loading, error, onRetry, children, t }: {
  loading: boolean; error: string | null; onRetry: () => void; children: ReactNode;
  t: (zh: string, en: string) => string;
}) {
  if (loading) return <p className="ax-inspector-empty" role="status">{t('正在载入…', 'Loading…')}</p>;
  if (error) return <div className="ax-inspector-error" role="status">
    <span>{t('暂时无法载入此内容', 'This content could not be loaded.')}</span>
    <button type="button" onClick={onRetry} title={error}><RefreshCw size={11} aria-hidden="true" />{t('重试', 'Retry')}</button>
  </div>;
  return children;
}
