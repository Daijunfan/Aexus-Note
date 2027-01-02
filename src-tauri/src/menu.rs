use std::{collections::BTreeMap, sync::Mutex};

use serde::{Deserialize, Serialize};
use tauri::{
    menu::{AboutMetadata, CheckMenuItem, Menu, MenuEvent, MenuItem, MenuItemKind, PredefinedMenuItem, Submenu,
        HELP_SUBMENU_ID, WINDOW_SUBMENU_ID},
    AppHandle, Emitter, Manager, WebviewWindow,
};

pub(crate) struct MenuState {
    contexts: Mutex<BTreeMap<String, EditorMenuContext>>,
    english: Mutex<bool>,
    theme: Mutex<Option<tauri::Theme>>,
}

impl MenuState {
    pub(crate) fn new(english: bool, theme: Option<tauri::Theme>) -> Self {
        Self { contexts: Mutex::default(), english: Mutex::new(english), theme: Mutex::new(theme) }
    }
}

pub(crate) fn is_english(app: &AppHandle) -> bool {
    app.try_state::<MenuState>()
        .and_then(|state| state.english.lock().ok().map(|value| *value))
        .unwrap_or(true)
}

pub(crate) fn parse_theme(appearance: &str) -> Option<tauri::Theme> {
    match appearance.trim().to_ascii_lowercase().as_str() {
        "dark" => Some(tauri::Theme::Dark),
        "light" => Some(tauri::Theme::Light),
        _ => None,
    }
}

pub(crate) fn current_theme(app: &AppHandle) -> Option<tauri::Theme> {
    app.try_state::<MenuState>()
        .and_then(|state| state.theme.lock().ok().map(|value| *value))
        .flatten()
}

pub(crate) fn window_background_color_for(
    window: Option<&WebviewWindow>,
    theme: Option<tauri::Theme>,
) -> tauri::window::Color {
    let resolved = theme.or_else(|| window.and_then(|w| w.theme().ok()));
    match resolved {
        Some(tauri::Theme::Dark) => tauri::window::Color(30, 30, 31, 255),
        _ => tauri::window::Color(250, 248, 245, 255),
    }
}

pub(crate) fn window_background_color(app: &AppHandle) -> tauri::window::Color {
    let main = app.get_webview_window("main");
    window_background_color_for(main.as_ref(), current_theme(app))
}

#[tauri::command]
pub(crate) fn set_window_theme(app: AppHandle, appearance: String) -> Result<(), String> {
    let theme = parse_theme(&appearance);
    if let Some(state) = app.try_state::<MenuState>() {
        if let Ok(mut stored) = state.theme.lock() {
            *stored = theme;
        }
    }
    for window in app.webview_windows().into_values() {
        if !crate::lifecycle::is_workspace_window(window.label()) {
            continue;
        }
        let _ = window.set_theme(theme);
        let background = window_background_color_for(Some(&window), theme);
        let _ = window.set_background_color(Some(background));
    }
    Ok(())
}

#[derive(Clone, Copy, Default, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub(crate) struct EditorMenuContext {
    can_delete: bool,
    can_format_note: bool,
    pad_canvas_focused: bool,
    can_find: bool,
    can_navigate_back: bool,
    can_navigate_forward: bool,
    can_toggle_inspector: bool,
    pad_active: bool,
    inspector_visible: bool,
    focus_mode: bool,
}

impl EditorMenuContext {
    fn enabled(self, id: &str) -> Option<bool> {
        match id {
            "file.delete" => Some(self.can_delete),
            "file.attach" | "menu.highlight" | "menu.textColor" | "menu.checklist" | "menu.outline" =>
                Some(self.can_format_note),
            "edit.find" => Some(self.can_find),
            "view.back" => Some(self.can_navigate_back),
            "view.forward" => Some(self.can_navigate_forward),
            "view.inspector" => Some(self.can_toggle_inspector),
            "format.insertLink" | "format.bold" | "format.italic" | "format.underline" =>
                Some(self.can_format_note || self.pad_canvas_focused),
            _ if id.starts_with("format.") => Some(self.can_format_note),
            _ => None,
        }
    }
}

#[derive(Clone, Serialize)]
struct MenuAction {
    id: String,
}

type Row = (&'static str, &'static str, &'static str, Option<&'static str>);

fn label(english: bool, chinese: &'static str, english_text: &'static str) -> &'static str {
    if english { english_text } else { chinese }
}

fn system_prefers_english() -> bool {
    aexus_note_core::system_prefers_english()
}

fn focused_editor(app: &AppHandle) -> Option<WebviewWindow> {
    app.webview_windows().into_values().find(|window| {
        crate::lifecycle::is_editor_window(window.label()) && window.is_focused().unwrap_or(false)
    })
}

