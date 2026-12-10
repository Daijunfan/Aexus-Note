import { AlertCircle, FileText, LoaderCircle, RotateCw } from 'lucide-react';
import type { ReactNode } from 'react';
import { useLanguage } from './useLanguage';

export function EmptyState({ title, description, icon, children }: { title: string; description?: string; icon?: ReactNode; children?: ReactNode }) {
  return <div className="ax-empty-state"><div className="ax-empty-icon">{icon ?? <FileText size={38} strokeWidth={1.2} />}</div><h2>{title}</h2>{description && <p>{description}</p>}{children}</div>;
}
export function LoadingState({ label }: { label?: string }) {
  const t = useLanguage();
  return <div className="ax-loading-state" role="status"><LoaderCircle size={18} className="ax-spin" /><span>{label ?? t('正在载入…', 'Loading…')}</span></div>;
}
export function ErrorState({ error, onRetry }: { error: string; onRetry?: () => void }) {
  const t = useLanguage();
  return <div className="ax-error-state" role="alert"><AlertCircle size={20} /><div><strong>{t('无法完成操作', 'Unable to Complete the Operation')}</strong><p>{error}</p></div>{onRetry && <button type="button" className="ax-button" onClick={onRetry}><RotateCw size={14} />{t('重试', 'Retry')}</button>}</div>;
}
