export type PadCodeDiagramType =
  | 'sequence'
  | 'architecture'
  | 'flowchart'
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
  | 'block'
  | 'journey'
  | 'quadrant'
  | 'xychart'
  | 'sankey'
  | 'pie';

export type PadDiagramCategory = 'se' | 'eng' | 'biz';

export interface PadCodeDiagramSpec {
  type: PadCodeDiagramType;
  category: PadDiagramCategory;
  engine: 'mermaid' | 'usecase';
  labelZh: string;
  labelEn: string;
  defaultTitleZh: string;
  defaultTitleEn: string;
  descZh: string;
  descEn: string;
  accentHex: string;
  snippets: Array<{ labelZh: string; labelEn: string; code: string }>;
}

export const PAD_DIAGRAM_CATEGORIES: readonly { id: PadDiagramCategory; labelZh: string; labelEn: string }[] = [
  { id: 'se', labelZh: '软件工程 · UML 与架构', labelEn: 'Software Engineering & UML' },
  { id: 'eng', labelZh: '研发工程与系统协议', labelEn: 'Engineering & Planning' },
  { id: 'biz', labelZh: '产品与数据分析', labelEn: 'Product & Analytics' },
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
      { labelZh: '+ 子域分层', labelEn: '+ Layer Group', code: '\n  subgraph NewLayer["Service Layer"]\n    SvcA[Worker A]\n    SvcB[Worker B]\n  end' },
      { labelZh: '+ 数据库节点', labelEn: '+ Database', code: '\n  DB[(PostgreSQL)]' },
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
      { labelZh: '+ 用例椭圆', labelEn: '+ Use Case', code: '\n  usecase UC5 "Export Report"' },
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
      { labelZh: '+ 新数据表', labelEn: '+ Entity', code: '\n  TAG {\n    uuid id PK\n    string name UK\n  }' },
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
      { labelZh: '+ 状态转换', labelEn: '+ Transition', code: '\n  Active --> Archived : archive' },
    ],
  },
  {
    type: 'c4',
    category: 'se',
    engine: 'mermaid',
    labelZh: 'C4 系统架构图',
    labelEn: 'C4 Architecture',
    defaultTitleZh: 'C4 容器架构图',
    defaultTitleEn: 'C4 Container Diagram',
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
    category: 'eng',
    engine: 'mermaid',
    labelZh: 'Git 分支图',
    labelEn: 'Git Graph',
    defaultTitleZh: 'Git 分支工作流',
    defaultTitleEn: 'Git Branch Graph',
    descZh: '主干开发、特性分支、合并与发布标签',
    descEn: 'Branches, commits, merges & release tags',
    accentHex: '#B45309',
    snippets: [
      { labelZh: '+ 新分支提交', labelEn: '+ Branch', code: '\n  branch hotfix\n  checkout hotfix\n  commit id: "fix"\n  checkout main\n  merge hotfix' },
    ],
  },
  {
    type: 'gantt',
    category: 'eng',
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
    category: 'eng',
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
    category: 'eng',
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
    category: 'eng',
    engine: 'mermaid',
    labelZh: '系统框图',
    labelEn: 'Block Diagram',
    defaultTitleZh: '系统模块框图',
    defaultTitleEn: 'System Block Diagram',
    descZh: '网格对齐的硬件/系统结构模块布局',
    descEn: 'Grid-aligned hardware & system block layout',
    accentHex: '#6D28D9',
    snippets: [],
  },
  {
    type: 'journey',
    category: 'biz',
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
    category: 'biz',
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
    category: 'biz',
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
    category: 'biz',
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
    category: 'biz',
    engine: 'mermaid',
    labelZh: '饼图',
    labelEn: 'Pie Chart',
    defaultTitleZh: '占比分布饼图',
    defaultTitleEn: 'Distribution Pie Chart',
    descZh: '占比结构与分类统计可视化',
    descEn: 'Proportional breakdown pie chart',
    accentHex: '#E11D48',
    snippets: [],
  },
];

const SPEC_MAP = new Map<PadCodeDiagramType, PadCodeDiagramSpec>(
  PAD_CODE_DIAGRAM_SPECS.map(spec => [spec.type, spec]),
);