fn editor_context(app: &AppHandle, label: &str) -> EditorMenuContext {
    if crate::lifecycle::is_global_barrier_pending(app) {
        return EditorMenuContext::default();
    }
    let Some(state) = app.try_state::<MenuState>() else { return EditorMenuContext::default(); };
    state.contexts.lock().ok().and_then(|contexts| contexts.get(label).copied()).unwrap_or_default()
}

fn apply_editor_context(menu: &Submenu<tauri::Wry>, context: EditorMenuContext) -> tauri::Result<()> {
    for item in menu.items()? {
        let enabled = context.enabled(item.id().as_ref());
        match item {
            MenuItemKind::MenuItem(item) => {
                if let Some(enabled) = enabled { item.set_enabled(enabled)?; }
            }
            MenuItemKind::Submenu(submenu) => {
                if let Some(enabled) = enabled { submenu.set_enabled(enabled)?; }
                apply_editor_context(&submenu, context)?;
            }
            _ => {}
        }
    }
    Ok(())
}

fn update_view_labels(menu: &Submenu<tauri::Wry>, context: EditorMenuContext, english: bool) -> tauri::Result<()> {
    if let Some(MenuItemKind::MenuItem(item)) = menu.get("view.inspector") {
        item.set_text(match (context.pad_active, context.inspector_visible) {
            (true, true) => label(english, "隐藏右侧分屏笔记", "Hide Split Note"),
            (true, false) => label(english, "显示右侧分屏笔记", "Show Split Note"),
            (false, true) => label(english, "隐藏右侧检查器", "Hide Inspector"),
            (false, false) => label(english, "显示右侧检查器", "Show Inspector"),
        })?;
    }
    if let Some(MenuItemKind::MenuItem(item)) = menu.get("view.focus") {
        item.set_text(if context.focus_mode {
            label(english, "退出专注模式", "Exit Focus Mode")
        } else {
            label(english, "进入专注模式", "Enter Focus Mode")
        })?;
    }
    Ok(())
}

fn update_focused_menu(app: &AppHandle) -> tauri::Result<()> {
    let Some(menu) = app.menu() else { return Ok(()); };
    let focused = focused_editor(app);
    let context = focused.as_ref().map(|window| editor_context(app, window.label())).unwrap_or_default();
    for id in ["menu.file", "menu.edit", "menu.format", "menu.view"] {
        if let Some(MenuItemKind::Submenu(submenu)) = menu.get(id) {
            apply_editor_context(&submenu, context)?;
            if id == "menu.view" {
                // Detached editors forward these commands to the main workspace.
                let main = editor_context(app, "main");
                let english = app.try_state::<MenuState>()
                    .and_then(|state| state.english.lock().ok().map(|value| *value))
                    .unwrap_or(true);
                update_view_labels(&submenu, main, english)?;
            }
        }
    }
    if let Some(MenuItemKind::Submenu(window)) = menu.get(WINDOW_SUBMENU_ID) {
        if let Some(MenuItemKind::Check(item)) = window.get("window.floatOnTop") {
            item.set_enabled(focused.is_some())?;
            item.set_checked(focused.is_some_and(|window| window.is_always_on_top().unwrap_or(false)))?;
        }
    }
    Ok(())
}

pub(crate) fn refresh_focused_context(app: &AppHandle) {
    #[cfg(debug_assertions)]
    if crate::audit::is_active(app) {
        return;
    }
    if let Err(error) = update_focused_menu(app) {
        eprintln!("Unable to update the focused editor's menu: {error}");
    }
}

pub(crate) fn forget_editor(app: &AppHandle, label: &str) {
    if let Some(state) = app.try_state::<MenuState>() {
        if let Ok(mut contexts) = state.contexts.lock() {
            contexts.remove(label);
        };
    }
    refresh_focused_context(app);
}

fn append(app: &AppHandle, menu: &Submenu<tauri::Wry>, english: bool, rows: &[Row]) -> tauri::Result<()> {
    for &(id, chinese, english_text, key) in rows {
        if id.is_empty() {
            menu.append(&PredefinedMenuItem::separator(app)?)?;
        } else {
            let enabled = EditorMenuContext::default().enabled(id).unwrap_or(true);
            menu.append(&MenuItem::with_id(app, id,
                label(english, chinese, english_text).replace('&', "&&"), enabled, key)?)?;
        }
    }
    Ok(())
}

fn submenu(
    app: &AppHandle,
    id: &str,
    chinese: &'static str,
    english_text: &'static str,
    english: bool,
    rows: &[Row],
) -> tauri::Result<Submenu<tauri::Wry>> {
    let menu = Submenu::with_id(app, id,
        label(english, chinese, english_text).replace('&', "&&"), true)?;
    append(app, &menu, english, rows)?;
    Ok(menu)
}

