export type PadCodeDiagramType =
  | 'sequence'
  | 'architecture'
  | 'flowchart'
  | 'dfd'
  | 'usecase'
  | 'class'
  | 'er'
  | 'state'
  | 'c4'
  | 'requirement'
  | 'git'
  | 'gantt'
  | 'timeline'
  | 'packet'
  | 'mindmap'
  | 'block'
  | 'journey'
  | 'quadrant'
  | 'xychart'
  | 'sankey'
  | 'pie'
  | 'graphviz'
  | 'plantuml'
  | 'd2'
  | 'markdown'
  | 'svg';

export type PadDiagramCategory = 'se' | 'engines' | 'data';

export type PadDiagramEngine = 'mermaid' | 'dfd' | 'usecase' | 'markdown' | 'graphviz' | 'plantuml' | 'd2' | 'svg';

export interface PadSupportedLanguageInfo {
  engine: PadDiagramEngine;
  sampleType: PadCodeDiagramType;
  shortLabel: string;
  labelZh: string;
  labelEn: string;
  accentHex: string;
  fenceHint: string;
  triggersZh: string;
  triggersEn: string;
  coverageZh: string;
  coverageEn: string;
}

export const PAD_SUPPORTED_LANGUAGES: readonly PadSupportedLanguageInfo[] = [
  {
    engine: 'mermaid',
    sampleType: 'sequence',
    shortLabel: 'Mermaid',
    labelZh: 'Mermaid 全套图表',
    labelEn: 'Mermaid Full Suite',
    accentHex: '#2563EB',
    fenceHint: '```mermaid',
    triggersZh: 'sequenceDiagram / flowchart / architecture-beta / classDiagram / erDiagram / stateDiagram-v2 / C4Context / gitGraph / gantt / mindmap / timeline / packet / block / xychart / quadrant / sankey / pie / journey / requirement',
    triggersEn: 'sequenceDiagram / flowchart / architecture-beta / classDiagram / erDiagram / stateDiagram-v2 / C4Context / gitGraph / gantt / mindmap / timeline / packet / block / xychart / quadrant / sankey / pie / journey / requirement',
    coverageZh: '时序、架构、流程、类图、ER、状态机、C4、Git、甘特、导图、统计等 19 类',
    coverageEn: '19 types: Sequence, Architecture, Flow, Class, ER, State, C4, Git, Gantt & Charts',
  },
  {
    engine: 'dfd',
    sampleType: 'dfd',
    shortLabel: 'DFD',
    labelZh: 'DFD 数据流图',
    labelEn: 'Data Flow Diagram (DFD)',
    accentHex: '#0D9488',
    fenceHint: '```dfd',
    triggersZh: 'dfd · entity / process / store / A -> B : 数据流',
    triggersEn: 'dfd · entity / process / store / A -> B : flow',
    coverageZh: '标准 Gane-Sarson 外部实体、编号处理过程、开口数据存储与流向',
    coverageEn: 'Authentic Gane-Sarson external entities, numbered processes & open data stores',
  },
  {
    engine: 'markdown',
    sampleType: 'markdown',
    shortLabel: 'Markdown',
    labelZh: 'Markdown + LaTeX',
    labelEn: 'Markdown + KaTeX',
    accentHex: '#6366F1',
    fenceHint: '```markdown',
    triggersZh: '# 标题 · $$公式$$ · $行内公式$ · | GFM 表格 | · ```代码块',
    triggersEn: '# Heading · $$Math$$ · $inline$ · | GFM Table | · ```code',
    coverageZh: '支持标题、KaTeX 数学公式、GFM 表格、任务列表、引用与代码块高清卡片导出',
    coverageEn: 'Headings, KaTeX math, GFM tables, task lists, callouts & crisp SVG/PNG export',
  },
  {
    engine: 'graphviz',
    sampleType: 'graphviz',
    shortLabel: 'DOT',
    labelZh: 'Graphviz DOT',
    labelEn: 'Graphviz DOT',
    accentHex: '#0284C7',
    fenceHint: '```dot',
    triggersZh: 'digraph G { ... } · graph G { ... } · // engine: dot|neato|circo',
    triggersEn: 'digraph G { ... } · graph G { ... } · // engine: dot|neato|circo',
    coverageZh: '离线 WASM Graphviz 引擎：有向/无向图、编译器流水线、控制流图与子图集群',
    coverageEn: 'Offline WASM Graphviz: directed/undirected graphs, CFGs & nested clusters',
  },
  {
    engine: 'plantuml',
    sampleType: 'plantuml',
    shortLabel: 'PlantUML',
    labelZh: 'PlantUML',
    labelEn: 'PlantUML',
    accentHex: '#059669',
    fenceHint: '```plantuml',
    triggersZh: '@startuml ... @enduml · @startmindmap · @startwbs',
    triggersEn: '@startuml ... @enduml · @startmindmap · @startwbs',
    coverageZh: '离线支持时序、用例、类图、状态机、组件部署与思维导图语法',
    coverageEn: 'Offline Sequence, Use Case, Class, State, Component & Mindmap transpilation',
  },
  {
    engine: 'd2',
    sampleType: 'd2',
    shortLabel: 'D2',
    labelZh: 'D2 架构语言',
    labelEn: 'D2 Language',
    accentHex: '#7C3AED',
    fenceHint: '```d2',
    triggersZh: 'direction: right · container { a -> b } · db.shape: cylinder',
    triggersEn: 'direction: right · container { a -> b } · db.shape: cylinder',
    coverageZh: '声明式现代架构语法：嵌套分层容器、数据库圆柱、决策菱形与连接标注',
    coverageEn: 'Declarative architecture containers, cylinders, diamonds & labeled connectors',
  },
  {
    engine: 'usecase',
    sampleType: 'usecase',
    shortLabel: 'UML',
    labelZh: 'UML 用例图',
    labelEn: 'UML Use Case DSL',
    accentHex: '#9333EA',
    fenceHint: '```usecase',
    triggersZh: 'usecaseDiagram · system / actor / usecase / ..> : <<include>>',
    triggersEn: 'usecaseDiagram · system / actor / usecase / ..> : <<include>>',
    coverageZh: '标准 UML 参与者小人、系统边界框、椭圆用例与 «include»/«extend» 虚线弧',
    coverageEn: 'Authentic UML actors, system boundary, ovals & «include»/«extend» arcs',
  },
  {
    engine: 'svg',
    sampleType: 'svg',
    shortLabel: 'SVG',
    labelZh: '原生 SVG 矢量',
    labelEn: 'Raw SVG Vector',
    accentHex: '#D97706',
    fenceHint: '```svg',
    triggersZh: '<svg xmlns="..." viewBox="...">...</svg>',
    triggersEn: '<svg xmlns="..." viewBox="...">...</svg>',
    coverageZh: '直接粘贴或手写任意 SVG 矢量代码，安全净化并支持缩放与 2x PNG 导出',
    coverageEn: 'Sanitized direct <svg> rendering with pan/zoom and 2x PNG raster export',
  },
];

