import { makeBlock } from './domain';
import type { BlockPage, PageBlock } from './domain';

export type StudioPageKind = 'html' | 'markdown' | 'svg' | 'latex' | 'slides' | 'data';

export interface StudioPageSpec {
  kind: StudioPageKind;
  icon: string;
  titleZh: string;
  titleEn: string;
  menuLabelZh: string;
  menuLabelEn: string;
  descZh: string;
  descEn: string;
  codeLanguage: string;
  fileExt: string;
  mimeType: string;
  accentHex: string;
}

export const STUDIO_PAGE_SPECS: readonly StudioPageSpec[] = [
  {
    kind: 'html',
    icon: 'studio.html',
    titleZh: 'HTML 实时页面',
    titleEn: 'HTML Live Page',
    menuLabelZh: 'HTML 实时渲染',
    menuLabelEn: 'HTML Live Preview',
    descZh: '粘贴或编写 HTML / CSS / JS 即时沙箱渲染',
    descEn: 'Live sandboxed HTML, CSS & JS rendering',
    codeLanguage: 'html',
    fileExt: 'html',
    mimeType: 'text/html',
    accentHex: '#D97706',
  },
  {
    kind: 'markdown',
    icon: 'studio.markdown',
    titleZh: 'Markdown 实时文档',
    titleEn: 'Markdown Live Doc',
    menuLabelZh: 'Markdown + 数学公式',
    menuLabelEn: 'Markdown + Math',
    descZh: 'GFM 排版、表格、任务清单与 KaTeX 数学公式',
    descEn: 'GFM typography, tables, checklists & KaTeX math',
    codeLanguage: 'markdown',
    fileExt: 'md',
    mimeType: 'text/markdown',
    accentHex: '#2563EB',
  },
  {
    kind: 'svg',
    icon: 'studio.svg',
    titleZh: 'SVG 矢量画布',
    titleEn: 'SVG Vector Canvas',
    menuLabelZh: 'SVG 矢量画布',
    menuLabelEn: 'SVG Vector Canvas',
    descZh: '直接贴入 SVG 代码预览、缩放与导出 PNG',
    descEn: 'Live SVG vector preview with zoom & PNG export',
    codeLanguage: 'xml',
    fileExt: 'svg',
    mimeType: 'image/svg+xml',
    accentHex: '#7C3AED',
  },
  {
    kind: 'latex',
    icon: 'studio.latex',
    titleZh: 'LaTeX / 数学论文页',
    titleEn: 'LaTeX Math Paper',
    menuLabelZh: 'LaTeX / 数学论文',
    menuLabelEn: 'LaTeX / Math Paper',
    descZh: '实时渲染论文级数学公式、矩阵与定理证明',
    descEn: 'Live KaTeX equations, matrices & theorems',
    codeLanguage: 'latex',
    fileExt: 'tex',
    mimeType: 'application/x-tex',
    accentHex: '#0D9488',
  },
  {
    kind: 'slides',
    icon: 'studio.slides',
    titleZh: '幻灯片演示稿',
    titleEn: 'Slides Deck',
    menuLabelZh: '幻灯片演示',
    menuLabelEn: 'Slides Deck',
    descZh: '用 --- 分隔 Markdown 快速生成演示文稿',
    descEn: 'Markdown slides separated by --- with Present mode',
    codeLanguage: 'markdown',
    fileExt: 'md',
    mimeType: 'text/markdown',
    accentHex: '#EA580C',
  },
  {
    kind: 'data',
    icon: 'studio.data',
    titleZh: 'JSON / CSV 数据视图',
    titleEn: 'JSON / CSV Data View',
    menuLabelZh: 'JSON / CSV 数据视图',
    menuLabelEn: 'JSON / CSV Inspector',
    descZh: '结构化树形浏览 JSON 或可排序筛选 CSV 表格',
    descEn: 'Interactive JSON tree & sortable CSV table',
    codeLanguage: 'json',
    fileExt: 'json',
    mimeType: 'application/json',
    accentHex: '#059669',
  },
];

const SPEC_MAP = new Map<StudioPageKind, StudioPageSpec>(
  STUDIO_PAGE_SPECS.map(spec => [spec.kind, spec]),
);

export function getStudioPageSpec(kind: StudioPageKind): StudioPageSpec {
  return SPEC_MAP.get(kind) ?? STUDIO_PAGE_SPECS[0];
}

export function isStudioPageKind(value: unknown): value is StudioPageKind {
  return typeof value === 'string' && SPEC_MAP.has(value as StudioPageKind);
}

