import { createContext, useContext, useEffect, useMemo, useState } from "react";
import type { ReactNode } from "react";
import { Node } from "@tiptap/core";
import { NodeViewWrapper, ReactNodeViewRenderer, type NodeViewProps } from "@tiptap/react";
import { ChevronDown, Code2, FileCode, FileText, LayoutPanelTop, Link2, Network, PanelsTopLeft, Plus, Search, Workflow } from "lucide-react";
import { request } from "../../api";
import { useWorkspaceStore, withWorkspaceWriteBarrier } from "../../store";
import { Dialog } from "../common/Dialog";
import { isImeEvent } from "../common/keyboard";
import { Dropdown } from "../common/Dropdown";
import { formatForDisplay } from "../common/formulaDisplay";
import { useLanguage } from "../common/useLanguage";
import { STUDIO_PAGE_SPECS, createStudioPageInit, type StudioPageKind } from "../workspace/studioPageCatalog";
import { makeRun, record, text } from "./model";
import type { JsonRecord, NoteEditorProps } from "./types";
import { targetKinds, targetOf, visualTargets, type DisplayMode, type TargetKind, type VisualTarget } from "./visualTargets";

const icons = { note: FileText, page: FileCode, pad: Workflow, diagram: Code2, map: Network, mindmap: Network };
const labels = { note: "Note", page: "Page", pad: "Pad", diagram: "Diagram", map: "Map", mindmap: "XMind" };
const destinations = { note: "notes", page: "notion", pad: "drawio", diagram: "drawio", map: "map", mindmap: "map" };
type Preview = VisualTarget & { title: string; subtitle?: string; badge?: string; deleted?: boolean; pageKind?: string; skeletonKey?: string; svgPreview?: string };
type Pad = { id: string; title: string; padKind: string; svgPreview?: string; diagramType?: string };
const LinkContext = createContext<{ previews: Map<string, Preview>; open: (target: VisualTarget) => void }>({ previews: new Map(), open: () => {} });

async function catalog(noteId?: string): Promise<Preview[]> {
  const [tree, pads, maps] = await Promise.all([
    request<{id: string; title: string; kind: string; isDeleted: boolean; isLocked: boolean}[]>("tree.list", { projection: "sidebar" }),
    request<Pad[]>("canvas.list"),
    request<{id: string; title: string; mapKind: string}[]>("topology.list"),
  ]);
  return [
    ...tree.filter(row => !row.isDeleted && !row.isLocked && row.id !== noteId).map((row): Preview =>
      ({ id: row.id, title: row.title, kind: row.kind === "notes" ? "note" : "page" })),
    ...pads.map((pad): Preview => ({ ...pad, kind: pad.padKind === "code" ? "diagram" : "pad", subtitle: pad.diagramType })),
    ...maps.map((map): Preview => ({ ...map, kind: map.mapKind === "mindmap" ? "mindmap" : "map" })),
  ];
}

async function resolveLinks(items: VisualTarget[]) {
  const result = new Map<string, Preview>();
  if (!items.length) return result;
  const batch = await request<{items: Preview[]}>("entity.preview.batch", { items }).catch(() => null);
  const previews = batch?.items ?? await catalog();
  const wanted = new Set(items.map(item => item.kind + ":" + item.id));
  for (const p of previews) if (wanted.has(p.kind + ":" + p.id)) result.set(p.kind + ":" + p.id, p);
  // canvas.list masks previews of pads bound to protected notes. Never store SVG in a note.
  if (batch && items.some(item => item.kind === "pad" || item.kind === "diagram")) {
    const pads = await request<Pad[]>("canvas.list").catch(() => []);
    for (const pad of pads) {
      const item = result.get((pad.padKind === "code" ? "diagram:" : "pad:") + pad.id);
      if (item && !item.deleted) item.svgPreview = pad.svgPreview;
    }
  }
  return result;
}