fn file_menu(app: &AppHandle, english: bool) -> tauri::Result<Submenu<tauri::Wry>> {
    let quick_note_key = if cfg!(target_os = "macos") {
        "Ctrl+Alt+Cmd+N"
    } else {
        "Ctrl+Alt+Shift+N"
    };
    #[cfg(target_os = "macos")]
    let delete_key = Some("CmdOrCtrl+Backspace");
    #[cfg(not(target_os = "macos"))]
    let delete_key: Option<&str> = None;
    let menu = submenu(app, "menu.file", "文件", "File", english, &[
        ("file.quickOpen", "快速跳转…", "Quick Open…", Some("CmdOrCtrl+O")),
        ("", "", "", None),
        ("file.newNote", "新建笔记", "New Note", Some("CmdOrCtrl+N")),
        ("file.newPage", "新建页面", "New Page", Some("CmdOrCtrl+Alt+N")),
        ("file.newQuickNote", "新建快速笔记", "New Quick Note", Some(quick_note_key)),
        ("file.fromTemplate", "从模板新建笔记…", "New Note from Template…", None),
        ("", "", "", None),
        ("file.newFolder", "新建文件夹", "New Folder", Some("CmdOrCtrl+Shift+N")),
        ("file.newSmartFolder", "新建智能文件夹…", "New Smart Folder…", None),
        ("", "", "", None),
        ("file.duplicate", "复制笔记副本", "Duplicate Note", None),
        ("file.delete", "移到废纸篓", "Move to Trash", delete_key),
        ("file.openInWindow", "在新窗口中打开笔记", "Open Note in New Window", None),
        ("", "", "", None),
    ])?;
    menu.append(&submenu(app, "menu.import", "导入", "Import", english, &[
        ("file.import", "导入文件…", "Import Files…", None),
        ("file.importFolder", "导入文件夹…", "Import Folder…", None),
    ])?)?;
    menu.append(&submenu(app, "menu.export", "导出", "Export", english, &[
        ("file.export", "Markdown (.md)", "Markdown (.md)", None),
        ("file.exportHtml", "HTML (.html)", "HTML (.html)", None),
        ("file.exportPdf", "PDF (.pdf)", "PDF (.pdf)", None),
        ("file.exportRtf", "富文本 (.rtf)", "Rich Text (.rtf)", None),
        ("file.exportText", "纯文本 (.txt)", "Plain Text (.txt)", None),
        ("", "", "", None),
        ("file.exportAll", "导出全部笔记为 Markdown…", "Export All Notes as Markdown…", None),
    ])?)?;
    menu.append(&submenu(app, "menu.backup", "备份", "Backup", english, &[
        ("file.backup", "创建备份 (.aexusbackup)…", "Create Backup (.aexusbackup)…", None),
        ("file.restore", "恢复备份…", "Restore Backup…", None),
    ])?)?;
    append(app, &menu, english, &[
        ("", "", "", None),
        ("file.attach", "添加附件…", "Attach File…", None),
        ("file.closeLocked", "锁定全部加密笔记", "Close All Locked Notes", Some("CmdOrCtrl+L")),
        ("", "", "", None),
        ("file.print", "打印 / 存储为 PDF…", "Print / Save as PDF…", Some("CmdOrCtrl+P")),
        ("file.close", "关闭窗口", "Close Window", Some("CmdOrCtrl+W")),
    ])?;
    #[cfg(not(target_os = "macos"))]
    append(app, &menu, english, &[
        ("", "", "", None),
        ("app.settings", "设置…", "Settings…", Some("CmdOrCtrl+,")),
        ("app.quit", "退出 Aexus-Note", "Quit Aexus-Note", Some("CmdOrCtrl+Q")),
    ])?;
    Ok(menu)
}

fn edit_menu(app: &AppHandle, english: bool) -> tauri::Result<Submenu<tauri::Wry>> {
    let menu = submenu(app, "menu.edit", "编辑", "Edit", english, &[
        ("edit.undo", "撤销", "Undo", Some("CmdOrCtrl+Z")),
        ("edit.redo", "重做", "Redo", Some("CmdOrCtrl+Shift+Z")),
        ("", "", "", None),
    ])?;
    menu.append(&PredefinedMenuItem::cut(app, Some(label(english, "剪切", "Cut")))?)?;
    menu.append(&PredefinedMenuItem::copy(app, Some(label(english, "复制", "Copy")))?)?;
    menu.append(&PredefinedMenuItem::paste(app, Some(label(english, "粘贴", "Paste")))?)?;
    menu.append(&PredefinedMenuItem::select_all(app, Some(label(english, "全选", "Select All")))?)?;
    append(app, &menu, english, &[
        ("", "", "", None),
        ("edit.link", "全局搜索…", "Global Search…", Some("CmdOrCtrl+K")),
        ("edit.find", "在笔记中查找…", "Find in Note…", Some("CmdOrCtrl+F")),
        ("edit.searchNotes", "搜索笔记…", "Search Notes…", Some("CmdOrCtrl+Alt+F")),
        ("edit.searchEverything", "搜索全部内容…", "Search Everything…", Some("CmdOrCtrl+Shift+F")),
    ])?;
    Ok(menu)
}

