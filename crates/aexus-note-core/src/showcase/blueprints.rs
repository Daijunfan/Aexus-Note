//! Native BlockWorkspaceBlueprints and both template-gallery localizations.
use serde_json::{json, Value};

pub(super) fn text<'a>(english: bool, chinese: &'a str, english_text: &'a str) -> &'a str {
    if english { english_text } else { chinese }
}
pub(super) fn block(kind: &str, text: &str) -> Value {
    let mut value = crate::pages::blocks::paragraph(text);
    value["type"] = json!(kind);
    value
}
pub(super) fn callout(text: &str, icon: &str, tone: &str) -> Value {
    let mut value = block("callout", text);
    value["calloutIcon"] = json!(icon); value["colorTone"] = json!(tone); value
}
pub(super) fn todo(text: &str, checked: bool) -> Value {
    let mut value = block("todo", text); value["isChecked"] = json!(checked); value
}
pub(super) fn columns(columns: Vec<(f64, Vec<Value>)>) -> Value {
    let mut value = block("columnList", "");
    value["columns"] = json!(columns.into_iter().map(|(ratio, blocks)| {
        json!({"id":crate::util::new_id(),"widthRatio":ratio,"blocks":blocks})
    }).collect::<Vec<_>>());
    value
}
pub(super) fn toggle(text: &str, children: Vec<Value>) -> Value {
    let mut value = block("toggle", text); value["children"] = json!(children); value
}
fn entry(mut metadata: Value, blocks: Vec<Value>, properties: Value) -> Value {
    metadata["previewBlocks"] = json!(blocks);
    metadata["defaultProperties"] = properties;
    if metadata.get("isFullWidth").is_none() { metadata["isFullWidth"] = json!(false); }
    if metadata.get("createsStandaloneDatabase").is_none() { metadata["createsStandaloneDatabase"] = json!(false); }
    if metadata.get("embedsInlineDatabase").is_none() { metadata["embedsInlineDatabase"] = json!(false); }
    metadata
}

pub(super) fn catalog(english: bool, localized: bool) -> Vec<Value> {
    vec![daily(english, localized), sprint(english, localized), paper(english, localized),
        rfc(english, localized), weekly(english, localized), database(english)]
}

fn daily(en: bool, localized: bool) -> Value {
    entry(json!({
        "id":"daily-brief","title":text(en,"今日情报与行动手记","Daily Brief & Action Log"),
        "subtitle":text(en,"聚合每日三要事、跨模块精读摘录与快速复盘，让一天专注有序。","Bring together your top 3 priorities, key notes, and quick reflection for a focused day."),
        "category":"essentials","icon":"sun.max.fill","tintHex":"#FF9500","coverPreset":"sand"
    }),vec![
        callout(text(en,"聚焦高价值信号：记录今日最关键的判断、待办与文献溯源。","Focus on high-signal work: capture today's key decisions, to-dos, and linked references."),"☀️","orange"),
        block("heading2",text(en,"今日关键三要事","Top 3 Priorities Today")),
        todo(text(en,"推进最核心的架构或研究突破","Advance the most important architecture or research milestone"),false),
        todo(text(en,"审阅 MarginNote 精读摘录并沉淀结论","Review linked notes and synthesize takeaways"),false),
        todo(text(en,"晚间 10 分钟清空收件箱与明日排期","Spend 10 minutes in the evening clearing inbox and planning tomorrow"),false),
        block("divider",""),
        columns(vec![
            (0.5,vec![
                block("heading3",text(en,"关键线索与灵感","Key Signals & Ideas")),
                block("bulletList",text(en,"记录随时浮现的设计直觉与证据链接","Capture design intuitions and supporting links as they emerge")),
            ]),
            (0.5,vec![
                block("heading3",text(en,"决策与风险备忘","Decisions & Risks")),
                block("bulletList",text(en,"明确取舍依据与边界条件","Document trade-offs and boundary conditions clearly")),
            ]),
        ]),
        block("quote",text(en,"少一点碎片忙碌，多一点可复利的深度产出。","Less fragmented busywork, more compounding deep output.")),
    ],if !en && localized {json!({"类型":"今日手记","状态":"进行中"})}
        else {json!({"Type":"Daily Brief","Status":"Active"})})
}

