import { useId, useState } from 'react';
import type { ReactNode } from 'react';
import { ChevronRight, RefreshCw } from 'lucide-react';
import type { LucideIcon } from 'lucide-react';

import { PadFlowchartSymbol } from '../sidebar/ui';

export function GraphCluster({ filled = false }: { filled?: boolean }) {
  return <svg width="13" height="13" viewBox="0 0 14 14" aria-hidden="true" className={filled ? undefined : 'ax-inspector-section-icon'}
    stroke="currentColor" strokeWidth="1.4" fill={filled ? 'currentColor' : 'none'}>
    <circle cx="7" cy="7" r="1.35" />
    <circle cx="7" cy="2.6" r="1.35" /><circle cx="7" cy="11.4" r="1.35" />
    <circle cx="3.2" cy="4.8" r="1.35" /><circle cx="3.2" cy="9.2" r="1.35" />
    <circle cx="10.8" cy="4.8" r="1.35" /><circle cx="10.8" cy="9.2" r="1.35" />
  </svg>;
}

export function PadFlow({ grouped = false }: { grouped?: boolean }) {
  if (!grouped) return <PadFlowchartSymbol size={12.5} strokeWidth={1.75} />;
  return <svg width="13.5" height="11.5" viewBox="0 0 14 12" aria-hidden="true" className="ax-inspector-section-icon"
    stroke="currentColor" strokeWidth="1.45" strokeLinejoin="round" fill="none">
    <rect x="1" y="1.4" width="4.4" height="3.8" rx=".8" />
    <rect x="1" y="6.8" width="4.4" height="3.8" rx=".8" />
    <rect x="7.1" y="1.4" width="5.9" height="9.2" rx="1" />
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
    <div id={contentId} inert={!expanded} className="ax-inspector-section-body">
      <div>{children}</div>
    </div>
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