export interface PadCodeDiagramSpec {
  type: PadCodeDiagramType;
  category: PadDiagramCategory;
  engine: PadDiagramEngine;
  labelZh: string;
  labelEn: string;
  defaultTitleZh: string;
  defaultTitleEn: string;
  descZh: string;
  descEn: string;
  accentHex: string;
  snippets: Array<{ labelZh: string; labelEn: string; code: string }>;
}

export interface PadQuickCreatePreset {
  id: 'se' | 'plan' | 'charts' | 'blank';
  diagramType: PadCodeDiagramType;
  blank?: boolean;
  separated?: boolean;
  labelZh: string;
  labelEn: string;
  titleZh: string;
  titleEn: string;
  hintZh: string;
  hintEn: string;
}

export const PAD_QUICK_CREATE_PRESETS: readonly PadQuickCreatePreset[] = [
  {
    id: 'se',
    diagramType: 'sequence',
    labelZh: '软件工程图',
    labelEn: 'Software Engineering',
    titleZh: '软件工程图',
    titleEn: 'Software Engineering',
    hintZh: '时序 / 架构 / 流程 / DFD 数据流 / 类图 / ER / 状态机 / 用例 / C4',
    hintEn: 'Sequence, Architecture, Flow, DFD, Class, ER, State, Use Case & C4',
  },
  {
    id: 'plan',
    diagramType: 'mindmap',
    labelZh: '思维导图与规划',
    labelEn: 'Mind Map & Planning',
    titleZh: '思维导图与规划',
    titleEn: 'Mind Map & Planning',
    hintZh: '思维导图 / 甘特图 / 时间轴 / 用户旅程 / 协议帧结构',
    hintEn: 'Mind Map, Gantt, Timeline, User Journey & Protocol Packet',
  },
  {
    id: 'charts',
    diagramType: 'xychart',
    labelZh: '数据与文档卡片',
    labelEn: 'Data Charts & Docs',
    titleZh: '数据与文档可视化',
    titleEn: 'Data & Document Visual',
    hintZh: '柱折线图 / 环形饼图 / 象限矩阵 / 桑基流向 / Markdown+LaTeX / SVG',
    hintEn: 'XY Chart, Donut Pie, Quadrant, Sankey, Markdown+LaTeX & Raw SVG',
  },
  {
    id: 'blank',
    diagramType: 'flowchart',
    blank: true,
    separated: true,
    labelZh: '空白代码图（粘贴即渲染）',
    labelEn: 'Blank Code Diagram (Auto-Detect)',
    titleZh: '代码图表',
    titleEn: 'Code Diagram',
    hintZh: '自动识别 Mermaid / Markdown / DFD / DOT / PlantUML / D2 / UML / SVG',
    hintEn: 'Auto-detects Mermaid, Markdown, DFD, DOT, PlantUML, D2, UML & SVG',
  },
];

export const PAD_DIAGRAM_CATEGORIES: readonly { id: PadDiagramCategory; labelZh: string; labelEn: string; tagZh: string; tagEn: string }[] = [
  { id: 'se', labelZh: '软件工程', labelEn: 'Software Engineering', tagZh: '时序 · 架构 · UML · DFD', tagEn: 'Sequence · Arch · UML · DFD' },
  { id: 'engines', labelZh: '多引擎与文档语法', labelEn: 'Multi-Engine & Markdown', tagZh: 'Markdown · DOT · PlantUML · D2 · SVG', tagEn: 'Markdown · DOT · PlantUML · D2 · SVG' },
  { id: 'data', labelZh: '导图、规划与数据', labelEn: 'Mind Map, Planning & Data', tagZh: '出版级矢量渲染', tagEn: 'Publication-Grade Vector' },
];