fn format_menu(app: &AppHandle, english: bool) -> tauri::Result<Submenu<tauri::Wry>> {
    let menu = submenu(app, "menu.format", "格式", "Format", english, &[
        ("format.title", "标题", "Title", Some("CmdOrCtrl+Shift+T")),
        ("format.heading", "一级标题", "Heading", Some("CmdOrCtrl+Shift+H")),
        ("format.subheading", "二级标题", "Subheading", Some("CmdOrCtrl+Shift+J")),
        ("format.body", "正文", "Body", Some("CmdOrCtrl+Shift+B")),
        ("format.monostyled", "等宽文本", "Monostyled", Some("CmdOrCtrl+Shift+M")),
        ("format.quote", "引用", "Block Quote", Some("CmdOrCtrl+'")),
        ("", "", "", None),
        ("format.checklist", "核对清单", "Checklist", Some("CmdOrCtrl+Shift+L")),
        ("format.bulletList", "项目符号列表", "Bulleted List", None),
        ("format.dashedList", "短横线列表", "Dashed List", None),
        ("format.numberedList", "编号列表", "Numbered List", None),
        ("", "", "", None),
        ("format.bold", "粗体", "Bold", Some("CmdOrCtrl+B")),
        ("format.italic", "斜体", "Italic", Some("CmdOrCtrl+I")),
        ("format.underline", "下划线", "Underline", Some("CmdOrCtrl+U")),
        ("format.strikethrough", "删除线", "Strikethrough", None),
        ("format.inlineCode", "行内代码", "Inline Code", None),
        ("", "", "", None),
        ("format.increaseFontSize", "增大字号", "Bigger", None),
        ("format.decreaseFontSize", "减小字号", "Smaller", None),
        ("format.resetFontSize", "重置字号", "Reset Font Size", None),
    ])?;
    menu.append(&submenu(app, "menu.highlight", "高亮", "Highlight", english, &[
        ("format.highlight.purple", "紫色", "Purple", None),
        ("format.highlight.pink", "粉色", "Pink", None),
        ("format.highlight.orange", "橙色", "Orange", None),
        ("format.highlight.mint", "薄荷绿", "Mint", None),
        ("format.highlight.blue", "蓝色", "Blue", None),
        ("", "", "", None),
        ("format.highlight.none", "移除高亮", "Remove Highlight", None),
    ])?)?;
    menu.append(&submenu(app, "menu.textColor", "文字颜色", "Text Color", english, &[
        ("format.color.graphite", "灰色", "Gray", None),
        ("format.color.red", "猩红", "Crimson Red", None),
        ("format.color.orange", "珊瑚橙", "Coral Orange", None),
        ("format.color.amber", "琥珀金", "Amber Gold", None),
        ("format.color.green", "翡翠绿", "Emerald Green", None),
        ("format.color.teal", "青色", "Teal", None),
        ("format.color.blue", "钴蓝", "Cobalt Blue", None),
        ("format.color.indigo", "靛蓝", "Indigo", None),
        ("format.color.purple", "皇家紫", "Royal Purple", None),
        ("format.color.pink", "玫瑰粉", "Rose Pink", None),
        ("", "", "", None),
        ("format.color.custom", "自定颜色…", "Custom Color…", None),
        ("format.color.default", "恢复默认颜色", "Reset to Default", None),
    ])?)?;
    append(app, &menu, english, &[
        ("format.clearFormatting", "清除格式", "Clear Formatting", None),
        ("", "", "", None),
        ("format.insertLink", "添加链接…", "Add Link…", Some("CmdOrCtrl+Alt+K")),
        ("format.table", "表格", "Table", Some("CmdOrCtrl+Alt+T")),
        ("format.sketch", "手绘草图", "Inline Sketch", None),
        ("format.audio", "语音录制", "Audio Recording", None),
        ("format.latex", "LaTeX 公式", "LaTeX Equation", None),
        ("format.divider", "分隔线", "Horizontal Divider", None),
        ("", "", "", None),
        ("format.databaseTable", "嵌入数据表", "Inline Database Block", None),
        ("format.databaseBoard", "嵌入看板块", "Kanban Board Block", None),
        ("format.databaseList", "嵌入列表数据库", "List Database Block", None),
        ("", "", "", None),
    ])?;
    menu.append(&submenu(app, "menu.checklist", "清单操作", "Checklist Actions", english, &[
        ("format.checkAll", "全部勾选", "Check All", None),
        ("format.uncheckAll", "全部取消勾选", "Uncheck All", None),
        ("format.deleteChecked", "删除已勾选项目", "Delete Checked Items", None),
    ])?)?;
    menu.append(&submenu(app, "menu.outline", "大纲与缩进", "Outline & Indentation", english, &[
        ("format.indent", "增加缩进", "Indent", None),
        ("format.outdent", "减少缩进", "Outdent", None),
        ("format.moveLineUp", "上移一行", "Move Line Up", None),
        ("format.moveLineDown", "下移一行", "Move Line Down", None),
        ("", "", "", None),
        ("format.collapseAll", "折叠全部标题", "Collapse All Headings", None),
        ("format.expandAll", "展开全部标题", "Expand All Headings", None),
    ])?)?;
    Ok(menu)
}

