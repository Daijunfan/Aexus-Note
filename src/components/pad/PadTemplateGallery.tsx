import { useId, useLayoutEffect, useRef, useState } from 'react';
import type { CSSProperties } from 'react';
import { createPortal } from 'react-dom';
import { CircleX, Columns3, Layers3, LoaderCircle, Network, PanelsTopLeft, Sigma, SquareDashed } from 'lucide-react';
import type { LucideIcon } from 'lucide-react';
import { padStoreVersion } from './padStore';
import { errorMessage } from './types';
import type { Translate } from './types';
import './padTemplateGallery.css';

/** These are DrawioBuiltInTemplate IDs, independent of the DSL example catalog. */
export type PadBuiltInTemplateId = 'blankCanvas' | 'scientificPipeline' | 'multiAgentDAG' | 'layeredSystemArchitecture' | 'researchPaperMethodology' | 'swimlaneProtocol';

interface TemplateCard {
  id: PadBuiltInTemplateId;
  title: [string, string];
  subtitle: [string, string];
  accent: string;
  Icon: LucideIcon;
}

export const templates: readonly TemplateCard[] = [
  { id: 'blankCanvas', title: ['空白节点流图', 'Blank Node Flow'], subtitle: ['纯净点阵节点流图画布，任意形状均可绑定笔记', 'Clean infinite Node Flow canvas with universal shape-to-note binding'], accent: '#F08705', Icon: SquareDashed },
  { id: 'scientificPipeline', title: ['科研方法流水线 (MathJax)', 'Scientific Paper Pipeline (MathJax)'], subtitle: ['包含 LaTeX 公式与阶段模块的论文级流程图', 'Publication-ready figure with LaTeX equations & stage modules'], accent: '#2563EB', Icon: Sigma },
  { id: 'multiAgentDAG', title: ['多智能体编排 DAG', 'Multi-Agent Orchestrator DAG'], subtitle: ['规划器 → 并行工作流 → 验证器闭环 DAG', 'Planner → Parallel Workers → Verifier closed-loop DAG'], accent: '#7C3AED', Icon: Network },
  { id: 'layeredSystemArchitecture', title: ['分层系统架构图', 'Layered System Architecture'], subtitle: ['展现层、核心引擎与存储层清晰分层', 'Presentation, Core Engine, and Storage layers'], accent: '#0D9488', Icon: Layers3 },
  { id: 'researchPaperMethodology', title: ['研究方法与消融实验', 'Research Methodology & Ablation'], subtitle: ['问题定义、核心方法创新与评估指标矩阵', 'Problem formulation, core methodology, and evaluation matrix'], accent: '#EA580C', Icon: PanelsTopLeft },
  { id: 'swimlaneProtocol', title: ['跨模块泳道协议流', 'Cross-Module Swimlane Flow'], subtitle: ['多角色泳道与清晰的正交消息路由', 'Multi-actor swimlanes with orthogonal message routing'], accent: '#0284C7', Icon: Columns3 },
];

export interface PadTemplateGalleryProps {
  t: Translate;
  onClose: () => void;
  /** Resolve only after the real diagram and optional bound notes have committed. */
  onSelect: (templateId: PadBuiltInTemplateId, createLinkedNotes: boolean) => Promise<void>;
}