export const PAD_CODE_DIAGRAM_SPECS: readonly PadCodeDiagramSpec[] = [
  {
    type: 'sequence',
    category: 'se',
    engine: 'mermaid',
    labelZh: '时序图',
    labelEn: 'Sequence Diagram',
    defaultTitleZh: '时序图',
    defaultTitleEn: 'Sequence Diagram',
    descZh: '描述对象/服务之间的时间顺序消息交互',
    descEn: 'Time-ordered message interactions across participants',
    accentHex: '#2563EB',
    snippets: [
      { labelZh: '+ 异步调用', labelEn: '+ Async Call', code: '\n  Client->>Server: Request()\n  Server-->>Client: 200 OK' },
      { labelZh: '+ 条件分支', labelEn: '+ Alt Branch', code: '\n  alt Valid\n    Server-->>Client: Success\n  else Invalid\n    Server-->>Client: 401 Unauthorized\n  end' },
    ],
  },
  {
    type: 'architecture',
    category: 'se',
    engine: 'mermaid',
    labelZh: '架构图',
    labelEn: 'Architecture Diagram',
    defaultTitleZh: '系统架构图',
    defaultTitleEn: 'System Architecture',
    descZh: '分层微服务、网关、消息队列与存储拓扑',
    descEn: 'Layered services, gateway, queue & storage topology',
    accentHex: '#0D9488',
    snippets: [
      { labelZh: '+ 子域分层', labelEn: '+ Layer Group', code: '\n  group workers(cloud)[Workers]\n  service indexer(server)[Indexer] in workers' },
      { labelZh: '+ 数据库节点', labelEn: '+ Database', code: '\n  service store(database)[PostgreSQL]' },
    ],
  },
  {
    type: 'flowchart',
    category: 'se',
    engine: 'mermaid',
    labelZh: '流程图',
    labelEn: 'Flowchart',
    defaultTitleZh: '流程图',
    defaultTitleEn: 'Flowchart',
    descZh: '业务流程、算法分支与决策路径',
    descEn: 'Process steps, decisions & execution paths',
    accentHex: '#D97706',
    snippets: [
      { labelZh: '+ 判断菱形', labelEn: '+ Decision', code: '\n  Check{Condition?}\n  Check -->|Yes| NextStep[Continue]\n  Check -->|No| Fallback[Handle Error]' },
    ],
  },
  {
    type: 'dfd',
    category: 'se',
    engine: 'dfd',
    labelZh: 'DFD 数据流图',
    labelEn: 'Data Flow Diagram (DFD)',
    defaultTitleZh: '数据流图 (DFD)',
    defaultTitleEn: 'Data Flow Diagram (DFD)',
    descZh: '标准 Gane-Sarson 外部实体、编号处理过程与开口数据存储',
    descEn: 'Authentic Gane-Sarson external entities, numbered processes & open data stores',
    accentHex: '#0D9488',
    snippets: [
      { labelZh: '+ 处理过程', labelEn: '+ Process', code: '\n  process P4 "4.0" "Audit Log"' },
      { labelZh: '+ 数据存储', labelEn: '+ Data Store', code: '\n  store D3 "Audit DB"' },
      { labelZh: '+ 数据流', labelEn: '+ Flow', code: '\n  P3 -> D3 : record event' },
    ],
  },
  {
    type: 'usecase',
    category: 'se',
    engine: 'usecase',
    labelZh: '用例图',
    labelEn: 'Use Case Diagram',
    defaultTitleZh: 'UML 用例图',
    defaultTitleEn: 'UML Use Case Diagram',
    descZh: '标准 UML 参与者小人、系统边界、用例椭圆与包含/扩展关系',
    descEn: 'UML actors, system boundary, use-case ovals & include/extend',
    accentHex: '#7C3AED',
    snippets: [
      { labelZh: '+ 参与者', labelEn: '+ Actor', code: '\n  actor A3 "External Service" right' },
      { labelZh: '+ 用例椭圆', labelEn: '+ Use Case', code: '\n  usecase UC8 "Export Report"' },
      { labelZh: '+ 包含关系', labelEn: '+ <<include>>', code: '\n  UC1 ..> UC3 : <<include>>' },
    ],
  },
  {
    type: 'class',
    category: 'se',
    engine: 'mermaid',
    labelZh: '类图',
    labelEn: 'Class Diagram',
    defaultTitleZh: 'UML 类图',
    defaultTitleEn: 'UML Class Diagram',
    descZh: '类结构、接口、继承、组合与方法签名',
    descEn: 'Classes, interfaces, inheritance & composition',
    accentHex: '#4F46E5',
    snippets: [
      { labelZh: '+ 新类定义', labelEn: '+ Class', code: '\n  class Service {\n    +String id\n    +execute() Result\n  }' },
    ],
  },
  {
    type: 'er',
    category: 'se',
    engine: 'mermaid',
    labelZh: 'ER 数据库图',
    labelEn: 'ER Diagram',
    defaultTitleZh: 'ER 数据库关系图',
    defaultTitleEn: 'ER Database Diagram',
    descZh: '数据表字段、主外键与基数关系建模',
    descEn: 'Database entities, keys & cardinality',
    accentHex: '#0284C7',
    snippets: [
      { labelZh: '+ 新数据表', labelEn: '+ Entity', code: '\n  NOTE ||--o{ COMMENT : receives\n  COMMENT {\n    uuid id PK\n    uuid note_id FK\n    string body\n  }' },
    ],
  },
  {
    type: 'state',
    category: 'se',
    engine: 'mermaid',
    labelZh: '状态机图',
    labelEn: 'State Diagram',
    defaultTitleZh: '状态机图',
    defaultTitleEn: 'State Machine Diagram',
    descZh: '有限状态机、生命周期流转与复合状态',
    descEn: 'Finite state transitions & composite states',
    accentHex: '#EA580C',
    snippets: [
      { labelZh: '+ 状态转换', labelEn: '+ Transition', code: '\n  Live --> Paused : pause' },
    ],
  },
  {
    type: 'c4',
    category: 'se',
    engine: 'mermaid',
    labelZh: 'C4 系统架构图',
    labelEn: 'C4 Architecture',
    defaultTitleZh: 'C4 系统上下文图',
    defaultTitleEn: 'C4 System Context Diagram',
    descZh: 'C4 标准的上下文与容器级软件架构视图',
    descEn: 'C4 Context & Container software architecture',
    accentHex: '#0F766E',
    snippets: [
      { labelZh: '+ 容器组件', labelEn: '+ Container', code: '\n  Container(worker, "Background Worker", "Rust", "Runs async indexing")' },
    ],
  },
  {
    type: 'requirement',
    category: 'se',
    engine: 'mermaid',
    labelZh: '需求追溯图',
    labelEn: 'Requirement Diagram',
    defaultTitleZh: 'SysML 需求图',
    defaultTitleEn: 'Requirement Diagram',
    descZh: '软件需求分解、验证关系与风险等级',
    descEn: 'Requirements traceability & verification links',
    accentHex: '#9333EA',
    snippets: [],
  },
  {
    type: 'git',
    category: 'se',
    engine: 'mermaid',
    labelZh: 'Git 分支图',
    labelEn: 'Git Graph',
    defaultTitleZh: 'Git 分支工作流',
    defaultTitleEn: 'Git Branch Graph',
    descZh: '主干开发、特性分支、合并与发布标签',
    descEn: 'Branches, commits, merges & release tags',
    accentHex: '#B45309',
    snippets: [
      { labelZh: '+ 新分支提交', labelEn: '+ Branch', code: '\n  branch docs\n  checkout docs\n  commit id: "manual"\n  checkout main\n  merge docs' },
    ],
  },
  {
    type: 'gantt',
    category: 'data',
    engine: 'mermaid',
    labelZh: '甘特图',
    labelEn: 'Gantt Chart',
    defaultTitleZh: '项目甘特图',
    defaultTitleEn: 'Project Gantt Chart',
    descZh: '研发排期、阶段里程碑与任务依赖',
    descEn: 'Project milestones, durations & dependencies',
    accentHex: '#059669',
    snippets: [],
  },
  {
    type: 'timeline',
    category: 'data',
    engine: 'mermaid',
    labelZh: '时间轴',
    labelEn: 'Timeline',
    defaultTitleZh: '产品路线时间轴',
    defaultTitleEn: 'Roadmap Timeline',
    descZh: '版本演进、里程碑与事件编年',
    descEn: 'Chronological roadmap & milestone timeline',
    accentHex: '#0891B2',
    snippets: [],
  },
  {
    type: 'packet',
    category: 'data',
    engine: 'mermaid',
    labelZh: '协议数据包图',
    labelEn: 'Packet Diagram',
    defaultTitleZh: '网络协议帧结构',
    defaultTitleEn: 'Network Packet Layout',
    descZh: '按比特位精确展示网络/二进制协议头部',
    descEn: 'Bit-level binary & network protocol header',
    accentHex: '#4338CA',
    snippets: [],
  },
  {
    type: 'block',
    category: 'se',
    engine: 'mermaid',
    labelZh: '组件框图',
    labelEn: 'Component Block Diagram',
    defaultTitleZh: '系统模块框图',
    defaultTitleEn: 'System Block Diagram',
    descZh: '网格对齐的硬件/系统结构模块布局',
    descEn: 'Grid-aligned hardware & system block layout',
    accentHex: '#6D28D9',
    snippets: [],
  },
  {
    type: 'mindmap', category: 'data', engine: 'mermaid',
    labelZh: '思维导图', labelEn: 'Mind Map',
    defaultTitleZh: '产品思维导图', defaultTitleEn: 'Product Mind Map',
    descZh: '以中心主题组织分支', descEn: 'Organize topics around a central idea',
    accentHex: '#0D9488', snippets: [],
  },
  {
    type: 'journey',
    category: 'data',
    engine: 'mermaid',
    labelZh: '用户旅程图',
    labelEn: 'User Journey',
    defaultTitleZh: '用户旅程图',
    defaultTitleEn: 'User Journey Map',
    descZh: '用户全链路触点与体验满意度评分',
    descEn: 'End-to-end UX touchpoints & satisfaction',
    accentHex: '#DB2777',
    snippets: [],
  },
  {
    type: 'quadrant',
    category: 'data',
    engine: 'mermaid',
    labelZh: '象限分析图',
    labelEn: 'Quadrant Chart',
    defaultTitleZh: '四象限优先级图',
    defaultTitleEn: 'Priority Quadrant Chart',
    descZh: '优先级矩阵、竞品定位与投入产出评估',
    descEn: 'Priority matrix & impact-vs-effort quadrants',
    accentHex: '#CA8A04',
    snippets: [],
  },
  {
    type: 'xychart',
    category: 'data',
    engine: 'mermaid',
    labelZh: '折线 / 柱状图',
    labelEn: 'XY Chart',
    defaultTitleZh: '趋势柱折线图',
    defaultTitleEn: 'XY Bar & Line Chart',
    descZh: '指标增长趋势、对比柱状与折线叠加',
    descEn: 'Bar and line charts for quantitative metrics',
    accentHex: '#2563EB',
    snippets: [],
  },
  {
    type: 'sankey',
    category: 'data',
    engine: 'mermaid',
    labelZh: '桑基流向图',
    labelEn: 'Sankey Diagram',
    defaultTitleZh: '流量桑基图',
    defaultTitleEn: 'Sankey Flow Diagram',
    descZh: '资源分配、漏斗转化与流量去向比例',
    descEn: 'Proportional flows across stages & resources',
    accentHex: '#16A34A',
    snippets: [],
  },
  {
    type: 'pie',
    category: 'data',
    engine: 'mermaid',
    labelZh: '环形 / 饼图',
    labelEn: 'Donut / Pie Chart',
    defaultTitleZh: '占比分布图',
    defaultTitleEn: 'Distribution Chart',
    descZh: '占比结构与分类统计可视化',
    descEn: 'Proportional breakdown donut & pie chart',
    accentHex: '#E11D48',
    snippets: [],
  },
  {
    type: 'graphviz',
    category: 'engines',
    engine: 'graphviz',
    labelZh: 'Graphviz DOT',
    labelEn: 'Graphviz DOT',
    defaultTitleZh: 'Graphviz 拓扑图',
    defaultTitleEn: 'Graphviz DOT Graph',
    descZh: '经典 Graphviz DOT 有向/无向图、依赖树、CFG 与论文架构图',
    descEn: 'Offline Graphviz DOT directed/undirected graphs, CFGs & paper figures',
    accentHex: '#2563EB',
    snippets: [
      { labelZh: '+ 子图集群', labelEn: '+ Subgraph Cluster', code: '\n  subgraph cluster_new {\n    label="Module";\n    X -> Y;\n  }' },
    ],
  },
  {
    type: 'plantuml',
    category: 'engines',
    engine: 'plantuml',
    labelZh: 'PlantUML',
    labelEn: 'PlantUML',
    defaultTitleZh: 'PlantUML 图表',
    defaultTitleEn: 'PlantUML Diagram',
    descZh: '离线支持 @startuml 时序 / 用例 / 类图 / 状态 / 组件与 @startmindmap',
    descEn: 'Offline @startuml Sequence, Use Case, Class, State, Component & Mindmap',
    accentHex: '#0F766E',
    snippets: [],
  },
  {
    type: 'd2',
    category: 'engines',
    engine: 'd2',
    labelZh: 'D2 架构语言',
    labelEn: 'D2 Diagram',
    defaultTitleZh: 'D2 系统架构图',
    defaultTitleEn: 'D2 Architecture Diagram',
    descZh: '现代声明式 D2 容器与节点连接语法（支持 cylinder / diamond 等形状）',
    descEn: 'Modern declarative D2 containers, shapes & connectors',
    accentHex: '#7C3AED',
    snippets: [],
  },
  {
    type: 'markdown',
    category: 'engines',
    engine: 'markdown',
    labelZh: 'Markdown + LaTeX',
    labelEn: 'Markdown + KaTeX',
    defaultTitleZh: 'Markdown 技术文档卡',
    defaultTitleEn: 'Markdown + LaTeX Card',
    descZh: '支持标题、KaTeX 公式、GFM 表格、任务列表与代码块的高清矢量卡片',
    descEn: 'Publication-grade Markdown with KaTeX math, GFM tables, lists & code blocks',
    accentHex: '#6366F1',
    snippets: [
      { labelZh: '+ 数学公式', labelEn: '+ Math Block', code: '\n\n$$\n\\mathcal{L}(\\theta) = -\\frac{1}{N}\\sum_{i=1}^{N} y_i \\log p_\\theta(x_i)\n$$' },
      { labelZh: '+ GFM 表格', labelEn: '+ GFM Table', code: '\n\n| Metric | Baseline | New |\n| :--- | :---: | ---: |\n| Latency | 42 ms | 11 ms |' },
    ],
  },
  {
    type: 'svg',
    category: 'engines',
    engine: 'svg',
    labelZh: '原生 SVG 矢量图',
    labelEn: 'Raw SVG Vector',
    defaultTitleZh: 'SVG 矢量图',
    defaultTitleEn: 'SVG Vector Graphic',
    descZh: '直接粘贴或编辑任意 <svg> 矢量代码，实时预览并导出高清 PNG',
    descEn: 'Paste or edit raw <svg> markup with pan/zoom and 2x PNG export',
    accentHex: '#D97706',
    snippets: [],
  },
];