fn view_menu(app: &AppHandle, english: bool) -> tauri::Result<Submenu<tauri::Wry>> {
    let menu = submenu(app, "menu.view", "显示", "View", english, &[
        ("view.list", "列表视图", "as List", Some("CmdOrCtrl+1")),
        ("view.gallery", "画廊视图", "as Gallery", Some("CmdOrCtrl+2")),
        ("view.attachments", "附件中心", "Show Attachments Browser", Some("CmdOrCtrl+3")),
        ("", "", "", None),
        ("view.pages", "页面与数据库", "Pages & Databases", Some("CmdOrCtrl+7")),
        ("", "", "", None),
        ("view.zoomIn", "放大", "Zoom In", Some("CmdOrCtrl+=")),
        ("view.zoomOut", "缩小", "Zoom Out", Some("CmdOrCtrl+-")),
        ("view.actualSize", "实际大小", "Actual Size", Some("CmdOrCtrl+0")),
        ("", "", "", None),
        ("view.back", "返回", "Back", Some("CmdOrCtrl+[")),
        ("view.forward", "前进", "Forward", Some("CmdOrCtrl+]")),
        ("", "", "", None),
        ("view.sidebar", "切换侧边栏", "Toggle Sidebar", Some("CmdOrCtrl+Alt+S")),
        ("view.inspector", "显示右侧检查器", "Show Inspector", Some("CmdOrCtrl+Alt+I")),
        ("view.ai", "切换 AI 助手", "Toggle AI Assistant", Some("CmdOrCtrl+J")),
        ("view.focus", "进入专注模式", "Enter Focus Mode", Some("CmdOrCtrl+Alt+D")),
        ("", "", "", None),
    ])?;
    menu.append(&submenu(app, "menu.language", "语言 / Language", "Language / 语言", english, &[
        ("view.language.system", "跟随系统", "System", None),
        ("view.language.zhHans", "简体中文", "简体中文", None),
        ("view.language.en", "English", "English", None),
    ])?)?;
    let notes_key = if cfg!(target_os = "macos") { "Ctrl+1" } else { "Ctrl+Alt+1" };
    let pad_key = if cfg!(target_os = "macos") { "Ctrl+2" } else { "Ctrl+Alt+2" };
    let map_key = if cfg!(target_os = "macos") { "Ctrl+3" } else { "Ctrl+Alt+3" };
    let attachments_key = if cfg!(target_os = "macos") { "Ctrl+4" } else { "Ctrl+Alt+4" };
    let tags_key = if cfg!(target_os = "macos") { "Ctrl+5" } else { "Ctrl+Alt+5" };
    let trash_key = if cfg!(target_os = "macos") { "Ctrl+6" } else { "Ctrl+Alt+6" };
    append(app, &menu, english, &[
        ("", "", "", None),
        ("view.notes", "Notes · 笔记与页面", "Notes & Pages", Some(notes_key)),
        ("view.pad", "Pad · 画板", "Pad · Canvas", Some(pad_key)),
        ("view.map", "Map · 笔记拓扑与脑图", "Map · Topology & Mind Map", Some(map_key)),
        ("view.sidebarAttachments", "附件中心", "Attachments", Some(attachments_key)),
        ("view.tags", "标签与智能文件夹", "Tags & Smart Folders", Some(tags_key)),
        ("view.trash", "最近删除", "Recently Deleted", Some(trash_key)),
    ])?;
    Ok(menu)
}