fn sprint(en: bool, localized: bool) -> Value {
    entry(json!({
        "id":"product-sprint","title":text(en,"产品研发冲刺工作台","Product Sprint Workspace"),
        "subtitle":text(en,"多列目标对齐 + 页面内直接嵌入 6 视图任务数据库（看板/表格/甘特时间线）。","Multi-column goal alignment plus an inline 6-view task database (Board / Table / Timeline)."),
        "category":"engineering","icon":"rocket.fill","tintHex":"#007AFF","coverPreset":"ocean",
        "isFullWidth":true,"embedsInlineDatabase":true
    }),vec![
        callout(text(en,"冲刺北极星：用一页统合产品目标、验收红线与实时多视图研发看板。","Sprint North Star: unify product goals, release gates, and a live multi-view task board on one page."),"🚀","blue"),
        columns(vec![
            (0.5,vec![
                block("heading2",text(en,"核心交付目标","Core Deliverables")),
                block("bulletList",text(en,"端到端打通核心用户工作流","Complete core user workflows end-to-end")),
                block("bulletList",text(en,"保持 120Hz 丝滑帧率与零数据回归","Maintain 120Hz responsiveness with zero data regressions")),
            ]),
            (0.5,vec![
                block("heading2",text(en,"发布验收标准","Release Criteria")),
                todo(text(en,"核心模块单元测试 100% 绿灯","Core module tests 100% green"),true),
                todo(text(en,"深浅色 Aexus Notes 质感走查通过",if cfg!(target_os = "macos") {"Light & dark macOS visual polish review passed"} else {"Light & dark desktop visual polish review passed"}),false),
            ]),
        ]),
        block("divider",""),
        block("heading2",text(en,"冲刺任务多视图数据库","Sprint Multi-View Task Database")),
    ],if !en && localized {json!({"周期":"冲刺 1","负责人":"核心研发团队"})}
        else {json!({"Cycle":"Sprint 1","Owner":"Core Team"})})
}

fn paper(en: bool, localized: bool) -> Value {
    entry(json!({
        "id":"paper-deep-read","title":text(en,"学术论文精读与复现矩阵","Paper Deep-Read & Repro Matrix"),
        "subtitle":text(en,"结构化拆解研究问题、核心方法、双栏证据对照与可折叠假设验证清单。","Break down research questions, methods, side-by-side evidence, and a collapsible hypothesis checklist."),
        "category":"research","icon":"sparkles.rectangle.stack","tintHex":"#AF52DE","coverPreset":"dusk"
    }),vec![
        callout(text(en,"先用自己的话复述核心机制，再判断哪些假设值得动手实验验证。","Restate the core mechanism in your own words first, then decide which hypotheses are worth verifying."),"🔬","purple"),
        block("heading2",text(en,"1. 核心问题与核心贡献","1. Core Problem & Contributions")),
        block("bulletList",text(en,"作者试图解决什么本质瓶颈？与既有范式的边界差异是什么？","What fundamental bottleneck is being solved, and how does it differ from prior work?")),
        block("heading2",text(en,"2. 方法机制与证据对照","2. Method & Evidence Comparison")),
        columns(vec![
            (0.5,vec![
                block("heading3",text(en,"关键算法 / 架构设计","Key Algorithm / Architecture")),
                block("bulletList",text(en,"输入表征与目标函数构造","Input representation and objective formulation")),
                block("equation",r"\mathcal{L}_{\text{total}} = \mathcal{L}_{\text{task}} + \lambda \|\theta\|_2^2"),
            ]),
            (0.5,vec![
                block("heading3",text(en,"实验增益与适用边界","Empirical Gains & Limits")),
                block("bulletList",text(en,"主实验消融增益与算力开销","Ablation improvements and compute overhead")),
                block("bulletList",text(en,"潜在失效场景与极端条件","Potential failure modes and edge cases")),
            ]),
        ]),
        toggle(text(en,"展开：待复现实验与延伸 Idea","Expand: Reproduction & Follow-up Ideas"),vec![
            todo(text(en,"在本地跑通最小基线对比实验","Run minimal baseline comparison locally"),false),
            todo(text(en,"将核心定理与批注整理至节点流图","Organize key theorems and notes into Node Flow"),false),
        ]),
    ],if !en && localized {json!({"领域":"AI / 系统","年份":"2026","精读状态":"深度精读"})}
        else {json!({"Domain":"AI / Systems","Venue":"2026","Reading Status":"Deep Reading"})})
}