export function getPadDiagramSpec(type: string | null | undefined): PadCodeDiagramSpec {
  if (type && SPEC_MAP.has(type as PadCodeDiagramType)) {
    return SPEC_MAP.get(type as PadCodeDiagramType)!;
  }
  return PAD_CODE_DIAGRAM_SPECS[0];
}

export function starterPadDiagramCode(type: PadCodeDiagramType, isChinese: boolean): string {
  switch (type) {
    case 'sequence':
      return isChinese
        ? `sequenceDiagram
  autonumber
  actor User as 用户
  participant Client as 客户端 UI
  participant Gateway as API 网关
  participant Core as 核心引擎
  participant DB as SQLite WAL

  User->>Client: 发起保存操作
  Client->>Gateway: POST /rpc (带版本令牌)
  Gateway->>Core: 校验权限与乐观锁
  alt 校验通过
    Core->>DB: 开启写事务并提交
    DB-->>Core: 返回新版本号
    Core-->>Gateway: 200 OK
    Gateway-->>Client: 更新本地状态
  else 版本冲突
    Core-->>Client: 409 Conflict (触发自动合并)
  end`
        : `sequenceDiagram
  autonumber
  actor User as User
  participant Client as Desktop UI
  participant Gateway as RPC Gateway
  participant Core as Core Engine
  participant DB as SQLite WAL

  User->>Client: Save document
  Client->>Gateway: POST /rpc (expectedUpdatedAt)
  Gateway->>Core: Validate auth & optimistic lock
  alt Valid
    Core->>DB: Commit WAL transaction
    DB-->>Core: New revision
    Core-->>Gateway: 200 OK
    Gateway-->>Client: Sync UI state
  else Conflict
    Core-->>Client: 409 Conflict (reconcile)
  end`;

    case 'architecture':
      return isChinese
        ? `flowchart LR
  subgraph Client["客户端展示层"]
    Desktop["桌面端 (Tauri + React)"]
    CLI["aexus CLI 工具"]
  end

  subgraph Edge["接入与编排层"]
    Gateway["统一鉴权与 RPC 路由"]
    Scheduler["任务调度器"]
  end

  subgraph Core["核心领域引擎 (Rust)"]
    NotesCore["笔记与块页面引擎"]
    CanvasCore["画板与图表引擎"]
    MindCore["思维导图布局引擎"]
  end

  subgraph Storage["本地持久化层"]
    FTS[("FTS5 全文检索索引")]
    SQLite[("SQLite WAL 数据库")]
    Files[("附件与资源存储")]
  end

  Desktop --> Gateway
  CLI --> Gateway
  Gateway --> NotesCore
  Gateway --> CanvasCore
  Gateway --> MindCore
  Scheduler --> MindCore
  NotesCore --> FTS
  NotesCore --> SQLite
  CanvasCore --> SQLite
  MindCore --> SQLite
  MindCore --> Files`
        : `flowchart LR
  subgraph Client["Presentation Layer"]
    Desktop["Desktop App (Tauri + React)"]
    CLI["aexus CLI"]
  end

  subgraph Edge["Gateway & Orchestration"]
    Gateway["Auth & RPC Router"]
    Scheduler["Task Scheduler"]
  end

  subgraph Core["Core Domain Engines (Rust)"]
    NotesCore["Notes & Block Pages"]
    CanvasCore["Pad & Diagram Engine"]
    MindCore["Mind Map Layout Engine"]
  end

  subgraph Storage["Local Persistence"]
    FTS[("FTS5 Search Index")]
    SQLite[("SQLite WAL")]
    Files[("Attachment Store")]
  end

  Desktop --> Gateway
  CLI --> Gateway
  Gateway --> NotesCore
  Gateway --> CanvasCore
  Gateway --> MindCore
  Scheduler --> MindCore
  NotesCore --> FTS
  NotesCore --> SQLite
  CanvasCore --> SQLite
  MindCore --> SQLite
  MindCore --> Files`;

    case 'flowchart':
      return isChinese
        ? `flowchart TD
  Start([开始请求]) --> Parse[解析输入与上下文]
  Parse --> Valid{参数校验是否通过?}
  Valid -- 否 --> Err[返回结构化错误码] --> End([结束])
  Valid -- 是 --> Cache{命中本地缓存?}
  Cache -- 是 --> Return[直接返回缓存结果] --> End
  Cache -- 否 --> Compute[执行核心计算引擎]
  Compute --> Persist[(写入本地存储)]
  Persist --> Return`
        : `flowchart TD
  Start([Start Request]) --> Parse[Parse Input & Context]
  Parse --> Valid{Validation Passed?}
  Valid -- No --> Err[Return Structured Error] --> End([Done])
  Valid -- Yes --> Cache{Cache Hit?}
  Cache -- Yes --> Return[Return Cached Result] --> End
  Cache -- No --> Compute[Run Core Engine]
  Compute --> Persist[(Persist to SQLite)]
  Persist --> Return`;

    case 'usecase':
      return isChinese
        ? `usecaseDiagram
  system "Aexus 知识工作台"

  actor U1 "知识创作者" left
  actor U2 "研发工程师" left
  actor A1 "AI 协作者" right

  usecase UC1 "撰写笔记与公式"
  usecase UC2 "绘制软件工程图表"
  usecase UC3 "构建思维导图与拓扑"
  usecase UC4 "本地加密与备份"
  usecase UC5 "通过 CLI 检索与写入"

  U1 -- UC1
  U1 -- UC3
  U2 -- UC2
  U2 -- UC3
  U2 -- UC5
  A1 -- UC5
  UC1 ..> UC4 : <<include>>
  UC2 ..> UC1 : <<extend>>`
        : `usecaseDiagram
  system "Aexus Knowledge Workbench"

  actor U1 "Researcher" left
  actor U2 "Software Engineer" left
  actor A1 "AI Agent" right

  usecase UC1 "Author Notes & Math"
  usecase UC2 "Render SE Diagrams"
  usecase UC3 "Build Mind Maps"
  usecase UC4 "Local Encryption & Backup"
  usecase UC5 "Query & Sync via CLI"

  U1 -- UC1
  U1 -- UC3
  U2 -- UC2
  U2 -- UC3
  U2 -- UC5
  A1 -- UC5
  UC1 ..> UC4 : <<include>>
  UC2 ..> UC1 : <<extend>>`;

    case 'class':
      return `classDiagram
  class WorkspaceDocument {
    <<abstract>>
    +String id
    +String title
    +DateTime updatedAt
    +save() Result
    +duplicate() WorkspaceDocument
  }
  class NoteDocument {
    +Segment[] segments
    +Boolean isLocked
    +renderPreview() String
  }
  class CodeDiagramPad {
    +String diagramType
    +String codeSource
    +renderSvg() String
  }
  class MindMapSheet {
    +Topic root
    +String skeleton
    +computeLayout() SheetLayout
  }
  WorkspaceDocument <|-- NoteDocument
  WorkspaceDocument <|-- CodeDiagramPad
  WorkspaceDocument <|-- MindMapSheet
  MindMapSheet "1" o-- "*" NoteDocument : binds`;

    case 'er':
      return `erDiagram
  FOLDER ||--o{ NOTE : contains
  FOLDER ||--o{ PAD_DIAGRAM : organizes
  PAD_DIAGRAM ||--o{ PAD_DIAGRAM : nests
  TOPOLOGY_MAP ||--o{ TOPOLOGY_MAP : nests
  TOPOLOGY_MAP }o--o{ NOTE : binds

  FOLDER {
    uuid id PK
    string name
    uuid parent_id FK
  }
  NOTE {
    uuid id PK
    string title
    boolean is_locked
    float updated_at
  }
  PAD_DIAGRAM {
    uuid id PK
    string pad_kind
    string diagram_type
    text code_source
  }
  TOPOLOGY_MAP {
    uuid id PK
    string map_kind
    text mindmap_json
  }`;

    case 'state':
      return isChinese
        ? `stateDiagram-v2
  [*] --> Draft : 新建草稿
  Draft --> Reviewing : 提交评审
  Reviewing --> Draft : 退回修改
  Reviewing --> Approved : 审核通过
  Approved --> Published : 正式发布
  Published --> Archived : 归档封存
  Archived --> [*]`
        : `stateDiagram-v2
  [*] --> Draft : Create
  Draft --> Reviewing : Submit Review
  Reviewing --> Draft : Request Changes
  Reviewing --> Approved : Approve
  Approved --> Published : Release
  Published --> Archived : Archive
  Archived --> [*]`;

    case 'c4':
      return `C4Context
  title System Context - Aexus Platform
  Person(user, "Knowledge Worker", "Authors notes, diagrams, and mind maps locally.")
  System(aexus, "Aexus Note", "Local-first desktop & CLI knowledge workbench.")
  System_Ext(git, "Git / Cloud Sync", "Optional encrypted backup & version control.")
  Rel(user, aexus, "Uses", "Desktop UI / CLI")
  Rel(aexus, git, "Backs up snapshots", "HTTPS / SSH")`;

    case 'requirement':
      return `requirementDiagram
  requirement offline_first {
    id: 1
    text: Diagrams render offline with zero network calls
    risk: low
    verifymethod: test
  }
  functionalRequirement infinite_nesting {
    id: 2
    text: Notes Pads and Maps support arbitrary nesting
    risk: medium
    verifymethod: demonstration
  }
  element diagram_studio {
    type: component
  }
  diagram_studio - satisfies -> offline_first
  diagram_studio - satisfies -> infinite_nesting`;

    case 'git':
      return `gitGraph
  commit id: "init"
  branch feat/mindmap
  checkout feat/mindmap
  commit id: "rust-engine"
  commit id: "canvas-ui"
  checkout main
  merge feat/mindmap tag: "v2.0.5"
  branch feat/code-diagrams
  checkout feat/code-diagrams
  commit id: "mermaid-studio"
  commit id: "uml-usecase"
  checkout main
  merge feat/code-diagrams tag: "v2.1.0"`;

    case 'gantt':
      return isChinese
        ? `gantt
  title 版本研发排期计划
  dateFormat YYYY-MM-DD
  axisFormat %m-%d
  tickInterval 3day
  section 架构设计
  数据模型与迁移      :done, a1, 2026-12-01, 3d
  统一侧栏交互规范    :done, a2, after a1, 2d
  section 核心实现
  代码绘图工作台      :active, b1, after a2, 4d
  HTML 与多格式渲染   :b2, after a2, 3d
  section 验收发布
  真实用户视觉验收    :c1, after b1, 2d
  打包签名与安装      :milestone, after c1, 0d`
        : `gantt
  title Release Delivery Schedule
  dateFormat YYYY-MM-DD
  axisFormat %m-%d
  tickInterval 3day
  section Architecture
  Schema & Migrations   :done, a1, 2026-12-01, 3d
  Unified Sidebar Spec  :done, a2, after a1, 2d
  section Implementation
  Code Diagram Studio   :active, b1, after a2, 4d
  HTML & Live Studios   :b2, after a2, 3d
  section Verification
  Visual E2E Acceptance :c1, after b1, 2d
  Build & Ship          :milestone, after c1, 0d`;

    case 'timeline':
      return isChinese
        ? `timeline
  title Aexus Note 演进路线
  2026 Q1 : 本地 SQLite WAL 引擎
          : 富文本 + KaTeX 公式
  2026 Q2 : Draw.io 节点流画板
          : 多视图块页面数据库
  2026 Q3 : 知识拓扑图谱分屏直编
          : 原生思维导图引擎
  2026 Q4 : 统一三视图无限嵌套
          : 全栈软件工程代码绘图 + HTML 渲染`
        : `timeline
  title Aexus Note Roadmap
  2026 Q1 : Local SQLite WAL Engine
          : Rich Notes + Live KaTeX Math
  2026 Q2 : Interactive Node Flow Pad
          : Multi-View Block Pages & Databases
  2026 Q3 : Topology Map Split Editing
          : Native Rust Mind Map Engine
  2026 Q4 : Unified Infinite Nesting
          : Full SE Code Diagrams + HTML Live`;

    case 'packet':
      return `packet-beta
  0-15: "Source Port"
  16-31: "Destination Port"
  32-63: "Sequence Number"
  64-95: "Acknowledgment Number"
  96-99: "Data Offset"
  100-105: "Reserved"
  106-111: "Flags (URG/ACK/PSH/RST/SYN/FIN)"
  112-127: "Window Size"
  128-143: "Checksum"
  144-159: "Urgent Pointer"`;

    case 'block':
      return `block-beta
  columns 3
  Frontend["React 19 UI"]:3
  space:3
  Notes["Notes Studio"] Pad["Code Diagram Studio"] Map["MindMap & Topology"]
  space:3
  Core["Rust Core & aexus-mind Engine"]:3
  SQLite[("SQLite WAL + FTS5")]:3
  Frontend --> Notes
  Frontend --> Pad
  Frontend --> Map
  Notes --> Core
  Pad --> Core
  Map --> Core
  Core --> SQLite`;

    case 'journey':
      return isChinese
        ? `journey
  title 工程师撰写架构文档旅程
  section 收集与拆解
    用 Mind Map 梳理结构: 5: 工程师
    节点绑定详细笔记: 5: 工程师
  section 图表与设计
    选择时序图与架构图模板: 5: 工程师
    粘贴代码即时预览导出: 5: 工程师
  section 评审与交付
    用 HTML 页面呈现交互原型: 4: 工程师, 评审人`
        : `journey
  title Engineer Architecture Spec Workflow
  section Structure
    Outline ideas in Mind Map: 5: Engineer
    Bind notes to map topics: 5: Engineer
  section Diagrams
    Pick Sequence & Architecture: 5: Engineer
    Live-render & export SVG: 5: Engineer
  section Review
    Share interactive HTML preview: 4: Engineer, Reviewer`;

    case 'quadrant':
      return isChinese
        ? `quadrantChart
  title 功能价值与实现成本象限
  x-axis 实现成本低 --> 实现成本高
  y-axis 用户价值低 --> 用户价值高
  quadrant-1 战略重点
  quadrant-2 立即交付
  quadrant-3 暂缓观察
  quadrant-4 按需优化
  HTML 实时渲染: [0.25, 0.88]
  软件工程代码绘图: [0.35, 0.92]
  统一无限嵌套: [0.42, 0.85]
  原生思维导图: [0.68, 0.90]
  协作冲突合并: [0.80, 0.65]`
        : `quadrantChart
  title Feature Impact vs Effort
  x-axis Low Effort --> High Effort
  y-axis Low Impact --> High Impact
  quadrant-1 Strategic Bets
  quadrant-2 Quick Wins
  quadrant-3 Deprioritize
  quadrant-4 Fill-ins
  HTML Live Studio: [0.25, 0.88]
  SE Code Diagrams: [0.35, 0.92]
  Infinite Nesting: [0.42, 0.85]
  Native Mind Map: [0.68, 0.90]
  CRDT Sync: [0.80, 0.65]`;

    case 'xychart':
      return `xychart-beta
  title "Monthly Active Workflows"
  x-axis [Jan, Feb, Mar, Apr, May, Jun]
  y-axis "Sessions" 0 --> 1200
  bar [320, 460, 590, 780, 940, 1120]
  line [300, 430, 560, 740, 910, 1080]`;

    case 'sankey':
      return `sankey-beta
  Research,Notes,45
  Research,MindMap,35
  Research,Pad,20
  Notes,DesignDoc,30
  Notes,Slides,15
  MindMap,Architecture,25
  MindMap,DesignDoc,10
  Pad,Architecture,20`;

    case 'pie':
      return isChinese
        ? `pie showData
  title 知识库内容构成
  "富文本笔记" : 42
  "代码工程图 (Pad)" : 26
  "思维导图与拓扑" : 20
  "HTML / LaTeX 页面" : 12`
        : `pie showData
  title Knowledge Base Breakdown
  "Notes & Pages" : 42
  "Code Diagrams (Pad)" : 26
  "Maps & Mind Maps" : 20
  "HTML / LaTeX Studios" : 12`;
  }
}