pub(crate) fn build(app: &AppHandle, english: bool) -> tauri::Result<Menu<tauri::Wry>> {
    let menu = Menu::new(app)?;
    let about = AboutMetadata {
        name: app.config().product_name.clone(),
        version: Some(app.package_info().version.to_string()),
        ..Default::default()
    };
    #[cfg(target_os = "macos")]
    {
        let application = Submenu::new(app, "Aexus-Note", true)?;
        application.append(&PredefinedMenuItem::about(
            app,
            Some(label(english, "关于 Aexus-Note", "About Aexus-Note")),
            Some(about),
        )?)?;
        append(app, &application, english, &[
            ("", "", "", None),
            ("app.settings", "设置…", "Settings…", Some("CmdOrCtrl+,")),
            ("", "", "", None),
        ])?;
        application.append(&PredefinedMenuItem::services(app, Some(label(english, "服务", "Services")))?)?;
        application.append(&PredefinedMenuItem::separator(app)?)?;
        application.append(&PredefinedMenuItem::hide(app, Some(label(english, "隐藏 Aexus-Note", "Hide Aexus-Note")))?)?;
        application.append(&PredefinedMenuItem::hide_others(app, Some(label(english, "隐藏其他", "Hide Others")))?)?;
        application.append(&PredefinedMenuItem::show_all(app, Some(label(english, "全部显示", "Show All")))?)?;
        append(app, &application, english, &[
            ("", "", "", None),
            ("app.quit", "退出 Aexus-Note", "Quit Aexus-Note", Some("CmdOrCtrl+Q")),
        ])?;
        menu.append(&application)?;
    }
    menu.append(&file_menu(app, english)?)?;
    menu.append(&edit_menu(app, english)?)?;
    menu.append(&format_menu(app, english)?)?;
    menu.append(&view_menu(app, english)?)?;
    let window = submenu(app, WINDOW_SUBMENU_ID, "窗口", "Window", english, &[])?;
    window.append(&PredefinedMenuItem::minimize(app, Some(label(english, "最小化", "Minimize")))?)?;
    #[cfg(target_os = "macos")]
    window.append(&PredefinedMenuItem::maximize(app, Some(label(english, "缩放", "Zoom")))?)?;
    #[cfg(not(target_os = "macos"))]
    window.append(&PredefinedMenuItem::maximize(app, Some(label(english, "最大化", "Maximize")))?)?;
    window.append(&PredefinedMenuItem::separator(app)?)?;
    window.append(&CheckMenuItem::with_id(app, "window.floatOnTop",
        label(english, "窗口置顶", "Float on Top"), false, false, None::<&str>)?)?;
    append(app, &window, english, &[("window.quickNote", "显示快速笔记窗口", "Show Quick Note", None)])?;
    menu.append(&window)?;
    let help = submenu(app, HELP_SUBMENU_ID, "帮助", "Help", english, &[
        ("help.welcome", "欢迎与交互功能导览…", "Welcome & Interactive Tour…", None),
        ("help.shortcuts", "快捷键速查…", "Keyboard Shortcuts…", Some("CmdOrCtrl+/")),
        ("", "", "", None),
        ("help.loadShowcase", "载入全功能示例工作区", "Load Showcase Sample Workspace", None),
    ])?;
    #[cfg(not(target_os = "macos"))]
    {
        help.append(&PredefinedMenuItem::separator(app)?)?;
        help.append(&PredefinedMenuItem::about(
            app,
            Some(label(english, "关于 Aexus-Note", "About Aexus-Note")),
            Some(about),
        )?)?;
    }
    menu.append(&help)?;
    Ok(menu)
}

#[tauri::command]
pub(crate) fn set_menu_language(app: AppHandle, language: String) -> Result<(), String> {
    #[cfg(debug_assertions)]
    if crate::audit::is_active(&app) {
        return Ok(());
    }
    let language = language.trim().to_lowercase();
    let english = if language.starts_with("zh") {
        false
    } else if language.starts_with("en") {
        true
    } else {
        system_prefers_english()
    };
    // Every webview reports its preferences. Reuse a menu already installed
    // for this language, and never hold a guard while calling the native UI.
    let state = app.state::<MenuState>();
    if state.english.lock().is_ok_and(|current| *current == english) {
        return Ok(());
    }
    let menu = build(&app, english).map_err(|error| error.to_string())?;
    app.set_menu(menu).map_err(|error| error.to_string())?;
    #[cfg(not(target_os = "macos"))]
    for (label, window) in app.webview_windows() {
        if label != "main" {
            let _ = window.remove_menu();
        }
    }
    *state.english.lock().map_err(|error| error.to_string())? = english;
    update_focused_menu(&app).map_err(|error| error.to_string())
}

#[tauri::command]
pub(crate) fn set_menu_context(
    app: AppHandle,
    window: WebviewWindow,
    context: EditorMenuContext,
) -> Result<(), String> {
    #[cfg(debug_assertions)]
    if crate::audit::is_active(&app) {
        return Ok(());
    }
    if !crate::lifecycle::is_editor_window(window.label()) {
        return Ok(());
    }
    let state = app.state::<MenuState>();
    state.contexts.lock()
        .map_err(|_| "The editor menu context is unavailable.".to_owned())?
        .insert(window.label().to_owned(), context);
    // Unfocused frontends may update their cache, but never the active native menu.
    if window.is_focused().map_err(|error| error.to_string())? {
        update_focused_menu(&app).map_err(|error| error.to_string())?;
    }
    Ok(())
}

#[tauri::command]
pub(crate) fn set_window_floating(app: AppHandle, window: WebviewWindow, floating: Option<bool>) -> Result<bool, String> {
    if !crate::lifecycle::is_editor_window(window.label()) {
        return Err("Only editor windows can float.".to_owned());
    }
    let next = match floating {
        Some(value) => value,
        None => !window.is_always_on_top().map_err(|error| error.to_string())?,
    };
    window.set_always_on_top(next).map_err(|error| error.to_string())?;
    refresh_focused_context(&app);
    Ok(next)
}

