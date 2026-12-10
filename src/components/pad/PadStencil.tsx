import { useRef, useState } from 'react';
import type { CSSProperties, KeyboardEvent } from 'react';
import { Circle, CircleUserRound, Cloud, Columns3, Database, Diamond, FileText, Hexagon, MessageSquare, PanelLeft, PanelTop, RectangleHorizontal, Search, Square, X } from 'lucide-react';
import type { DrawioMethod, PadShape, Translate } from './types';
import './pad-stencil.css';

type ShapeKind = PadShape | 'smartEdge';
type StencilItem = readonly [kind: ShapeKind, zh: string, en: string, tint: string];
const groups: ReadonlyArray<{ title: [string, string]; items: StencilItem[] }> = [
  { title: ['基础节点与容器', 'Basic Shapes & Groups'], items: [
    ['roundedCard', '圆角卡片', 'Rounded Card', '#3B82F6'],
    ['rectangle', '标准矩形', 'Rectangle', '#64748B'],
    ['pill', '胶囊阶段', 'Pill Stage', '#2563EB'],
    ['text', '纯文本', 'Text Label', '#475569'],
    ['callout', '高亮批注', 'Callout', '#D97706'],
    ['container', '分组泳道框', 'Swimlane', '#6366F1'],
  ] },
  { title: ['流程与算法算子', 'Flowchart & Operators'], items: [
    ['diamond', '条件菱形', 'Decision', '#F59E0B'],
    ['circle', '状态圆点', 'Circle', '#10B981'],
    ['parallelogram', '数据 I/O', 'Data I/O', '#0D9488'],
    ['hexagon', '核心算子', 'Operator', '#EC4899'],
    ['queue', '消息总线', 'Queue / Bus', '#CA8A04'],
    ['document', '论文 / 文档', 'Document', '#EA580C'],
  ] },
  { title: ['系统组件与连线', 'Systems & Connectors'], items: [
    ['database', '数据库', 'Database', '#8B5CF6'],
    ['cloud', '云端集群', 'Cloud / API', '#0284C7'],
    ['actor', '角色 / Agent', 'Actor / Agent', '#2563EB'],
    ['smartEdge', '正交连线', 'Connector', '#475569'],
  ] },
];

function StencilGlyph({ kind }: { kind: ShapeKind }) {
  if (kind === 'text') return <b>Aa</b>;
  if (kind === 'pill' || kind === 'parallelogram' || kind === 'smartEdge') {
    return <svg width="18" height="18" viewBox="0 0 18 18" fill="none" stroke="currentColor"
      strokeWidth="1.55" strokeLinecap="round" strokeLinejoin="round">
      {kind === 'pill' ? <rect x="1.5" y="4.25" width="15" height="9.5" rx="4.75" />
        : kind === 'parallelogram' ? <path d="M5.5 4h11l-4 10h-11z" />
        : <><circle cx="2.5" cy="3" r="1.6" /><circle cx="15.5" cy="15" r="1.6" /><path d="M2.5 4.6V6a3 3 0 0 0 3 3h7a3 3 0 0 1 3 3v1.4" /></>}
    </svg>;
  }
  const Icon = {
    roundedCard: RectangleHorizontal, rectangle: Square, callout: MessageSquare, container: PanelTop,
    diamond: Diamond, circle: Circle, hexagon: Hexagon, queue: Columns3, document: FileText,
    database: Database, cloud: Cloud, actor: CircleUserRound,
  }[kind];
  return <Icon size={17} strokeWidth={2.25} fill={kind === 'callout' ? 'currentColor' : 'none'} />;
}

