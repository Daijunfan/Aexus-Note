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
  const t = (zh: string, en: string) => isChinese ? zh : en;
  switch (kind) {
    case 'html':
      return `<!doctype html>
<html lang="${t('zh-CN', 'en')}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${t('边缘推理观测台', 'Edge inference monitor')}</title>
<style>
  :root { color-scheme: light dark; --bg:#f5f6f8; --panel:#fff; --ink:#172337; --muted:#54647a; --line:#dce2eb; --signal:#007564 }
  @media (prefers-color-scheme:dark) {
    :root { --bg:#10141c; --panel:#191f29; --ink:#f2f5fa; --muted:#adbbcf; --line:#344050; --signal:#68e0bf }
  }
  * { box-sizing:border-box }
  body { margin:0; background:var(--bg); color:var(--ink); font:14px/1.5 system-ui,sans-serif; font-variant-numeric:tabular-nums }
  main { max-width:900px; margin:auto; padding:clamp(12px,4vw,36px) }
  header, .line { display:flex; align-items:center; justify-content:space-between; gap:10px; flex-wrap:wrap }
  header { margin-bottom:18px }
  h1, h2, p { margin:0 }
  h1 { font-size:clamp(22px,4vw,34px); letter-spacing:-.035em }
  h2 { font-size:16px }
  small, p, th { color:var(--muted) }
  a, b { color:var(--signal); text-underline-offset:4px }
  .metrics { display:grid; grid-template-columns:repeat(3,minmax(0,1fr)); gap:8px }
  article, section { background:var(--panel); border:1px solid var(--line); border-radius:14px; padding:clamp(10px,2.5vw,20px) }
  strong { display:block; font-size:clamp(18px,4.4vw,36px); letter-spacing:-.04em }
  section { margin:12px 0; scroll-margin:12px }
  svg { display:block; width:100%; margin:14px 0 4px; color:var(--signal) }
  button { background:var(--ink); color:var(--bg); font:inherit; padding:7px 12px; border:0; border-radius:20px; cursor:pointer }
  .scroll { overflow:auto; margin:8px 0 }
  table { border-collapse:collapse; width:100%; white-space:nowrap }
  td, th { padding:10px 6px; border-bottom:1px solid var(--line); text-align:right }
  td:first-child, th:first-child { text-align:left }
  @media (max-width:390px) { .metrics { grid-template-columns:1fr } article { display:flex; align-items:center; justify-content:space-between } }
</style>
</head>
<body>
<main id="overview">
  <header>
    <div><b>HELIOS / ${t('模拟数据', 'Sample data')}</b><h1>${t('边缘推理观测台', 'Edge inference')}</h1></div>
    <a href="#interactive-demo">${t('查看节点延迟', 'Inspect nodes')} ↓</a>
  </header>
  <div class="metrics">
    <article>${t('吞吐量', 'Throughput')}<strong>8,000</strong><small>tokens/s</small></article>
    <article>${t('首词延迟', 'First token')}<strong>23.8</strong><small>p95 · ms</small></article>
    <article>${t('缓存命中', 'Cache hits')}<strong>94.2%</strong><small>KV cache</small></article>
  </div>
  <section>
    <div class="line"><h2>${t('生成速率', 'Token throughput')}</h2><b>+25% · 1 h</b></div>
    <svg viewBox="0 0 600 156" role="img" aria-label="${t('每秒生成量从 6400 增至 8000', 'Throughput grew from 6,400 to 8,000 tokens per second')}">
      <defs><linearGradient id="wash" x2="0" y2="1">
        <stop stop-color="currentColor" stop-opacity=".3"/><stop offset="1" stop-color="currentColor" stop-opacity="0"/>
      </linearGradient></defs>
      <path d="M0 20H600M0 76H600M0 132H600" stroke="var(--line)" stroke-dasharray="5 5"/>
      <path d="M4 132L55 98 91 110 160 71 211 82 248 48 316 73 377 56 426 68 460 28 530 42 594 20" fill="none" stroke="currentColor" stroke-width="4" stroke-linejoin="round"/>
      <path d="M4 132L55 98 91 110 160 71 211 82 248 48 316 73 377 56 426 68 460 28 530 42 594 20V156H4Z" fill="url(#wash)"/>
      <circle cx="594" cy="20" r="6" fill="currentColor"/>
    </svg>
    <div class="line"><small>09:00 · 6,400</small><small>10:00 · 8,000</small></div>
  </section>
  <section id="interactive-demo">
    <div class="line">
      <h2>${t('节点延迟', 'Node latency')}</h2>
      <button id="btn" aria-pressed="false">${t('只看超时节点', 'Above budget')} · &gt; 25 ms</button>
    </div>
    <div class="scroll">
      <table>
        <thead><tr><th>${t('节点', 'Pool')}</th><th>tokens/s</th><th>p95 (ms)</th><th>${t('命中率', 'Hit rate')}</th></tr></thead>
        <tbody>
          <tr><td>Tokyo</td><td>2,600</td><td>18.4</td><td>97%</td></tr>
          <tr><td>Singapore</td><td>2,200</td><td>22.0</td><td>94%</td></tr>
          <tr><td>Frankfurt</td><td>1,800</td><td>26.7</td><td>93%</td></tr>
          <tr><td>Oregon</td><td>1,400</td><td>28.1</td><td>91%</td></tr>
        </tbody>
      </table>
    </div>
    <div class="line"><output id="count" aria-live="polite"></output><a href="#overview">↑ ${t('返回概览', 'Overview')}</a></div>
  </section>
</main>
<script>
  const button = document.getElementById('btn');
  const rows = [...document.querySelectorAll('tbody tr')];
  function filter(active) {
    button.setAttribute('aria-pressed', String(active));
    rows.forEach(row => { row.hidden = active && Number(row.cells[2].textContent) <= 25; });
    const visible = rows.filter(row => !row.hidden).length;
    document.getElementById('count').textContent = visible + ' / ' + rows.length + ' ${t('个节点', 'pools')}';
  }
  button.onclick = () => filter(button.getAttribute('aria-pressed') !== 'true');
  filter(false);
</script>
</body>
</html>`;

    case 'markdown':
      return String.raw`# ${t('RFC · 缩短长上下文的首词延迟', 'RFC · Faster first tokens')}

${t('对 8,192 个输入词元复用前缀缓存。每层有 $h=16$ 个头，每个头的宽度为 $d_k=64$。', 'Reuse the prefix cache for an 8,192-token prompt with $h=16$ heads of width $d_k=64$ per layer.')}

> [!IMPORTANT]
> ${t('只有模型版本、词元序列和位置编码完全一致，才能复用键值对。', 'Reuse keys and values only when model revision, token sequence and position encoding all match.')}

## ${t('对照实验', 'Replay benchmark')}

${t('示例数据取自同一组 1,000 次请求的模拟回放。', 'Illustrative data for the same 1,000 simulated requests.')}

| ${t('策略', 'Policy')} | p50 | p95 | ${t('命中率', 'Hits')} |
| :--- | ---: | ---: | ---: |
| ${t('无缓存', 'Cold')} | 42 ms | 83 ms | 0% |
| LRU | 21 ms | 49 ms | 62% |
| ${t('前缀树', 'Radix')} | **12 ms** | **28 ms** | **91%** |

## ${t('注意力与误差', 'Attention and error')}

$$
\operatorname{Attention}(Q,K,V)=
\operatorname{softmax}\!\left(\frac{QK^\top}{\sqrt{d_k}}\right)V
$$

${t('下式展示两个词元的因果掩码。用累计误差 $E(T)$ 检查近似输出。', 'Mask future tokens with $M$ and measure accumulated error $E(T)$ against the full run.')}

$$
M=\begin{pmatrix}0&-\infty\\0&0\end{pmatrix}
\qquad E(T)=\int_0^T \|y(t)-\hat y(t)\|_2^2\,dt
$$

## ${t('键值缓存预算', 'KV memory budget')}

~~~ts
function cacheBytes(tokens: number, layers: number) {
  const heads = 16, width = 64, bytes = 2;
  return 2 * tokens * layers * heads * width * bytes;
}
~~~

- [x] ${t('核算 32 层的 FP16 缓存占用（1 GiB）', 'Check the FP16 footprint for 32 layers (1 GiB)')}
- [x] ${t('验证 p95 低于 30 ms', 'Verify p95 stays below 30 ms')}
- [ ] ${t('回放模型版本切换时的缓存失效过程', 'Replay invalidation across model revisions')}`;

    case 'svg':
      return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 900 600" width="900" height="600" role="img">
  <title>${t('本地检索引擎分层剖面', 'Local search engine · exploded view')}</title>
  <defs>
    <linearGradient id="slate" x1="0" x2="1" y1="0" y2="1">
      <stop stop-color="#445774"/><stop offset="1" stop-color="#182339"/>
    </linearGradient>
    <linearGradient id="glass" x1="0" x2="0.9" y1="1" y2="0">
      <stop stop-color="#6bc9c7"/><stop offset="1" stop-color="#d6f4ec"/>
    </linearGradient>
    <pattern id="grid" width="32" height="32" patternUnits="userSpaceOnUse">
      <circle cx="2" cy="2" r="1.2" fill="#9faab6"/>
    </pattern>
  </defs>
  <rect width="900" height="600" rx="22" fill="#f4f4f1"/>
  <rect x="36" y="110" width="522" height="432" fill="url(#grid)"/>
  <g font-family="system-ui, sans-serif" fill="#182339">
    <text x="46" y="73" font-size="32" font-weight="700">${t('本地检索 · 分层剖面', 'Local search stack')}</text>
    <text x="852" y="70" text-anchor="end" font-size="17" letter-spacing="2">AEXUS / INDEX</text>
    <path d="M46 96H854M46 550H854" stroke="#a1aab2"/>
    <path d="M90 191V436M306 122V508M522 191V436" stroke="#6b7786" stroke-width="2" stroke-dasharray="5 7"/>
${[
        [430, '#202c42', 'url(#slate)', 'SQLite · WAL', t('持久化文档与变更', 'Documents and commits')],
        [310, '#157975', 'url(#glass)', 'FTS5', t('倒排索引与相关度排序', 'Postings and ranking')],
        [190, '#b2bbc6', '#ffffff', t('工作区查询', 'Workspace query'), t('分词与范围过滤', 'Tokens and scope')],
      ].map(([y, edge, face, title, detail]) => `    <g transform="translate(306 ${y})">
      <path d="M-216 0L0 68 216 0V14L0 82 -216 14Z" fill="${edge}"/>
      <path d="M-216 0L0 -68 216 0 0 68Z" fill="${face}" stroke="${edge}" stroke-width="2"/>
      <path d="M-114 0L0 -36 114 0 0 36Z" fill="none" stroke="${y === 430 ? '#9cb2cd' : '#40747b'}" stroke-width="2"/>
      <path d="M-30 0L0 -10 30 0 0 10Z" fill="#e89b30"/>
      <path d="M216 0H276" stroke="#42526b" stroke-width="2"/>
      <circle cx="276" r="4" fill="#182339"/>
      <text x="296" y="-6" font-size="23" font-weight="700">${title}</text>
      <text x="296" y="22" font-size="17" fill="#516077">${detail}</text>
    </g>`).join('\n')}
    <text x="46" y="581" font-size="16" fill="#516077">${t('查询 → 索引 → 存储', 'Query → Index → Storage')}</text>
  </g>
</svg>`;

    case 'latex':
      return String.raw`\title{${t('二次模型的最优固定步长', 'Optimal steps for a quadratic model')}}

\begin{abstract}
${t('我们用二维二次函数说明曲率如何限制梯度下降步长，并求出使最慢方向收敛最快的固定步长。', 'A two-dimensional example shows how curvature limits gradient descent. We minimize the worst contraction across the two principal directions.')}
\end{abstract}

\section{${t('模型与曲率', 'Model and curvature')}}

${t('设 $x=(u,v)^\\top\\in\\mathbb{R}^2$，目标函数为', 'For $x=(u,v)^\\top\\in\\mathbb{R}^2$, take')}

\begin{equation}
f(x)=2u^2+uv+2v^2.
\end{equation}

${t('海森矩阵的特征值是 $3$ 与 $5$，故唯一极小点为 $x^*=0$。', 'The Hessian has eigenvalues $3$ and $5$, so the unique minimizer is $x^*=0$.')}

\begin{equation}
H=\nabla^2 f=\begin{pmatrix}4&1\\1&4\end{pmatrix},
\quad 3I\preceq H\preceq 5I.
\end{equation}

\begin{theorem}
${t('令 $x_{k+1}=x_k-\\eta\\nabla f(x_k)$。最优固定步长为 $\\eta=1/4$，此时', 'For $x_{k+1}=x_k-\\eta\\nabla f(x_k)$, the optimal constant step is $\\eta=1/4$, giving')}

\begin{equation}
\|x_k\|_2 \le 4^{-k}\|x_0\|_2.
\end{equation}
\end{theorem}

\begin{proof}
${t('对称矩阵可正交对角化。沿两个主方向分解迭代，即得', 'Diagonalize the symmetric Hessian in an orthonormal basis. The iteration satisfies')}

\begin{align*}
x_{k+1} &= (I-\eta H)x_k,\\
\rho(\eta)&=\|I-\eta H\|_2\\
&=\max\{|1-3\eta|,|1-5\eta|\}.
\end{align*}

${t('当 $1-3\\eta=5\\eta-1$ 时，两项的最大值最小，等于 $1/4$。逐次应用即证。', 'Balancing $1-3\\eta=5\\eta-1$ minimizes the maximum at $1/4$. Iterate the bound to conclude.')} $\square$
\end{proof}`;

    case 'slides':
      return String.raw`# ${t('离线检索的延迟预算', 'Search without a network')}

**${t('工程评审 · 本地索引', 'Design review · Local indexing')}**

> ${t('目标是在十万篇笔记中，把检索的 p95 控制在 50 ms 以内。', 'Target a search p95 below 50 ms across 100,000 notes.')}

---

## ${t('架构取舍', 'Architecture trade-offs')}

| ${t('方案', 'Approach')} | ${t('读取', 'Read path')} | ${t('写入成本', 'Write cost')} |
| --- | --- | --- |
| ${t('全表扫描', 'Scan')} | ${t('逐篇比对', 'All rows')} | ${t('仅正文', 'Body only')} |
| FTS5 | ${t('倒排列表', 'Postings')} | ${t('同步索引', 'Index update')} |
| FTS5 + WAL | ${t('快照读取', 'Snapshot')} | ${t('追加日志', 'Log append')} |

---

## ${t('一次查询的预算', 'Budget per query')}

${t('按串行阶段分配时间，预留 $5\\,\\mathrm{ms}$ 余量。', 'Split the serial work and reserve $5\\,\\mathrm{ms}$ of headroom.')}

$$
\begin{aligned}
T &= T_{\rm parse}+T_{\rm rank}+T_{\rm paint}\\
  &= (3+24+18)\,\mathrm{ms}=45\,\mathrm{ms}
\end{aligned}
$$

---

## ${t('验证计划', 'Validation plan')}

- [x] ${t('建立十万篇文档的离线样本', 'Build a local corpus of 100k notes')}
- [x] ${t('比较冷启动与热缓存', 'Compare cold and warm caches')}
- [ ] ${t('回放批量写入期间的查询', 'Replay queries during bulk edits')}
- [ ] ${t('测量端到端 p95', 'Measure end-to-end p95')}

---

## ${t('评审结论', 'Key takeaways')}

**${t('用 FTS5 检索，在同一事务中更新正文和索引。', 'Use FTS5 and commit text with its index.') }**

> ${t('发版前在真实设备上测量完整查询路径，不能直接相加各阶段的 p95。', 'Measure the full path on device. Individual stage percentiles do not add up.')}`;

    case 'data':
      return JSON.stringify({
        workspace: t('北辰 · 研发工作区', 'Polaris · Engineering'),
        version: '2.2.1',
        snapshot: { sample: true, capturedAt: '2026-12-24T08:00:00Z', intervalSec: 300 },
        metrics: {
          notes: 12840, pages: 312, diagrams: 86, queries: 2400,
          searchMs: { p50: 6.4, p95: 23.8, p99: 41.2 },
          index: { engine: 'FTS5', sizeMiB: 38.6, pending: 0, lastError: null },
        },
        storage: { engine: 'SQLite', journal: 'WAL', localOnly: true, busyTimeoutMs: 2500 },
        features: { livePreview: true, math: true, inlineDatabase: true, remoteTelemetry: false },
        regions: [
          { region: 'ap-northeast', queries: 1200, p95Ms: 18.4, cacheHit: 0.97 },
          { region: 'eu-central', queries: 740, p95Ms: 26.7, cacheHit: 0.93 },
          { region: 'us-west', queries: 460, p95Ms: 28.1, cacheHit: 0.91 },
        ],
        views: [
          { id: 'notes', label: t('笔记与页面', 'Notes & Pages'), formats: STUDIO_PAGE_SPECS.map(spec => spec.kind) },
          { id: 'pad', label: t('画板', 'Pad'), formats: ['drawio', 'sequence', 'architecture', 'er'] },
          { id: 'map', label: t('导图', 'Map'), formats: ['topology', 'mindmap'] },
        ],
      }, null, 2);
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