const SPEC_MAP = new Map<PadCodeDiagramType, PadCodeDiagramSpec>(
  PAD_CODE_DIAGRAM_SPECS.map(spec => [spec.type, spec]),
);

export function appendPadDiagramSnippet(source: string, snippet: string): string {
  // Actor and use case declarations share one identifier namespace.
  const declaration = snippet.match(/^\s*(?:actor|usecase)\s+((?:UC|A)\d+)\b/);
  if (declaration) {
    const ids = new Set(Array.from(source.matchAll(/^\s*(?:actor|usecase)\s+(\w+)/gim), m => m[1]));
    const prefix = declaration[1].replace(/\d+$/, '');
    let index = 1;
    while (ids.has(prefix + index)) index++;
    snippet = snippet.replace(declaration[1], prefix + index);
  }
  return source + snippet;
}

export function getPadDiagramSpec(type: string | null | undefined): PadCodeDiagramSpec {
  if (type && SPEC_MAP.has(type as PadCodeDiagramType)) {
    return SPEC_MAP.get(type as PadCodeDiagramType)!;
  }
  return PAD_CODE_DIAGRAM_SPECS[0];
}

let cachedStarterSet: Set<string> | null = null;
export function isAnyStarterPadDiagramCode(text: string): boolean {
  const trimmed = text.trim();
  if (!trimmed) return true;
  if (!cachedStarterSet) {
    cachedStarterSet = new Set<string>();
    for (const spec of PAD_CODE_DIAGRAM_SPECS) {
      cachedStarterSet.add(starterPadDiagramCode(spec.type, true).trim());
      cachedStarterSet.add(starterPadDiagramCode(spec.type, false).trim());
    }
  }
  return cachedStarterSet.has(trimmed);
}