export function LinkProvider({ segments, revision, onOpenEntity, onOpenNote, children }: Pick<NoteEditorProps, "revision" | "onOpenEntity" | "onOpenNote"> & { segments: unknown[]; children: ReactNode }) {
  const key = useMemo(() => JSON.stringify(visualTargets(segments)), [segments]);
  const [previews, setPreviews] = useState(new Map<string, Preview>());
  useEffect(() => {
    let active = true;
    const clear = () => { active = false; setPreviews(new Map()); };
    window.addEventListener("aexus:note-visibility-invalidated", clear);
    resolveLinks(JSON.parse(key)).then(result => { if (active) setPreviews(result); }, () => { if (active) clear(); });
    return () => { active = false; window.removeEventListener("aexus:note-visibility-invalidated", clear); };
  }, [key, revision]);
  const value = useMemo(() => ({ previews, open: ({kind, id}: VisualTarget) => {
    if (kind === "note" && onOpenNote) return onOpenNote(id);
    if (onOpenEntity) return onOpenEntity(id, destinations[kind]);
    useWorkspaceStore.getState().navigateTo(kind === "page" ? "pages" : kind === "note" ? "notes" : kind === "diagram" ? "pad" : kind === "mindmap" ? "map" : kind, id);
  }}), [previews, onOpenEntity, onOpenNote]);
  return <LinkContext.Provider value={value}>{children}</LinkContext.Provider>;
}

function modes(t: ReturnType<typeof useLanguage>) {
  return [
    ["preview", t("预览卡片", "Preview card"), PanelsTopLeft],
    ["card", t("图文行内链接", "Inline with icon"), LayoutPanelTop],
    ["inline", t("文字链接", "Text link"), Link2],
  ] as const;
}

export function VisualLink({ value, change }: { value: JsonRecord; change?: (mode: DisplayMode) => void }) {
  const t = useLanguage();
  const { previews, open } = useContext(LinkContext);
  const target = targetOf(value);
  if (!target) return <span>{t("无效链接", "Invalid link")}</span>;
  const { kind, id } = target;
  const p = previews.get(kind + ":" + id);
  const Icon = icons[kind];
  const mode = value.displayMode ?? "preview";
  const preview = mode === "preview";
  const title = p?.deleted ? t("目标已删除", "Deleted") : p?.badge === "locked" ? t("已锁定的笔记", "Locked note") : formatForDisplay(p?.title ?? "") || labels[kind];
  const svg = preview && p?.svgPreview;
  return <span className={"ax-visual-link is-" + mode} contentEditable={false} onMouseDown={e => e.preventDefault()}>
    <button type="button" className="ax-visual-open" disabled={p?.deleted} onClick={() => open(target)} title={title}>
      {svg ? <img alt="" src={"data:image/svg+xml;charset=utf-8," + encodeURIComponent(svg)} /> : mode !== "inline" && <Icon size={preview ? 22 : 15} />}
      <span><strong>{title}</strong>{preview && <small>{[labels[kind], formatForDisplay(p?.subtitle ?? "") || p?.skeletonKey || p?.pageKind].filter(Boolean).join(" · ")}</small>}</span>
    </button>
    {change && <span className="ax-visual-modes">{modes(t).map(([key, label, Glyph]) =>
      <button key={key} type="button" title={label} aria-label={label} aria-pressed={key === mode} onClick={() => change(key)}><Glyph size={14} /></button>)}</span>}
  </span>;
}

function InlineReference({ node, editor, updateAttributes }: NodeViewProps) {
  const raw = record(node.attrs.raw), value = record(raw.visualLink);
  return <NodeViewWrapper as="span" className="ax-visual-wrapper" contentEditable={false}>
    <VisualLink value={value} change={editor.isEditable ? displayMode => updateAttributes({ raw: { ...raw, visualLink: { ...value, displayMode } } }) : undefined} />
  </NodeViewWrapper>;
}