interface StencilProps {
  t: Translate;
  run: (method: DrawioMethod, args?: unknown[]) => void;
  onDismiss: () => void;
  advancedShapesOpen?: boolean;
}
export function PadStencil({ t, run, onDismiss, advancedShapesOpen = false }: StencilProps) {
  const [query, setQuery] = useState('');
  const input = useRef<HTMLInputElement>(null);
  const list = useRef<HTMLDivElement>(null);
  const term = query.trim().toLowerCase();
  const visible = groups.map(({ title, items }) => ({
    label: t(...title),
    items: items.filter(([kind, zh, en]) => !term || [kind, t(zh, en), t(...title)].some(text => text.toLowerCase().includes(term))),
  })).filter(group => group.items.length);
  const clear = () => { setQuery(''); input.current?.focus({ preventScroll: true }); };
  const insert = (kind: ShapeKind) => { run('insertQuickShape', [kind, {}]); onDismiss(); };
  const navigate = (event: KeyboardEvent<HTMLDivElement>) => {
    if (event.nativeEvent.isComposing || event.keyCode === 229) return;
    if (event.key === 'Escape') {
      event.preventDefault(); event.stopPropagation();
      if (query) clear(); else onDismiss();
      return;
    }
    if (event.metaKey || event.ctrlKey || event.altKey) return;
    const buttons = Array.from(list.current?.querySelectorAll<HTMLButtonElement>('.pad-stencil-tile') ?? []);
    if (!buttons.length) return;
    const focused = event.target;
    if (focused === input.current) {
      if (event.key === 'Enter') { event.preventDefault(); buttons[0].click(); }
      if (event.key === 'ArrowDown') { event.preventDefault(); buttons[0].focus(); }
      return;
    }
    if (!(focused instanceof HTMLButtonElement)) return;
    const index = buttons.indexOf(focused);
    if (index < 0) return;
    const tile = focused.getBoundingClientRect();
    const sameRow = (button: HTMLButtonElement) => Math.abs(button.getBoundingClientRect().top - tile.top) < 1;
    let next: HTMLElement | null | undefined;
    switch (event.key) {
      case 'ArrowRight': next = buttons[index + 1]; break;
      case 'ArrowLeft': next = buttons[index - 1] ?? input.current; break;
      case 'ArrowDown':
      case 'ArrowUp': {
        const up = event.key === 'ArrowUp';
        const candidates = up ? buttons.slice(0, index).reverse() : buttons.slice(index + 1);
        const row = candidates.find(button => !sameRow(button))?.getBoundingClientRect().top;
        if (row === undefined) next = up ? input.current : undefined;
        else {
          const distance = (button: HTMLButtonElement) => Math.abs(button.getBoundingClientRect().left - tile.left);
          next = candidates.filter(button => Math.abs(button.getBoundingClientRect().top - row) < 1)
            .sort((a, b) => distance(a) - distance(b))[0];
        }
        break;
      }
      case 'Home': next = buttons[0]; break;
      case 'End': next = buttons[buttons.length - 1]; break;
      default: return;
    }
    event.preventDefault(); event.stopPropagation(); next?.focus();
  };
  const searchLabel = t('搜索图形组件…', 'Search shapes…');
  const fullDrawer = t('专业完整元件抽屉', 'Full Stencil Drawer');
  return <div className="pad-stencil" onKeyDown={navigate}>
    <div className="pad-stencil-search">
      <Search size={14} aria-hidden="true" />
      <input ref={input} type="text" role="searchbox" placeholder={searchLabel} aria-label={searchLabel}
        value={query} onChange={event => { setQuery(event.target.value); if (list.current) list.current.scrollTop = 0; }} />
      {!!query && <button type="button" onClick={clear} aria-label={t('清除搜索', 'Clear search')}><X size={9} strokeWidth={3} /></button>}
    </div>
    <div ref={list} className="pad-stencil-list">
      {visible.map(({ label, items }) => <section key={label} aria-label={label}>
        <h3>{label}</h3>
        <div className="pad-stencil-grid">
          {items.map(([kind, zh, en, tint]) => <button key={kind} type="button" className="pad-stencil-tile"
            title={t(zh, en)} style={{ '--stencil-tint': tint } as CSSProperties} onClick={() => insert(kind)}>
            <i aria-hidden="true"><StencilGlyph kind={kind} /></i><span>{t(zh, en)}</span>
          </button>)}
        </div>
      </section>)}
      {!visible.length && <div className="pad-stencil-empty" role="status">
        <Search size={22} strokeWidth={1.4} aria-hidden="true" />
        <strong>{t('未找到匹配的常用图形', 'No matching quick shapes')}</strong>
        <span>{t('可开启下方专业元件库搜索全部 2,700+ 图标', 'Enable the full stencil drawer below for 2,700+ shapes')}</span>
      </div>}
    </div>
    <div className="pad-stencil-divider" />
    <button className="pad-stencil-drawer" type="button" role="switch" aria-checked={advancedShapesOpen} aria-label={fullDrawer}
      onClick={() => run('toggleAdvancedShapesDrawer')}>
      <PanelLeft size={15} strokeWidth={2.2} aria-hidden="true" />
      <span><strong>{fullDrawer}</strong><small>{t('按需显示 UML / AWS / K8s / 电路元件库', 'Show UML, AWS, K8s & engineering stencils')}</small></span>
      <i aria-hidden="true" />
    </button>
  </div>;
}