fn rfc(en: bool, localized: bool) -> Value {
    entry(json!({
        "id":"engineering-rfc","title":text(en,"系统架构设计提案 (RFC)","Architecture Design RFC"),
        "subtitle":text(en,"含三列备选方案权衡分栏、代码接口契约、复杂度公式与上线检查单。","3-column option trade-offs, Swift interface contract, complexity notes, and launch checklist."),
        "category":"engineering","icon":"cpu.fill","tintHex":"#5856D6","coverPreset":"midnight","isFullWidth":true
    }),vec![
        callout(text(en,"提案摘要：明确要解决的系统瓶颈、数据不变量与向后兼容迁移策略。","Proposal Summary: define the system bottleneck, data invariants, and backward-compatible migration plan."),"🧭","purple"),
        block("heading2",text(en,"备选架构方案对比","Architecture Options Comparison")),
        columns(vec![
            (0.34,vec![
                block("heading3",text(en,"方案 A · 保守演进","Option A · Incremental")),
                block("bulletList",text(en,"优点：改动面最小","Pros: minimal surface area")),
                block("bulletList",text(en,"局限：扩展性受限","Cons: limited extensibility")),
            ]),
            (0.33,vec![
                block("heading3",text(en,"方案 B · 纯原生重构（推荐）","Option B · Native Refactor (Recommended)")),
                block("bulletList",text(en,"优点：零外部依赖、SQLite WAL 强一致","Pros: zero external deps, strong SQLite WAL consistency")),
                block("bulletList",text(en,"代价：需补齐迁移单测","Cost: add migration test coverage")),
            ]),
            (0.33,vec![
                block("heading3",text(en,"风险与回滚预案","Risks & Rollback Plan")),
                todo(text(en,"验证老版本数据无损升级","Verify lossless migration from legacy data"),true),
                todo(text(en,"压测千级节点渲染延迟 < 8ms","Benchmark 1k-node render latency < 8ms"),false),
            ]),
        ]),
        block("heading2",text(en,"核心接口契约示例","Core Interface Contract")),
        block("codeBlock","public protocol WorkspaceBridgeProtocol: Sendable {\n    func syncCrossSpaceEntities() async throws\n}"),
        block("divider",""),
        todo(text(en,"完成跨团队架构评审并冻结签名","Complete cross-team review and freeze signatures"),false),
    ],if !en && localized {json!({"提案编号":"RFC-001","状态":"草稿"})}
        else {json!({"RFC":"RFC-001","Status":"Draft"})})
}

fn weekly(en: bool, localized: bool) -> Value {
    entry(json!({
        "id":"weekly-review","title":text(en,"每周复盘与能量手账","Weekly Review & Energy Journal"),
        "subtitle":text(en,"盘点本周高光成果、能量充放电对照与下周聚焦目标。","Reflect on weekly highlights, energy boosters vs. drains, and top 3 focus goals for next week."),
        "category":"reflection","icon":"leaf.fill","tintHex":"#34C759","coverPreset":"sage"
    }),vec![
        callout(text(en,"给过去一周清晰的收尾，为下一周腾出心流空间。","Close the loop on this week cleanly to create flow space for next week."),"🌿","green"),
        block("heading2",text(en,"本周三个高光收获","Three Highlights This Week")),
        block("numberedList",text(en,"完成了哪项最有价值的核心交付？","What was the most impactful deliverable shipped?")),
        block("numberedList",text(en,"验证了哪一个关键认知或方法？","Which key insight or method was validated?")),
        block("numberedList",text(en,"有哪些值得记录的协作瞬间？","What collaboration moments are worth remembering?")),
        block("heading2",text(en,"精力与节奏审计","Energy & Rhythm Audit")),
        columns(vec![
            (0.5,vec![
                callout(text(en,"让我进入心流与充电的事","What energized me and created flow"),"⚡","green"),
                block("bulletList",text(en,"大块无打扰的深度构建时间","Uninterrupted deep building blocks")),
            ]),
            (0.5,vec![
                callout(text(en,"消耗注意力且需精简的事","What drained focus and should be trimmed"),"🧹","yellow"),
                block("bulletList",text(en,"碎片化上下文切换","Fragmented context switching")),
            ]),
        ]),
        block("heading2",text(en,"下周只抓三件事","Top 3 Goals for Next Week")),
        todo(text(en,"头号里程碑闭环","Close the #1 milestone"),false),
        todo(text(en,"保持深度阅读与闪卡巩固","Keep up deep reading and synthesis"),false),
        todo(text(en,"留出运动与恢复空间","Protect exercise and recovery time"),false),
    ],if !en && localized {json!({"节奏":"每周","状态":"专注"})}
        else {json!({"Cadence":"Weekly","Mood":"Focused"})})
}

fn database(en: bool) -> Value {
    entry(json!({
        "id":"structured-project-db","title":text(en,"全屏 6 视图项目数据库","Full-Screen 6-View Project Database"),
        "subtitle":text(en,"独立创建支持 Board 看板、Table 表格、Timeline 甘特图、Calendar 日历、Gallery 画廊与公式汇总的数据库。","Standalone database with Board, Table, Timeline, Calendar, Gallery views and formula rollups."),
        "category":"databases","icon":"tablecells.fill","tintHex":"#00C7BE","coverPreset":"aurora",
        "isFullWidth":true,"createsStandaloneDatabase":true
    }),vec![
        callout(text(en,"包含 6 种实时联动视图（Board / Table / Timeline / List / Calendar / Gallery）、自定义属性列与自动公式汇总。","Includes 6 synced views (Board / Table / Timeline / List / Calendar / Gallery), custom properties, and formula summaries."),"📊","blue"),
    ],json!({}))
}