export function getStudioPageKind(page: Partial<Pick<BlockPage, 'properties' | 'icon'>> | null | undefined): StudioPageKind | null {
  if (!page) return null;
  const fromProp = page.properties?.aexusStudioKind;
  if (isStudioPageKind(fromProp)) return fromProp;
  const icon = page.icon?.trim();
  if (icon && icon.startsWith('studio.')) {
    const candidate = icon.slice('studio.'.length);
    if (isStudioPageKind(candidate)) return candidate;
  }
  return null;
}

export function extractStudioSource(page: BlockPage): string {
  const firstCode = page.blocks.find(b => b.type === 'codeBlock');
  if (firstCode) return firstCode.text ?? '';
  if (page.blocks.length > 0) {
    return page.blocks.map(b => b.text ?? '').join('\n');
  }
  return '';
}

export function withStudioSource(page: BlockPage, kind: StudioPageKind, source: string): BlockPage {
  const spec = getStudioPageSpec(kind);
  const existing = page.blocks.find(b => b.type === 'codeBlock');
  const nextBlock: PageBlock = existing
    ? { ...existing, text: source, codeLanguage: spec.codeLanguage }
    : { ...makeBlock('codeBlock', source), codeLanguage: spec.codeLanguage };
  const otherBlocks = existing ? page.blocks.filter(b => b.id !== existing.id) : [];
  return {
    ...page,
    icon: page.icon || spec.icon,
    properties: {
      ...page.properties,
      aexusStudioKind: kind,
    },
    blocks: [nextBlock, ...otherBlocks],
  };
}