export function starterPadDiagramCode(type: PadCodeDiagramType, isChinese: boolean): string {
  const t = (zh: string, en: string) => isChinese ? zh : en;
  switch (type) {
    case 'sequence':
      return `sequenceDiagram
  autonumber
  actor User as ${t('作者', 'Author')}
  participant Client as ${t('编辑器', 'Editor')}
  participant Server as ${t('版本服务', 'Revision API')}
  participant DB as SQLite WAL
  participant Index as FTS5
  User->>Client: ${t('保存文档', 'Save document')}
  Note over Client,Server: ${t('基准版本与请求标识', 'Revision and ID')}
  Client->>Server: PUT /notes/42
  Server->>DB: ${t('检查版本', 'Check revision')}
  alt ${t('版本匹配', 'Valid revision')}
    Server->>DB: ${t('写入新版本', 'Commit snapshot')}
    DB-->>Server: ${t('提交成功', 'Committed')}
    Server-->>Client: 200 OK
    loop ${t('逐块更新', 'Per block')}
      Server->>Index: ${t('更新索引', 'Index text')}
    end
    Client-->>User: ${t('已保存', 'Saved')}
  else ${t('版本冲突', 'Conflict')}
    Server-->>Client: 409 Conflict
    Client-->>User: ${t('确认合并', 'Review merge')}
  end`;

    case 'architecture':
      return `architecture-beta
  group edge(cloud)[${t('接入层', 'Edge')}]
  group data(cloud)[${t('推理集群', 'Inference')}]
  group obs(cloud)[${t('可观测性', 'Telemetry')}]
  service api(server)[${t('网关', 'Gateway')}] in edge
  junction tap in edge
  service router(server)[${t('路由', 'Router')}] in data
  service worker(server)[${t('推理', 'Worker')}] in data
  service logs(disk)[${t('日志', 'Logs')}] in obs
  service collector(server)[${t('采集器', 'Collector')}] in obs
  service metrics(database)[${t('指标', 'Metrics')}] in obs
  api:R --> L:tap
  tap:R -[RPC]-> L:router
  router:R -[GPU]-> L:worker
  tap:B --> T:collector
  logs:R <-- L:collector
  collector:R --> L:metrics`;

    case 'mindmap':
      return `mindmap
  root((${t('发布评审', 'Launch Review')}))
    ${t('可靠性', 'Reliability')}
      ${t('故障演练', 'Failover drill')}
      ${t('恢复时间目标', 'Recovery SLA')}
      ${t('灰度回滚预案', 'Canary rollback')}
    ${t('增长体验', 'Adoption')}
      ${t('首次上手引导', 'First session')}
      ${t('次周留存分析', 'Week-2 retention')}
      ${t('核心路径转化', 'Activation funnel')}
    ${t('系统性能', 'Latency')}
      ${t('首字响应延迟', 'TTFT p95')}
      ${t('峰值并发压测', 'Peak load test')}
      ${t('端侧索引耗时', 'Local FTS5 speed')}
    ${t('单位成本', 'Unit Cost')}
      ${t('缓存命中率', 'Cache hit rate')}
      ${t('推理算力预算', 'GPU token budget')}
      ${t('存储压缩比', 'Storage overhead')}`;

    case 'flowchart':
      return `flowchart LR
  subgraph Ingress["${t('请求接入', 'Ingress')}"]
    direction TB
    Query([${t('收到请求', 'Query')}]) --> Parse[${t('解析令牌', 'Parse token')}]
    Parse --> Auth{${t('鉴权通过？', 'Authorized?')}}
    Auth -->|${t('否', 'No')}| Reject[${t('拒绝访问', 'Reject 401')}]
    Auth -->|${t('是', 'Yes')}| Key[${t('计算缓存键', 'Cache key')}]
  end
  subgraph Lookup["${t('缓存与索引', 'Cache and index')}"]
    direction TB
    Fetch[${t('读取索引', 'Fetch index')}] --> Hit{${t('命中缓存？', 'Cache hit?')}} -->|${t('是', 'Yes')}| Read[${t('读取快照', 'Read snapshot')}]
    Hit -->|${t('否', 'No')}| Embed[${t('查询向量化', 'Embed query')}]
    Embed --> Search[[${t('向量检索', 'Vector lookup')}]]
    Search --> Rank[${t('重排候选', 'Rerank results')}]
  end
  subgraph Output["${t('推理与响应', 'Inference and stream')}"]
    direction TB
    Route{${t('需要生成？', 'Generate?')}} -->|${t('是', 'Yes')}| Model[${t('模型推理', 'Run model')}]
    Model --> Encode[${t('编码结果', 'Encode')}]
    Route -->|${t('否', 'No')}| Encode
    Encode --> Reply([${t('流式响应', 'Stream answer')}])
  end
  Ingress --> Lookup --> Output`;

    case 'usecase':
      return `usecaseDiagram
  system "${t('研究资料工作台', 'Research workspace')}"
  actor U1 "${t('研究员', 'Researcher')}" left
  actor U2 "${t('审阅人', 'Reviewer')}" left
  actor A1 "${t('协作者', 'Coauthor')}" right
  actor A2 "${t('归档服务', 'Archive')}" right

  usecase UC1 "${t('导入文献', 'Import sources')}"
  usecase UC2 "${t('提取元数据', 'Extract metadata')}"
  usecase UC3 "${t('撰写报告', 'Draft report')}"
  usecase UC4 "${t('提交评审', 'Submit for review')}"
  usecase UC5 "${t('申请修订', 'Request changes')}"
  usecase UC6 "${t('归档签署版本', 'Archive signed copy')}"

  U1 -- UC1
  U1 -- UC3
  U2 -- UC4
  U2 -- UC5
  U2 -- UC6
  A1 -- UC3
  A2 -- UC6
  UC1 ..> UC2 : <<include>>
  UC5 ..> UC4 : <<extend>>`;

    case 'class':
      return `classDiagram
  class Document {
    <<abstract>>
    +UUID id
    +String title
    +save(int revision) Result
    +preview() String*
  }
  class Note {
    +Boolean locked
    +append(Block item, int index) void
  }
  class Diagram {
    +String source
    +render(Theme skin, int dpi) SVG
  }
  class MindMap {
    +String layout
    +fold(UUID topic, bool deep) void
  }
  class Block {
    +String text
    +int position
    +move(int offset) void
  }
  class Topic {
    +String label
    +add(Topic child) void
  }
  class Theme {
    +String name
    +Color ink
    +contrast() float
  }
  Document <|-- Note
  Document <|-- Diagram
  Document <|-- MindMap
  Note "1" *-- "1..*" Block : owns
  Diagram ..> Theme : uses
  MindMap "1" *-- "1..*" Topic : owns`;

    case 'er':
      return `erDiagram
  FOLDER ||--o{ NOTE : ${t('包含', 'contains')}
  NOTE ||--o{ REVISION : ${t('记录', 'records')}
  NOTE }o--o{ TAG : ${t('标记', 'tagged')}
  NOTE ||--o{ ATTACHMENT : ${t('嵌入', 'embeds')}
  NOTE {
    uuid id PK
    uuid folder_id FK
    string title
  }
  FOLDER {
    uuid id PK
    string path UK
    string name
  }
  REVISION {
    uuid id PK
    uuid note_id FK
    datetime committed_at
  }
  ATTACHMENT {
    uuid id PK
    uuid note_id FK
    string content_type
  }
  TAG {
    uuid id PK
    string display_name UK
    datetime created_at
  }`;

    case 'dfd':
      return `dfd
  title ${t('订单处理系统数据流图 (Level 1 DFD)', 'Order Processing Data Flow Diagram (Level 1 DFD)')}
  entity Customer "${t('外部用户', 'Customer')}" left
  entity Payment "${t('支付网关', 'Payment Gateway')}" right

  process P1 "1.0" "${t('校验订单', 'Validate Order')}"
  process P2 "2.0" "${t('扣款结算', 'Settle Payment')}"
  process P3 "3.0" "${t('生成履约单', 'Fulfill Order')}"

  store D1 "${t('订单数据库', 'Order Store')}"
  store D2 "${t('库存与账务', 'Inventory Ledger')}"

  Customer -> P1 : ${t('提交订单', 'Submit Order')}
  P1 -> D1 : ${t('写入草稿', 'Save Draft')}
  P1 -> P2 : ${t('有效订单', 'Verified Order')}
  P2 -> Payment : ${t('扣款请求', 'Charge Request')}
  Payment -> P2 : ${t('支付回执', 'Receipt')}
  P2 -> D2 : ${t('扣减库存', 'Update Stock')}
  P2 -> P3 : ${t('已支付单据', 'Paid Order')}
  P3 -> D1 : ${t('更新状态', 'Mark Fulfilled')}
  P3 -> Customer : ${t('履约确认', 'Confirmation')}`;

    case 'markdown':
      return `# ${t('检索增强推理架构规格 (RAG Spec)', 'Retrieval-Augmented Inference Spec')}

> ${t('本卡片由 **Markdown + KaTeX** 原生矢量引擎实时渲染，支持高清 SVG 与 2x PNG 导出。', 'Rendered natively by the **Markdown + KaTeX** vector engine with crisp SVG & 2x PNG export.')}

## 1. ${t('核心相似度与注意力公式', 'Scoring & Attention Formulation')}

${t('对查询向量 $q \\in \\mathbb{R}^d$ 与候选文档键矩阵 $K$，采用缩放点积注意力与余弦重排：', 'Given query vector $q \\in \\mathbb{R}^d$ and key matrix $K$, scaled dot-product attention is computed as:')}

$$
\\mathrm{Attention}(Q, K, V) = \\mathrm{softmax}\\left(\\frac{Q K^\\top}{\\sqrt{d_k}}\\right) V
$$

## 2. ${t('端侧检索性能基准', 'Local Retrieval Benchmarks')}

| ${t('引擎阶段', 'Pipeline Stage')} | ${t('P50 延迟', 'P50 Latency')} | ${t('P95 延迟', 'P95 Latency')} | ${t('召回率 @10', 'Recall @10')} |
| :--- | :---: | :---: | ---: |
| FTS5 BM25 | 0.8 ms | 1.9 ms | 84.2% |
| HNSW Vector | 2.4 ms | 5.6 ms | 91.5% |
| **Hybrid RRF** | **3.1 ms** | **7.2 ms** | **96.8%** |

## 3. ${t('上线检查清单', 'Release Checklist')}

- [x] ${t('SQLite WAL 增量快照与崩溃恢复验证', 'SQLite WAL incremental snapshot & crash recovery')}
- [x] ${t('混合倒数排名融合 \`score = 1 / (k + rank)\` 校准', 'Hybrid Reciprocal Rank Fusion \`score = 1 / (k + rank)\` calibrated')}
- [ ] ${t('灰度流量 10% 观测 48 小时', 'Canary rollout at 10% traffic for 48 hours')}

\`\`\`rust
pub fn rrf_score(bm25_rank: usize, vec_rank: usize) -> f64 {
    1.0 / (60.0 + bm25_rank as f64) + 1.0 / (60.0 + vec_rank as f64)
}
\`\`\``;

    case 'state':
      return `stateDiagram-v2
  direction LR
  [*] --> Draft
  Draft --> Review : ${t('提交', 'submit')}
  state Review {
    direction LR
    [*] --> Build
    Build --> Lint : [${t('编译通过', 'compiled')}]
    Lint --> Sign : [${t('评审同意', 'approved')}]
    Sign --> [*]
  }
  Review --> Rejected : [${t('检查失败', 'failed')}]
  Rejected --> Draft : ${t('修订', 'revise')}
  Review --> Live : [${t('签署完成', 'signed')}]
  Live --> Rollback : ${t('故障', 'fault')}
  Rollback --> Live : ${t('恢复', 'restored')}
  Live --> Archive : ${t('下线', 'retire')}
  Archive --> [*]`;

    case 'c4':
      return `C4Context
  title ${t('模型发布平台', 'Model delivery platform')}
  Person(dev, "${t('研究员', 'Researcher')}", "${t('训练与评估', 'Trains models')}")
  System(hub, "${t('模型中心', 'Model hub')}", "${t('管理模型版本', 'Tracks versions')}")
  System_Ext(blob, "${t('对象存储', 'Blob store')}", "${t('存储权重', 'Stores weights')}")
  Person(ops, "${t('运维人员', 'Operator')}", "${t('监控发布', 'Monitors releases')}")
  System(run, "${t('部署服务', 'Deployer')}", "${t('管理灰度流量', 'Rolls out builds')}")
  System_Ext(gpu, "${t('推理集群', 'GPU fleet')}", "${t('提供推理', 'Serves requests')}")
  Rel(dev, hub, "${t('提交', 'Push')}")
  Rel(hub, blob, "${t('存储', 'Store')}")
  Rel(hub, run, "${t('发布', 'Release')}")
  Rel(ops, run, "${t('审批', 'Approve')}")
  Rel(run, gpu, "${t('部署', 'Deploy')}")
  UpdateLayoutConfig($c4ShapeInRow="3", $c4BoundaryInRow="1")`;

    case 'requirement':
      return `requirementDiagram
  requirement recovery {
    id: R1
    text: Restore local data
    risk: high
    verifymethod: demonstration
  }
  functionalRequirement backup {
    id: R2
    text: Save a daily snapshot
    risk: medium
    verifymethod: test
  }
  performanceRequirement restore {
    id: R3
    text: Recover within 60 seconds
    risk: high
    verifymethod: test
  }
  element snapshot_job {
    type: service
  }
  element replay_engine {
    type: component
  }
  element recovery_drill {
    type: scenario
  }
  recovery - contains -> backup
  recovery - contains -> restore
  snapshot_job - satisfies -> backup
  replay_engine - satisfies -> restore
  recovery_drill - verifies -> restore`;

    case 'git':
      return `gitGraph
  commit id: "base" tag: "v2.0"
  branch feature
  commit id: "FTS"
  commit id: "API"
  checkout main
  merge feature id: "integrate"
  branch release
  commit id: "freeze" tag: "rc.1"
  checkout main
  branch hotfix
  commit id: "repair"
  checkout main
  merge hotfix id: "patch"
  commit id: "verify"
  checkout release
  cherry-pick id: "repair"
  commit id: "qa"
  checkout main
  merge release id: "ship" tag: "v2.1"`;

    case 'gantt':
      return `gantt
  todayMarker off
  title ${t('检索服务交付计划', 'Search rollout')}
  dateFormat YYYY-MM-DD
  axisFormat %m-%d
  tickInterval 3day
  section ${t('设计', 'Design')}
  ${t('基线测试', 'Baseline')} :done, base, 2026-12-01, 4d
  ${t('数据契约', 'Schema')} :done, spec, after base, 3d
  section ${t('开发', 'Build')}
  ${t('增量索引', 'Indexer')} :crit, idx, after spec, 7d
  ${t('查询接口', 'Query API')} :active, api, after spec, 5d
  ${t('历史回填', 'Backfill')} :crit, fill, after idx, 4d
  section ${t('发布', 'Release')}
  ${t('负载测试', 'Load test')} :crit, perf, after fill api, 5d
  ${t('灰度流量', 'Canary')} :pilot, after perf, 4d
  ${t('全量上线', 'Launch')} :milestone, go, after pilot, 0d`;

    case 'timeline':
      return `timeline
  title ${t('边缘搜索演进路线', 'Edge search roadmap')}
  2026 Q1 : ${t('采集查询样本', 'Query samples')}
          : ${t('建立延迟基线', 'Latency baseline')}
          : ${t('设计索引格式', 'Index format')}
  2026 Q2 : ${t('增量写入', 'Delta writes')}
          : ${t('离线检索', 'Offline search')}
          : ${t('崩溃恢复', 'Crash recovery')}
  2026 Q3 : ${t('语义召回', 'Vector recall')}
          : ${t('混合排序', 'Hybrid ranking')}
          : ${t('灰度评估', 'Canary tests')}
  2026 Q4 : ${t('多语言分词', 'Tokenizers')}
          : ${t('成本审计', 'Cost audit')}
          : ${t('全量发布', 'Full rollout')}`;

    case 'packet':
      return `packet-beta
  title TCP segment with MSS option
  0-15: "Source port"
  16-31: "Destination port"
  32-63: "Sequence number"
  64-95: "Acknowledgment number"
  96-99: "Offset"
  100-103: "Rsvd"
  104-111: "Flags"
  112-127: "Window size"
  128-143: "Checksum"
  144-159: "Urgent pointer"
  160-167: "Kind"
  168-175: "Length"
  176-191: "Maximum segment size"`;

    case 'block':
      return `block-beta
  columns 3
  Desktop["${t('桌面端', 'Desktop')}"] Browser["${t('网页端', 'Browser')}"] Agent["${t('自动化代理', 'Agent')}"]
  space:3
  Gateway["${t('鉴权与请求路由', 'Identity and routing')}"]:3
  space:3
  Write["${t('文档写入', 'Writer')}"] Query["${t('全文检索', 'Search')}"] Media["${t('附件服务', 'Media')}"]
  space:3
  DB["SQLite WAL"] Index["FTS5"] Files["${t('文件存储', 'Blob store')}"]
  Desktop --> Gateway
  Browser --> Gateway
  Agent --> Gateway
  Gateway --> Write
  Gateway --> Query
  Gateway --> Media
  Write --> DB
  Query --> Index
  Media --> Files`;

    case 'journey':
      return `journey
  title ${t('从告警到复盘', 'Incident response')}
  section ${t('发现', 'Detect')}
    ${t('收到告警', 'Alert')}: 2: ${t('值班员', 'On call')}
    ${t('确认范围', 'Triage')}: 3: ${t('值班员', 'On call')}, ${t('开发者', 'Developer')}
  section ${t('定位', 'Diagnose')}
    ${t('追踪请求', 'Trace')}: 2: ${t('开发者', 'Developer')}
    ${t('复现故障', 'Reproduce')}: 4: ${t('开发者', 'Developer')}
  section ${t('恢复', 'Recover')}
    ${t('回滚版本', 'Rollback')}: 4: ${t('值班员', 'On call')}
    ${t('验证服务', 'Verify')}: 5: ${t('值班员', 'On call')}, ${t('开发者', 'Developer')}
  section ${t('复盘', 'Learn')}
    ${t('补充监控', 'Add metrics')}: 4: ${t('开发者', 'Developer')}
    ${t('演练恢复', 'Drill')}: 5: ${t('值班员', 'On call')}`;

    case 'quadrant':
      return `quadrantChart
  title ${t('搜索功能优先级', 'Search priorities')}
  x-axis ${t('低成本', 'Low effort')} --> ${t('高成本', 'High effort')}
  y-axis ${t('低收益', 'Low impact')} --> ${t('高收益', 'High impact')}
  quadrant-1 ${t('重点投入', 'Strategic bets')}
  quadrant-2 ${t('立即交付', 'Quick wins')}
  quadrant-3 ${t('暂缓实施', 'Defer')}
  quadrant-4 ${t('按需投入', 'Revisit')}
  ${t('快捷键', 'Shortcuts')}: [0.16, 0.82]
  ${t('筛选器', 'Filters')}: [0.34, 0.66]
  ${t('混合排序', 'Hybrid rank')}: [0.67, 0.82]
  ${t('多语言检索', 'Multilingual')}: [0.84, 0.66]
  ${t('图标库', 'Icon sets')}: [0.16, 0.38]
  ${t('搜索历史', 'History')}: [0.34, 0.22]
  ${t('语音查询', 'Voice input')}: [0.67, 0.38]
  ${t('三维图谱', '3D maps')}: [0.84, 0.22]`;

    case 'xychart':
      return `xychart-beta
  title "${t('月请求量（柱）与缓存命中量（线）', 'Monthly requests (bars) and cache hits (line)')}"
  x-axis [Jan, Feb, Mar, Apr, May, Jun, Jul, Aug, Sep, Oct, Nov, Dec]
  y-axis "${t('请求量（千次）', 'Requests (thousands)')}" 0 --> 1600
  bar [400, 470, 550, 610, 760, 830, 940, 1010, 1170, 1280, 1360, 1520]
  line [160, 210, 252, 321, 415, 470, 563, 645, 790, 910, 1030, 1190]`;

    // Mermaid 12.4.1 accepts only ASCII CSV fields in Sankey diagrams.
    case 'sankey':
      return `sankey-beta
Web,Search,320
Web,Generate,180
Desktop,Search,240
Desktop,Summarize,160
API,Generate,220
API,Summarize,80
Search,Cache,410
Search,CPU,150
Generate,Cache,90
Generate,GPU,310
Summarize,CPU,60
Summarize,GPU,180`;

    case 'pie':
      return `pie showData
  title ${t('本地工作区存储占比', 'Workspace storage mix')}
  "${t('图片', 'Images')}" : 32
  "${t('文档', 'Documents')}" : 22
  "${t('版本历史', 'Revisions')}" : 16
  "${t('索引', 'Indexes')}" : 12
  "${t('缩略图', 'Thumbnails')}" : 10
  "${t('其他附件', 'Other files')}" : 8`;

    case 'graphviz':
      return `// engine: dot
digraph CompilerPipeline {
  rankdir=LR;
  subgraph cluster_front {
    label="${t('前端解析', 'Frontend')}";
    Lexer [label="${t('词法分析\\nLexer', 'Lexer')}"];
    Parser [label="${t('语法树\\nAST', 'Parser (AST)')}"];
    TypeCheck [label="${t('类型推导\\nIR Gen', 'Type Checker')}"];
    Lexer -> Parser -> TypeCheck;
  }
  subgraph cluster_opt {
    label="${t('优化与代码生成', 'Optimizer & Backend')}";
    SSA [label="SSA IR"];
    Opt [label="${t('死代码消除\\n内联优化', 'DCE & Inline')}"];
    Codegen [label="${t('机器码生成\\nARM64 / x86', 'Codegen\\nARM64 / x86')}"];
    SSA -> Opt -> Codegen;
  }
  TypeCheck -> SSA [label="lower"];
}`;

    case 'plantuml':
      return `@startuml
autonumber
actor "${t('作者', 'Author')}" as U
participant "${t('本地编辑器', 'Editor')}" as E
participant "${t('Rust 核心', 'Rust Core')}" as R
database "SQLite WAL" as DB

U -> E : ${t('输入并保存', 'Edit & Save')}
E -> R : invoke("note.update")
R -> DB : BEGIN IMMEDIATE
alt ${t('校验通过', 'Revision OK')}
  DB --> R : COMMIT (0.8 ms)
  R --> E : 200 OK
  E --> U : ${t('实时已保存', 'Saved')}
else ${t('版本冲突', 'Conflict')}
  R --> E : 409 Conflict
  E --> U : ${t('提示合并', 'Merge Dialog')}
end
@enduml`;

    case 'd2':
      return `direction: right

clients: "${t('客户端', 'Clients')}" {
  mac: "macOS App"
  win: "Windows App"
}

core: "${t('本地 Rust 引擎', 'Local Rust Engine')}" {
  ipc: "${t('IPC 调度层', 'Typed IPC')}"
  fts: "${t('FTS5 检索', 'FTS5 Search')}"
  vault: "${t('AES-256 加密', 'AES-256 Vault')}"
}

storage: "${t('持久化存储', 'Persistence')}" {
  db: "SQLite WAL"
  db.shape: cylinder
  blobs: "${t('本地附件库', 'Blob Store')}"
  blobs.shape: cylinder
}

clients.mac -> core.ipc: "Tauri RPC"
clients.win -> core.ipc: "Tauri RPC"
core.ipc -> core.fts
core.ipc -> core.vault
core.fts -> storage.db
core.vault -> storage.blobs`;

    case 'svg':
      return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 320" width="680" height="320">
  <rect x="0" y="0" width="680" height="320" rx="14" fill="#FAF8F4" />
  <text x="340" y="46" text-anchor="middle" font-family="-apple-system, sans-serif" font-size="18" font-weight="700" fill="#1C1917">${t('三视图知识架构（原生 SVG）', 'Three-View Knowledge Core (Raw SVG)')}</text>
  <rect x="52" y="106" width="160" height="128" rx="14" fill="#EDF4FC" stroke="#3B6EA8" stroke-width="1.6" />
  <text x="132" y="158" text-anchor="middle" font-family="-apple-system, sans-serif" font-size="16" font-weight="700" fill="#1C1917">Notes</text>
  <text x="132" y="184" text-anchor="middle" font-family="-apple-system, sans-serif" font-size="12" fill="#57534E">${t('Markdown · LaTeX · 表格', 'Markdown · LaTeX · Tables')}</text>
  <rect x="260" y="106" width="160" height="128" rx="14" fill="#E9F6F2" stroke="#1F7A68" stroke-width="1.6" />
  <text x="340" y="158" text-anchor="middle" font-family="-apple-system, sans-serif" font-size="16" font-weight="700" fill="#1C1917">Pad</text>
  <text x="340" y="184" text-anchor="middle" font-family="-apple-system, sans-serif" font-size="12" fill="#57534E">${t('白板 · 多引擎代码图', 'Canvas · Code Diagrams')}</text>
  <rect x="468" y="106" width="160" height="128" rx="14" fill="#FDF1E8" stroke="#C56833" stroke-width="1.6" />
  <text x="548" y="158" text-anchor="middle" font-family="-apple-system, sans-serif" font-size="16" font-weight="700" fill="#1C1917">Map</text>
  <text x="548" y="184" text-anchor="middle" font-family="-apple-system, sans-serif" font-size="12" fill="#57534E">${t('知识拓扑 · 双向联动', 'Topology · Live Links')}</text>
  <path d="M 212 170 L 260 170" stroke="#57534E" stroke-width="2" />
  <path d="M 420 170 L 468 170" stroke="#57534E" stroke-width="2" />
</svg>`;
  }
}