/** DrawioTemplateGallerySheet: native metadata cards; the parent owns persistence. */
export function PadTemplateGallery({ t, onClose, onSelect }: PadTemplateGalleryProps) {
  const titleId = useId();
  const descriptionId = useId();
  const panel = useRef<HTMLDivElement>(null);
  const closeRef = useRef(onClose); closeRef.current = onClose;
  const alive = useRef(true);
  const busyRef = useRef(false);
  const [storeVersion] = useState(padStoreVersion);
  const [createLinked, setCreateLinked] = useState(false);
  const [pending, setPending] = useState<PadBuiltInTemplateId | null>(null);
  const [error, setError] = useState('');
  const busy = pending !== null;

  useLayoutEffect(() => {
    alive.current = true;
    const previous = document.activeElement instanceof HTMLElement ? document.activeElement : null;
    panel.current?.querySelector<HTMLInputElement>('input')?.focus({ preventScroll: true });
    const replaced = () => { alive.current = false; closeRef.current(); };
    window.addEventListener('aexus:store-replaced', replaced);
    return () => {
      alive.current = false;
      window.removeEventListener('aexus:store-replaced', replaced);
      if (previous?.isConnected) previous.focus({ preventScroll: true });
    };
  }, []);

  const choose = async (templateId: PadBuiltInTemplateId) => {
    if (busyRef.current || !alive.current || storeVersion !== padStoreVersion()) return;
    busyRef.current = true; setPending(templateId); setError('');
    panel.current?.focus({ preventScroll: true });
    try {
      await onSelect(templateId, createLinked);
      if (alive.current && storeVersion === padStoreVersion()) closeRef.current();
    } catch (reason: unknown) {
      if (alive.current && storeVersion === padStoreVersion()) setError(errorMessage(reason));
    } finally {
      busyRef.current = false;
      if (alive.current && storeVersion === padStoreVersion()) setPending(null);
    }
  };

  return createPortal(<div className="pad-template-backdrop" onPointerDown={(event) => event.stopPropagation()}>
    <div ref={panel} className="pad-template-gallery" role="dialog" aria-modal="true" aria-labelledby={titleId} aria-describedby={descriptionId} aria-busy={busy} data-workspace-focus="dialog" tabIndex={-1} onKeyDown={(event) => {
      if (event.nativeEvent.isComposing || event.keyCode === 229) return;
      if (event.key === 'Escape') {
        event.preventDefault(); event.stopPropagation();
        if (!busyRef.current) onClose();
      }
      if (event.key === 'Tab') {
        const targets = [...(panel.current?.querySelectorAll<HTMLElement>('button:not(:disabled), input:not(:disabled), [tabindex="0"]') ?? [])];
        const first = targets[0], last = targets.at(-1);
        if (!first) { event.preventDefault(); return; }
        if (event.shiftKey && (document.activeElement === first || document.activeElement === panel.current)) { event.preventDefault(); last?.focus(); }
        else if (!event.shiftKey && (document.activeElement === last || document.activeElement === panel.current)) { event.preventDefault(); first.focus(); }
      }
    }}>
      <header className="pad-template-heading">
        <div><h2 id={titleId}>{t('新建节点流图模板', 'New Node Flow from Template')}</h2>
          <p id={descriptionId}>{t('精选系统分层、多智能体流水线与学术方法图模板，开箱即享纯净点阵画布。', 'Curated system architecture, multi-agent DAG, and research methodology templates.')}</p></div>
        <button type="button" className="pad-template-close" disabled={busy} onClick={onClose} aria-label={t('关闭', 'Close')}><CircleX size={18}/></button>
      </header>
      <label className="pad-template-toggle"><input type="checkbox" checked={createLinked} disabled={busy} onChange={(event) => setCreateLinked(event.target.checked)}/><span>{t('同时为模板中的核心模块生成关联笔记', 'Auto-create bound notes for template modules')}</span></label>
      <div className="pad-template-grid">{templates.map(({ id, title, subtitle, accent, Icon }) => <button type="button" className="pad-template-card" key={id} disabled={busy} onClick={() => { void choose(id); }} style={{ '--template-accent': accent } as CSSProperties}>
        <span className="pad-template-icon" aria-hidden="true">{pending === id ? <LoaderCircle size={17} className="pad-template-spinner"/> : <Icon size={17} strokeWidth={2.2}/>}</span>
        <span className="pad-template-copy"><strong>{t(...title)}</strong><span>{t(...subtitle)}</span></span>
      </button>)}</div>
      {error && <p className="pad-template-error" role="alert">{error}</p>}
      <footer className="pad-template-footer"><span role="status">{busy ? t('正在创建节点流图…', 'Creating Node Flow…') : ''}</span><button type="button" disabled={busy} onClick={onClose}>{t('取消', 'Cancel')}</button></footer>
    </div>
  </div>, document.body);
}

export default PadTemplateGallery;
