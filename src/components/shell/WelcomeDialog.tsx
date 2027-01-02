import { Bot, FileText, Network, Workflow } from 'lucide-react';
import { AexusNoteMark } from '../ai/AiBrandIcon';
import { Dialog } from '../common/Dialog';
import { useLanguage } from '../common/useLanguage';
import { isMac } from '../common/models';
export function WelcomeDialog({ onClose, busy = false, error }: { onClose: () => void; busy?: boolean; error?: string | null }) {
  const t = useLanguage();
  const features = [
    { Icon: FileText, color: '#FF9500', title: t('Notes · 富文本笔记与内嵌数据库', 'Notes · Rich Notes & Inline Databases'), detail: t('自由排版富文本、表格、数学公式、待办与双链，并与配对 Pad 画板元素双向锚定。', 'Write rich notes with tables, math, checklists, inline databases, and bidirectional links.') },
    { Icon: Workflow, color: '#007AFF', title: t('Pad · 离线节点流图与笔记分屏', 'Pad · Offline Diagrams & Split Note Pane'), detail: t('离线流程图、架构图与代码图表，支持元素级 1:1 笔记配对分屏与实时同步。', 'Offline flowcharts, architecture, and code diagrams with 1:1 paired note split-view.') },
    { Icon: Network, color: '#AF52DE', title: t('Map · 知识拓扑图谱与思维脑图', 'Map · Topology Maps & Mind Maps'), detail: t('将笔记编织为可交互拓扑网络与思维导图，单手柄连线、曲线编辑与 DSL 代码一键渲染。', 'Weave notes into interactive topology graphs and mind maps with single-handle links and DSL rendering.') },
    { Icon: Bot, color: '#10B981', title: t('AI Agent · 本地多引擎工作台助手', 'AI Agent · Local Multi-Engine Assistant'), detail: t('接入本地 Claude / Codex / Antigravity / DeepSeek 等 CLI，实时感知当前视图上下文与权限边界。', 'Connect local Claude, Codex, Antigravity, or DeepSeek CLIs with live context and permission controls.') },
  ];
  return <Dialog title={t('欢迎使用 Aexus-Note', 'Welcome to Aexus-Note')} onClose={onClose} busy={busy} className="ax-welcome-dialog"><div className="ax-welcome-heading"><AexusNoteMark size={38} className="ax-welcome-mark" /><h1>{t('欢迎使用 Aexus-Note', 'Welcome to Aexus-Note')}</h1><p>{isMac() ? t('笔记、画板、图谱与本地 AI，四位一体的原生 macOS 知识工作台。', 'Notes, Pad, Map, and Local AI — one native macOS knowledge workspace.') : t('笔记、画板、图谱与本地 AI，四位一体的桌面知识工作台。', 'Notes, Pad, Map, and Local AI — one desktop knowledge workspace.')}</p></div><div className="ax-welcome-features">{features.map(({ Icon, color, title, detail }) => <div key={title}><span style={{ color, background: `color-mix(in srgb, ${color} 12%, transparent)` }}><Icon size={16} strokeWidth={1.8} /></span><div><strong>{title}</strong><p>{detail}</p></div></div>)}</div>{error && <p className="ax-inline-error" role="alert">{error}</p>}<div className="ax-welcome-actions"><button type="button" className="ax-button ax-primary" disabled={busy} onClick={onClose}>{t('开始使用', 'Get Started')}</button></div></Dialog>;
}