export function parseVisualLink(el: Element) {
  try {
    const value = record(JSON.parse(el.getAttribute("data-aexus-visual-link") ?? ""));
    const target = targetOf(value);
    if (!target) return null;
    const mode = value.displayMode === "inline" || value.displayMode === "card" ? value.displayMode : "preview";
    return { ...referenceRun(target, mode), text: el.textContent || labels[target.kind] };
  } catch { return null; }
}

export const AexusVisualLink = Node.create({
  name: "aexusVisualLink", group: "inline", inline: true, atom: true, selectable: true,
  addAttributes: () => ({ raw: { default: null, rendered: false } }),
  parseHTML: () => [{ tag: "span[data-aexus-visual-link]", getAttrs: el => {
    const raw = parseVisualLink(el);
    return raw ? { raw } : false;
  } }],
  renderHTML: ({ node }) => ["span", { "data-aexus-visual-link": JSON.stringify(node.attrs.raw?.visualLink) }, text(node.attrs.raw?.text)],
  renderText: ({ node }) => text(node.attrs.raw?.text),
  addNodeView: () => ReactNodeViewRenderer(InlineReference, { as: "span" }),
});

export function referenceRun(target: VisualTarget, displayMode: DisplayMode) {
  const { kind, id } = target;
  return makeRun(labels[kind], {
    visualLink: { targetKind: kind, targetId: id, displayMode },
    link: kind === "note" ? { note: { noteId: id } } : { url: { _0: "aexus://" + kind + "/" + id } },
  });
}

const pickerKinds = targetKinds;