fn is_global_command(id: &str) -> bool {
    matches!(
        id,
        "file.quickOpen" | "file.newNote" | "file.newPage" | "file.newQuickNote" | "file.fromTemplate"
            | "file.newFolder" | "file.newSmartFolder" | "file.import" | "file.importFolder"
            | "file.exportAll" | "file.backup" | "file.restore" | "file.closeLocked"
            | "app.settings" | "window.quickNote"
            | "help.welcome" | "help.shortcuts" | "help.loadShowcase"
            | "edit.link" | "edit.searchNotes" | "edit.searchEverything"
            | "view.list" | "view.gallery" | "view.attachments" | "view.sidebarAttachments"
            | "view.pages" | "view.pad" | "view.map" | "view.notes" | "view.tags" | "view.trash"
            | "view.ai" | "view.language.system" | "view.language.zhHans" | "view.language.en"
    )
}

#[tauri::command]
pub(crate) fn dispatch_menu_command(app: AppHandle, window: WebviewWindow, id: String) -> Result<(), String> {
    if !crate::lifecycle::is_workspace_window(window.label()) && window.label() != crate::settings_window::LABEL {
        return Err("Only workspace windows can dispatch menu commands.".to_owned());
    }
    handle_menu_command(&app, id.trim());
    Ok(())
}

pub(crate) fn on_menu_event(app: &AppHandle, event: MenuEvent) {
    handle_menu_command(app, event.id().as_ref());
}

/// Maps native menu commands that share `Cmd/Ctrl+1..3` accelerators with the standalone
/// Settings window tabs (plus explicit `settings.tab.*` commands) to tab indices `0..=3`.
///
/// `view.map` is bound to `Ctrl+3` (macOS) / `Ctrl+Alt+3` and MUST NOT be mapped here so it
/// routes to the main workspace; `Cmd/Ctrl+4` has no conflicting native menu item and reaches
/// `SettingsPanel`'s keydown listener directly (and `settings.tab.3` works via menu/IPC).
fn settings_tab_for_menu_id(id: &str) -> Option<u8> {
    match id {
        "view.list" | "settings.tab.0" => Some(0),
        "view.gallery" | "settings.tab.1" => Some(1),
        "view.attachments" | "settings.tab.2" => Some(2),
        "settings.tab.3" => Some(3),
        _ => None,
    }
}

