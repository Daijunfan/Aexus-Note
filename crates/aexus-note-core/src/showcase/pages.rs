//! Initial Pages workspace from BlockWorkspaceStore.seedStarterWorkspace.
use rusqlite::Connection;
use serde_json::{json, Value};

use super::blueprint_data::{block, callout, columns, text, todo, toggle};
use crate::{settings, util, workspace, Error, Result};

const SEEDED_KEY: &str = "aexus.blockWorkspace.seededInitial.v1";

pub(super) fn seed(conn: &Connection, english: bool) -> Result<Option<String>> {
    let pages = workspace::execute(conn, "pages.list", &json!({}))?;
    let active = pages.as_array().ok_or_else(|| Error::Message("Pages list must return an array".into()))?;
    if !active.is_empty() || settings::metadata(conn, SEEDED_KEY)?.is_some_and(|bytes| !bytes.is_empty()) {
        return Ok(None);
    }
    let mut welcome = workspace::execute(conn, "pages.create", &welcome(english))?;
    let welcome_id = util::required_str(&welcome, "id")?.to_owned();
    let mut guide = guide(english);
    guide["parentPageId"] = json!(welcome_id);
    let guide = workspace::execute(conn, "pages.create", &guide)?;
    let guide_id = util::required_str(&guide, "id")?;
    let mut link = block("subpageLink", util::required_str(&guide, "title")?);
    link["targetPageId"] = json!(guide_id);
    let blocks = welcome["blocks"].as_array_mut()
        .ok_or_else(|| Error::Message("Welcome page has no block array".into()))?;
    blocks.push(link);
    workspace::execute(conn, "pages.update", &json!({
        "id":welcome_id,"blocks":welcome["blocks"]
    }))?;
    workspace::execute(conn, "pages.template.apply", &json!({
        "templateId":"product-sprint","language":if english {"en"} else {"zhHans"}
    }))?;
    settings::set_metadata(conn, SEEDED_KEY, Some(b"1"))?;
    Ok(Some(welcome_id))
}

fn welcome(en: bool) -> Value {
    json!({
        "title":text(en,"Aexus 块级知识与项目空间","Aexus Block Knowledge & Project Space"),
        "icon":"sparkles","coverStyle":"paper","isFullWidth":false,"isFavorite":true,
        "blocks":[
            callout(text(en,
                "欢迎使用原生块级工作台：支持 `/` 斜杠菜单、2/3 列并排布局、折叠块、跨页同步块以及内嵌 6 视图结构化数据库。",
                "Welcome to your native block workspace: `/` slash commands, 2/3-column layouts, toggles, cross-page synced blocks, and inline 6-view structured databases."
            ),"✨","yellow"),
            columns(vec![
                (0.5,vec![
                    block("heading2",text(en,"结构化块写作","Structured Block Writing")),
                    block("bulletList",text(en,"输入 `/` 唤出块命令菜单，支持标题、待办、代码、LaTeX 公式","Type `/` to open the slash command menu for headings, to-dos, code, and LaTeX")),
                    block("bulletList",text(en,"点击任意块左侧 `⋮⋮` 手柄一键拆分为 2 列或 3 列并排布局","Click the `⋮⋮` handle on any block to split into 2 or 3 columns")),
                    todo(text(en,"体验在页面内勾选待办并在 Home 指挥台实时汇总","Check off a to-do and see it aggregated live on the Home Deck"),false),
                ]),
                (0.5,vec![
                    block("heading2",text(en,"跨空间无缝联动","Seamless Cross-Space Links")),
                    block("bulletList",text(en,"支持与原生笔记双向无损互转","Convert losslessly between Block Pages and Notes")),
                    block("bulletList",text(en,"支持与 Pad 节点流图及 Map 笔记拓扑双向关联","Connect structured pages with Pad Node Flow and Map Note Topology")),
                    todo(text(en,"点击右上角「模板库」体验 6 套精品工作流蓝图","Open Templates in the top right to explore 6 curated workflow blueprints"),false),
                ]),
            ]),
            block("divider",""),
            block("quote",text(en,"清晰的结构让复杂的研究与工程自然收敛。","Clear structure lets complex research and engineering converge naturally.")),
        ],
        "properties":if en {
            json!({"Workspace":"Aexus Core","Edition":if cfg!(target_os = "macos") {"Native macOS"} else {"Native Desktop"}})
        } else {
            json!({"工作区":"Aexus Core","版本":if cfg!(target_os = "macos") {"原生 macOS"} else {"原生桌面版"}})
        }
    })
}

fn guide(en: bool) -> Value {
    json!({
        "title":text(en,"多列排版与同步块指南","Multi-Column & Synced Blocks Guide"),
        "icon":"rectangle.split.2x1","coverStyle":"dusk",
        "blocks":[
            block("heading2",text(en,"多列并排与跨页同步","Columns & Cross-Page Sync")),
            block("paragraph",text(en,
                "你可以自由拖拽分栏分隔条调节列宽比例，或将常用段落转为同步块在多篇文档间实时镜像同步。",
                "Drag column dividers to adjust width ratios freely, or turn reusable sections into Synced Blocks mirrored live across pages.")),
            toggle(text(en,"快捷键速查","Markdown Shortcuts"),vec![
                block("bulletList",text(en,"输入 `# `、`## `、`### ` 自动转为各级标题","Type `# `, `## `, or `### ` for headings")),
                block("bulletList",text(en,"输入 `[] ` 自动转为待办事项，输入 `> ` 转为引用块","Type `[] ` for to-dos and `> ` for quotes")),
            ]),
        ],
    })
}