export function LinkPicker({ noteId, initial, onPick, onClose, onCatalogChange }: {
  noteId: string; initial: unknown; onPick: (run: JsonRecord) => void; onClose: () => void; onCatalogChange?: () => void;
}) {
  const t = useLanguage();
  const [kind, setKind] = useState<TargetKind | "all">(pickerKinds.find(k => k === initial) ?? "all");
  const [mode, setMode] = useState<DisplayMode>("preview");
  const [query, setQuery] = useState("");
  const [rows, setRows] = useState<Preview[]>();
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  useEffect(() => {
    let active = true;
    const clear = () => { active = false; onClose(); };
    window.addEventListener("aexus:note-visibility-invalidated", clear);
    catalog(noteId).then(list => { if (active) setRows(list); }, reason => { if (active) setError(String(reason)); });
    return () => { active = false; window.removeEventListener("aexus:note-visibility-invalidated", clear); };
  }, [noteId, onClose]);
  const needle = query.trim().toLowerCase();
  const matches = rows?.filter(row => (kind === "all" || row.kind === kind || (kind === "map" && row.kind === "mindmap"))
    && (!needle || row.title.toLowerCase().includes(needle) || formatForDisplay(row.title).toLowerCase().includes(needle)));
  const create = async (type: "pad" | "diagram" | "map" | "mindmap" | "page", studio?: StudioPageKind) => {
    setBusy(true);
    try {
      await withWorkspaceWriteBarrier(async () => {
        const title = query.trim();
        const created = studio
          ? await request<{id: string}>("tree.create", { kind: "notion", parent: { kind: "notes", id: noteId }, insertSubpageLink: false,
              ...createStudioPageInit(studio, t("中文", "EN") === "中文"), ...(title ? { title } : {}) })
          : type === "pad"
            ? await request<{id: string}>("canvas.create", {
                title: title || t("新画板", "New Pad"),
                autoBindNewNodes: false, syncEdgesToNoteLinks: false,
              })
            : type === "diagram"
              ? await request<{id: string}>("canvas.create", {
                  title: title || t("新图表", "New Diagram"),
                  autoBindNewNodes: false, syncEdgesToNoteLinks: false,
                  padKind: "code", diagramType: "flowchart", codeSource: "flowchart LR\n  A --> B",
                })
              : await request<{id: string}>("topology.create", {
                  title: title || (type === "mindmap" ? t("新思维导图", "New Mind Map") : t("新导图", "New Map")),
                  mapKind: type === "mindmap" ? "mindmap" : "topology",
                  nodes: [], edges: [],
                });
        if (!created.id) throw new Error(t("未返回目标 ID", "Missing target ID"));
        onPick(referenceRun({ kind: type, id: created.id }, mode));
        onCatalogChange?.();
      });
    } catch (e) { setError(String(e)); }
    finally { setBusy(false); }
  };
  const modeOptions = modes(t);
  const currentKindLabel = kind === "all" ? t("全部", "All") : labels[kind];
  const currentMode = modeOptions.find(([key]) => key === mode) ?? modeOptions[0];
  const CurrentModeIcon = currentMode[2];
  return <Dialog title={t("插入可视化链接", "Insert visual link")} onClose={onClose} busy={busy} className="ax-visual-dialog">
    <fieldset disabled={busy}>
      <div className="ax-visual-options">
        <label className="ax-visual-search">
          <Search size={14} aria-hidden="true" />
          <input data-autofocus type="search" placeholder={t("搜索或输入新名称", "Search or enter a new name")} value={query} onChange={e => setQuery(e.target.value)}
            onKeyDown={e => { if (e.key === "Enter" && !isImeEvent(e) && matches?.length) onPick(referenceRun(matches[0], mode)); }} />
        </label>
        <div className="ax-visual-controls">
          <Dropdown
            className="ax-visual-select"
            label={t("目标类型", "Target type")}
            align="start"
            width={160}
            disabled={busy}
            trigger={<><span>{currentKindLabel}</span><ChevronDown size={13} aria-hidden="true" /></>}
            items={[
              { id: "all", label: t("全部", "All"), checked: kind === "all", onSelect: () => setKind("all") },
              ...pickerKinds.map(k => {
                const KindIcon = icons[k];
                return { id: k, label: labels[k], icon: <KindIcon size={13} />, checked: kind === k, onSelect: () => setKind(k) };
              }),
            ]}
          />
          <Dropdown
            className="ax-visual-select"
            label={t("显示方式", "Display")}
            align="end"
            width={186}
            disabled={busy}
            trigger={<><CurrentModeIcon size={13} aria-hidden="true" /><span>{currentMode[1]}</span><ChevronDown size={13} aria-hidden="true" /></>}
            items={modeOptions.map(([key, label, Glyph]) => ({
              id: key, label, icon: <Glyph size={13} />, checked: mode === key, onSelect: () => setMode(key),
            }))}
          />
        </div>
      </div>
      <div className="ax-visual-results">
        {error && <span role="alert">{error}</span>}
        {(kind === "pad" || kind === "diagram" || kind === "map" || kind === "mindmap") && (
          <button type="button" onClick={() => void create(kind)}><Plus size={16} />{t("新建并插入", "Create and insert")} {labels[kind]}</button>
        )}
        {kind === "all" && (
          <>
            <button type="button" onClick={() => void create("pad")}><Plus size={16} />{t("新建并插入画板", "Create and insert Pad")}</button>
            <button type="button" onClick={() => void create("map")}><Plus size={16} />{t("新建并插入导图", "Create and insert Map")}</button>
            <button type="button" onClick={() => void create("mindmap")}><Plus size={16} />{t("新建并插入思维导图", "Create and insert Mind Map")}</button>
          </>
        )}
        {kind === "page" && STUDIO_PAGE_SPECS.map(spec => <button type="button" key={spec.kind} onClick={() => void create("page", spec.kind)}>
          <Plus size={16} />{t(spec.menuLabelZh, spec.menuLabelEn)}</button>)}
        {matches?.map(row => { const Icon = icons[row.kind]; return <button type="button" key={row.kind + row.id} onClick={() => onPick(referenceRun(row, mode))}>
          <Icon size={16} /><span>{formatForDisplay(row.title) || t("无标题", "Untitled")}</span><small>{labels[row.kind]}</small></button>; })}
        {!error && !matches?.length && <small>{rows ? t("无匹配项", "No matches") : t("正在读取…", "Loading…")}</small>}
      </div>
    </fieldset>
  </Dialog>;
}