export function starterStudioSource(kind: StudioPageKind, isChinese: boolean): string {
  switch (kind) {
    case 'html':
      return `<!DOCTYPE html>
<html lang="${isChinese ? 'zh-CN' : 'en'}">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <style>
    * { box-sizing: border-box; }
    body {
      margin: 0;
      padding: 24px clamp(12px, 5vw, 40px);
      background: #FAF8F4;
      color: #1F1D19;
      font: 15px/1.6 -apple-system, BlinkMacSystemFont, sans-serif;
    }
    main { max-width: 640px; margin: auto; }
    section { scroll-margin-top: 24px; }
    #overview { min-height: calc(100vh - 24px); padding-bottom: 28px; }
    .card {
      padding: clamp(18px, 5vw, 36px);
      background: white;
      border: 1px solid #E8E3D8;
      border-radius: 16px;
      box-shadow: 0 8px 28px #1F1D190A;
    }
    .badge { color: #9A6700; font-size: 11px; font-weight: 700; letter-spacing: .1em; }
    h1, h2 { margin: 8px 0; font-size: clamp(20px, 4vw, 28px); line-height: 1.3; }
    p, dd { color: #5C584F; margin: 0 0 18px; }
    a { color: #865009; text-underline-offset: 4px; }
    dl { margin: 24px 0 0; }
    dt { padding-top: 14px; border-top: 1px solid #E8E3D8; font-weight: 600; }
    .row { display: flex; flex-wrap: wrap; gap: 14px; align-items: center; margin: 20px 0; }
    button { background: #1F1D19; color: white; border: 0; padding: 10px 16px; border-radius: 9px; cursor: pointer; }
    output { color: #9A5700; font-weight: 700; font-variant-numeric: tabular-nums; }
  </style>
</head>
<body>
  <main>
    <section id="overview">
      <div class="card">
        <span class="badge">HTML LIVE STUDIO</span>
        <h1><a href="#interactive-demo">${isChinese ? '跳转到交互演示' : 'Jump to Interactive Demo'}</a></h1>
        <p>${isChinese ? '在左侧编辑源码，右侧即时预览。点击标题，试试页内跳转。' : 'Edit the source and watch the preview update. Click the heading to jump down the page.'}</p>
        <dl>
          <dt>HTML</dt><dd>${isChinese ? '用标题和段落组织内容，用锚点连接不同章节。' : 'Organize sections with headings and paragraphs, then connect them with anchors.'}</dd>
          <dt>CSS</dt><dd>${isChinese ? '切换桌面、平板和手机视口，观察卡片间距与文字换行。' : 'Switch between desktop, tablet and phone to see spacing and line breaks adapt.'}</dd>
          <dt>JavaScript</dt><dd>${isChinese ? '下方的计数器在沙箱内运行。返回页首后再跳转，数字会保留。' : 'The counter runs inside the sandbox. Jump back and forth to see the count stay in place.'}</dd>
        </dl>
      </div>
    </section>
    <section id="interactive-demo" class="card">
      <h2>${isChinese ? '交互演示' : 'Interactive Demo'}</h2>
      <div class="row">
        <button id="btn">${isChinese ? '点击测试交互' : 'Test Interaction'}</button>
        <span>${isChinese ? '点击次数' : 'Clicks'} · <output id="count">0</output></span>
      </div>
      <a href="#overview">${isChinese ? '返回页首' : 'Back to top'}</a>
    </section>
  </main>
  <script>
    let n = 0;
    document.getElementById('btn').addEventListener('click', () => {
      document.getElementById('count').textContent = String(++n);
    });
  </script>
</body>
</html>`;

    case 'markdown':
      return isChinese
        ? `# 技术设计备忘

> [!TIP]
> 支持 **GFM 表格**、任务清单、代码块以及行内与块级 KaTeX 公式（如 $E = mc^2$）。

## 核心指标

| 模块 | 延迟 (P95) | 状态 |
| --- | :---: | --- |
| 本地索引引擎 | 4.2 ms | 已上线 |
| 实时公式排版 | 1.8 ms | 已上线 |

## 关键公式

$$
\\text{Attention}(Q, K, V) = \\text{softmax}\\left(\\frac{QK^\\top}{\\sqrt{d_k}}\\right) V
$$

## 待办事项

- [x] 完成左侧栏与新建菜单统一
- [ ] 补充端到端可视化测试`
        : `# Technical Design Note

> [!TIP]
> Supports **GFM tables**, checklists, code blocks, and inline & block KaTeX math (e.g. $E = mc^2$).

## Benchmarks

| Module | P95 Latency | Status |
| --- | :---: | --- |
| Local FTS5 Index | 4.2 ms | Ready |
| Live Math Layout | 1.8 ms | Ready |

## Core Equation

$$
\\text{Attention}(Q, K, V) = \\text{softmax}\\left(\\frac{QK^\\top}{\\sqrt{d_k}}\\right) V
$$

## Checklist

- [x] Unified Notes / Pad / Map sidebars
- [ ] Run end-to-end visual verification`;

    case 'svg':
      return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 640 320" width="640" height="320">
  <defs>
    <linearGradient id="accent" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="#F59E0B" />
      <stop offset="100%" stop-color="#D97706" />
    </linearGradient>
  </defs>
  <rect x="16" y="16" width="608" height="288" rx="20" fill="#FFFFFF" stroke="#E5DFD2" stroke-width="2" />
  <rect x="64" y="108" width="144" height="84" rx="14" fill="#FEF3C7" stroke="#D97706" stroke-width="2" />
  <text x="136" y="146" text-anchor="middle" font-family="sans-serif" font-size="14" font-weight="700" fill="#92400E">Input</text>
  <text x="136" y="168" text-anchor="middle" font-family="sans-serif" font-size="12" fill="#78350F">Markdown / SVG</text>

  <rect x="248" y="108" width="144" height="84" rx="14" fill="url(#accent)" />
  <text x="320" y="146" text-anchor="middle" font-family="sans-serif" font-size="14" font-weight="700" fill="#FFFFFF">Aexus Core</text>
  <text x="320" y="168" text-anchor="middle" font-family="sans-serif" font-size="12" fill="#FEF3C7">Vector Engine</text>

  <rect x="432" y="108" width="144" height="84" rx="14" fill="#ECFDF5" stroke="#059669" stroke-width="2" />
  <text x="504" y="146" text-anchor="middle" font-family="sans-serif" font-size="14" font-weight="700" fill="#065F46">Output</text>
  <text x="504" y="168" text-anchor="middle" font-family="sans-serif" font-size="12" fill="#047857">SVG / 2x PNG</text>

  <path d="M208 150 L242 150" stroke="#9A8F7D" stroke-width="2.5" stroke-linecap="round" />
  <polygon points="242,145 250,150 242,155" fill="#9A8F7D" />
  <path d="M392 150 L426 150" stroke="#9A8F7D" stroke-width="2.5" stroke-linecap="round" />
  <polygon points="426,145 434,150 426,155" fill="#9A8F7D" />
</svg>`;

    case 'latex':
      return isChinese
        ? `\\section{梯度流与收敛性分析}

考虑光滑强凸目标函数 $f: \\mathbb{R}^d \\to \\mathbb{R}$，其梯度满足 $L$-Lipschitz 连续性：

$$
\\|\\nabla f(x) - \\nabla f(y)\\|_2 \\le L \\|x - y\\|_2, \\quad \\forall x, y \\in \\mathbb{R}^d
$$

\\begin{theorem}
若步长满足 $0 < \\eta \\le \\frac{1}{L}$，且 $f$ 为 $\\mu$-强凸函数，则梯度下降迭代 $x_{t+1} = x_t - \\eta \\nabla f(x_t)$ 满足线性收敛：
$$
\\|x_t - x^*\\|_2^2 \\le (1 - \\eta \\mu)^t \\|x_0 - x^*\\|_2^2
$$
\\end{theorem}

\\subsection{海森矩阵形式}

$$
H(x) = \\begin{pmatrix}
\\frac{\\partial^2 f}{\\partial x_1^2} & \\cdots & \\frac{\\partial^2 f}{\\partial x_1 \\partial x_d} \\\\
\\vdots & \\ddots & \\vdots \\\\
\\frac{\\partial^2 f}{\\partial x_d \\partial x_1} & \\cdots & \\frac{\\partial^2 f}{\\partial x_d^2}
\\end{pmatrix} \\succeq \\mu I_d
$$`
        : `\\section{Gradient Flow and Convergence}

Consider a smooth strongly convex objective $f: \\mathbb{R}^d \\to \\mathbb{R}$ with $L$-Lipschitz gradient:

$$
\\|\\nabla f(x) - \\nabla f(y)\\|_2 \\le L \\|x - y\\|_2, \\quad \\forall x, y \\in \\mathbb{R}^d
$$

\\begin{theorem}
For step size $0 < \\eta \\le \\frac{1}{L}$ and $\\mu$-strong convexity, gradient descent $x_{t+1} = x_t - \\eta \\nabla f(x_t)$ converges linearly:
$$
\\|x_t - x^*\\|_2^2 \\le (1 - \\eta \\mu)^t \\|x_0 - x^*\\|_2^2
$$
\\end{theorem}

\\subsection{Hessian Characterization}

$$
H(x) = \\begin{pmatrix}
\\frac{\\partial^2 f}{\\partial x_1^2} & \\cdots & \\frac{\\partial^2 f}{\\partial x_1 \\partial x_d} \\\\
\\vdots & \\ddots & \\vdots \\\\
\\frac{\\partial^2 f}{\\partial x_d \\partial x_1} & \\cdots & \\frac{\\partial^2 f}{\\partial x_d^2}
\\end{pmatrix} \\succeq \\mu I_d
$$`;

    case 'slides':
      return isChinese
        ? `# Aexus Note 架构演进
## 本地优先 · 多模态知识台

> 用 \`---\` 分隔每一页幻灯片，支持键盘左右翻页与演示模式

---

## 核心三视图解耦

- **Notes & Pages**：写作、富文本、HTML / Markdown / SVG / LaTeX 实时渲染
- **Pad**：交互画板 + 软件工程代码绘图（时序 / 架构 / 流程 / 用例 / ER）
- **Map**：知识拓扑图谱 + 原生思维导图（单节点直连笔记分屏编排）

---

## 数学与工程并重

$$
\\mathcal{L}(\\theta) = \\mathbb{E}_{(x,y) \\sim \\mathcal{D}} \\left[ -\\log p_\\theta(y \\mid x) \\right]
$$

- 离线零依赖，毫秒级 SQLite WAL 持久化
- 全链路无限层级嵌套与跨视图联动`
        : `# Aexus Note Architecture
## Local-First Multimodal Knowledge Workbench

> Separate slides with \`---\`. Use Left / Right arrows or Present mode.

---

## Clean Three-View Separation

- **Notes & Pages**: Writing, inline databases, HTML / Markdown / SVG / LaTeX Live Studios
- **Pad**: Interactive Canvas + Software Engineering Code Diagrams
- **Map**: Knowledge Topology + Native Mind Map with 1-to-1 Note Binding

---

## Built for Math & Systems

$$
\\mathcal{L}(\\theta) = \\mathbb{E}_{(x,y) \\sim \\mathcal{D}} \\left[ -\\log p_\\theta(y \\mid x) \\right]
$$

- 100% offline-capable with SQLite WAL persistence
- Infinite nesting across Notes, Pads, and Maps`;

    case 'data':
      return JSON.stringify(
        {
          workspace: 'Aexus Note',
          version: '2.0.5',
          views: [
            { id: 'notes', label: isChinese ? '笔记与页面' : 'Notes & Pages', formats: ['note', 'page', 'html', 'markdown', 'svg', 'latex', 'slides', 'data'] },
            { id: 'pad', label: isChinese ? '画板与代码绘图' : 'Pads & Code Diagrams', formats: ['drawio', 'sequence', 'architecture', 'flowchart', 'usecase', 'class', 'er', 'state'] },
            { id: 'map', label: isChinese ? '图谱与思维导图' : 'Maps & Mind Maps', formats: ['topology', 'mindmap'] },
          ],
          metrics: { localOnly: true, infiniteNesting: true, latencyMs: 3.4 },
        },
        null,
        2,
      );
  }
}

export function createStudioPageInit(kind: StudioPageKind, isChinese: boolean): {
  title: string;
  icon: string;
  properties: Record<string, string>;
  blocks: PageBlock[];
} {
  const spec = getStudioPageSpec(kind);
  const source = starterStudioSource(kind, isChinese);
  return {
    title: isChinese ? spec.titleZh : spec.titleEn,
    icon: spec.icon,
    properties: { aexusStudioKind: kind },
    blocks: [{ ...makeBlock('codeBlock', source), codeLanguage: spec.codeLanguage }],
  };
}
