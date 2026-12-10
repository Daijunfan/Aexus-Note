import { FileText, Network, Sparkles, Workflow } from 'lucide-react';
import { Dialog } from '../common/Dialog';
import { useLanguage } from '../common/useLanguage';
import { isMac } from '../common/models';
export function WelcomeDialog({ onClose, busy = false, error }: { onClose: () => void; busy?: boolean; error?: string | null }) {
  const t = useLanguage();
  const features = [
    { Icon: FileText, color: '#FF9500', title: t('Notes · 富文本与块页面', 'Notes · Rich Notes & Block Pages'), detail: t('支持 Markdown、LaTeX 公式、页内任务、多列排版与智能取色菜单。', 'Markdown, LaTeX math, inline tasks, multi-column blocks, and smart color menus.') },
    { Icon: Workflow, color: '#007AFF', title: t('Pad · 离线节点流图', 'Pad · Offline Aexus Pad Diagrams'), detail: t('原生级 Aexus Pad 画布体验，双击节点呼出独立笔记浮窗，支持代码双向同步。', 'Full offline Aexus Pad engine with decoupled floating note windows and live DSL.') },
    { Icon: Network, color: '#AF52DE', title: t('Map · 知识拓扑图谱', 'Map · Topology Maps'), detail: t('单手柄拖拽连线、全曲线样式编辑、独立解耦笔记与拓扑代码一键渲染。', 'Single-handle connections, full-curve edge editing, decoupled notes, and code render.') },
  ];
  return <Dialog title={t('欢迎使用 Aexus-Note', 'Welcome to Aexus-Note')} onClose={onClose} busy={busy} className="ax-welcome-dialog"><div className="ax-welcome-heading"><Sparkles size={36} strokeWidth={1.8} /><h1>{t('欢迎使用 Aexus-Note', 'Welcome to Aexus-Note')}</h1><p>{isMac() ? t('笔记、白板与知识图谱，三位一体的原生 macOS 工作台。', 'Notes, Aexus Pad, and Topology Map — one native macOS workspace.') : t('笔记、白板与知识图谱，三位一体的 Windows 工作台。', 'Notes, Aexus Pad, and Topology Map — one Windows workspace.')}</p></div><div className="ax-welcome-features">{features.map(({ Icon, color, title, detail }) => <div key={title}><span style={{ color, background: `color-mix(in srgb, ${color} 12%, transparent)` }}><Icon size={16} strokeWidth={1.8} /></span><div><strong>{title}</strong><p>{detail}</p></div></div>)}</div>{error && <p className="ax-inline-error" role="alert">{error}</p>}<div className="ax-welcome-actions"><button type="button" className="ax-button" disabled={busy} onClick={onClose}>{t('空白开始', 'Start Blank')}</button><button type="button" className="ax-button ax-primary" disabled={busy} onClick={onClose}>{t('开始使用', 'Get Started')}</button></div></Dialog>;
}