fn handle_menu_command(app: &AppHandle, id: &str) {
    #[cfg(debug_assertions)]
    if crate::audit::is_active(app) {
        return;
    }
    if let Err(error) = crate::session_monitor::record_activity(app) {
        crate::events::native_error(app, "session.activity", None, &error);
    }
    if id == "app.quit" {
        if !crate::lifecycle::is_quit_pending(app) {
            app.exit(0);
        }
        return;
    }
    if crate::lifecycle::is_global_barrier_pending(app) {
        return;
    }
    let global_command = is_global_command(id);
    if let Some(settings) = app.get_webview_window(crate::settings_window::LABEL)
        .filter(|window| window.is_focused().unwrap_or(false))
    {
        match id {
            "app.settings" => return,
            "file.close" => {
                if let Err(error) = settings.close() {
                    eprintln!("Unable to deliver Settings command {id}: {error}");
                }
                return;
            }
            _ if settings_tab_for_menu_id(id).is_some() => {
                let tab = settings_tab_for_menu_id(id).unwrap_or(0);
                if let Err(error) = settings.emit("aexus://settings-tab", tab) {
                    eprintln!("Unable to deliver Settings command {id}: {error}");
                }
                return;
            }
            "view.zoomIn" | "view.zoomOut" | "view.actualSize" => {
                if let Err(error) = app.emit_to(
                    crate::settings_window::LABEL,
                    "aexus://menu",
                    MenuAction { id: id.to_owned() },
                ) {
                    eprintln!("Unable to deliver Settings command {id}: {error}");
                }
                return;
            }
            "view.language.system" | "view.language.zhHans" | "view.language.en" => {
                if let Err(error) = app.emit_to("main", "aexus://menu", MenuAction { id: id.to_owned() }) {
                    eprintln!("Unable to deliver menu command {id}: {error}");
                }
                return;
            }
            _ if global_command => {
                if let Some(main) = app.get_webview_window("main") {
                    if id != "window.quickNote" {
                        let _ = main.unminimize().and_then(|()| main.show()).and_then(|()| main.set_focus());
                    }
                    let forwarded = if id == "view.sidebarAttachments" { "view.attachments" } else { id };
                    if let Err(error) = app.emit_to("main", "aexus://menu", MenuAction { id: forwarded.to_owned() }) {
                        eprintln!("Unable to deliver menu command {forwarded}: {error}");
                    }
                }
                return;
            }
            _ => return,
        }
    }
    // The sidebar shortcut shares the browser command, but only Cmd/Ctrl+3 selects a Settings tab.
    let id = if id == "view.sidebarAttachments" { "view.attachments" } else { id };
    let window = match focused_editor(app) {
        Some(window) => window,
        None if global_command => {
            let Some(main) = app.get_webview_window("main") else { return; };
            let keeps_main_hidden = matches!(
                id,
                "app.settings" | "window.quickNote" | "view.language.system" | "view.language.zhHans" | "view.language.en"
            );
            if !keeps_main_hidden {
                let _ = main.unminimize().and_then(|()| main.show()).and_then(|()| main.set_focus());
            }
            main
        }
        None => return,
    };
    if editor_context(app, window.label()).enabled(id) == Some(false) { return; }
    match id {
        "file.close" => {
            if let Err(error) = window.close() {
                eprintln!("Unable to request window close: {error}");
            }
        }
        "window.floatOnTop" => {
            if let Err(error) = set_window_floating(app.clone(), window, None) {
                eprintln!("Unable to update the window level: {error}");
                refresh_focused_context(app);
            }
        }
        _ => {
            if let Err(error) = app.emit_to(window.label(), "aexus://menu", MenuAction { id: id.to_owned() }) {
                eprintln!("Unable to deliver menu command {id}: {error}");
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{is_global_command, settings_tab_for_menu_id, EditorMenuContext};

    #[test]
    fn settings_window_tab_routing_does_not_hijack_view_map() {
        assert_eq!(settings_tab_for_menu_id("view.list"), Some(0));
        assert_eq!(settings_tab_for_menu_id("view.gallery"), Some(1));
        assert_eq!(settings_tab_for_menu_id("view.attachments"), Some(2));
        assert_eq!(settings_tab_for_menu_id("settings.tab.0"), Some(0));
        assert_eq!(settings_tab_for_menu_id("settings.tab.1"), Some(1));
        assert_eq!(settings_tab_for_menu_id("settings.tab.2"), Some(2));
        assert_eq!(settings_tab_for_menu_id("settings.tab.3"), Some(3));
        // `view.map` is Ctrl+3 and `view.pad` is Ctrl+2; neither may hijack Settings tabs.
        assert_eq!(settings_tab_for_menu_id("view.map"), None);
        assert_eq!(settings_tab_for_menu_id("view.pad"), None);
        assert_eq!(settings_tab_for_menu_id("view.sidebarAttachments"), None);
    }

    #[test]
    fn menu_distinguishes_editable_notes_and_the_pad_canvas() {
        let empty = EditorMenuContext::default();
        assert_eq!(empty.enabled("format.bold"), Some(false));
        assert_eq!(empty.enabled("file.newNote"), None);
        let note = EditorMenuContext { can_format_note: true, can_find: true, ..empty };
        assert_eq!(note.enabled("file.attach"), Some(true));
        assert_eq!(note.enabled("menu.highlight"), Some(true));
        assert_eq!(empty.enabled("view.inspector"), Some(false));
        let pad = EditorMenuContext {
            pad_canvas_focused: true, can_find: true, can_toggle_inspector: true, ..empty
        };
        assert_eq!(pad.enabled("view.inspector"), Some(true));
        assert_eq!(pad.enabled("format.bold"), Some(true));
        assert_eq!(pad.enabled("format.insertLink"), Some(true));
        assert_eq!(pad.enabled("format.table"), Some(false));
        assert_eq!(pad.enabled("edit.find"), Some(true));
        assert_eq!(pad.enabled("view.forward"), Some(false));
    }

    #[test]
    fn global_commands_match_actual_menu_ids() {
        for id in [
            "file.quickOpen", "file.newNote", "file.newPage", "file.newQuickNote",
            "file.fromTemplate", "file.newFolder", "file.newSmartFolder", "file.import",
            "file.importFolder", "file.exportAll", "file.backup", "file.restore",
            "file.closeLocked", "app.settings", "window.quickNote", "help.welcome",
            "help.shortcuts", "help.loadShowcase", "edit.link", "edit.searchNotes",
            "edit.searchEverything", "view.list", "view.gallery", "view.attachments",
            "view.sidebarAttachments", "view.pages", "view.pad", "view.map",
            "view.notes", "view.tags", "view.trash", "view.ai", "view.language.system",
            "view.language.zhHans", "view.language.en",
        ] {
            assert!(is_global_command(id), "expected {id} to be global");
        }
        for editor_only in [
            "format.bold", "file.delete", "edit.find", "file.close",
            "file.quickNote", "view.canvas", "view.workspace", "app.shortcuts",
        ] {
            assert!(!is_global_command(editor_only), "expected {editor_only} NOT to be global");
        }
    }
}
