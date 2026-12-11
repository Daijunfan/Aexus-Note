import type { Node as ProseMirrorNode } from "@tiptap/pm/model";
import { Decoration } from "@tiptap/pm/view";
import { headingFoldLevel } from "./commands";
import { editorLocale, editorText } from "./localization";
import { jsonKey, number, record, safeColor, text } from "./model";
import type { TaskCategoryReference } from "./types";

const SVG_NS = "http://www.w3.org/2000/svg";
const PRIORITY_COLORS: Record<number, string> = { 1: "#007aff", 2: "#ff9500", 3: "#ff3b30" };

function button(action: string, className: string, label: string): HTMLButtonElement {
  const element = document.createElement("button");
  element.type = "button"; element.contentEditable = "false"; element.tabIndex = -1;
  element.className = className; element.dataset.aexusToggle = action; element.setAttribute("aria-label", label);
  return element;
}

function formatDueBadge(dueSeconds: number, hasTime: boolean): { label: string; overdue: boolean } {
  const due = new Date(dueSeconds * 1000);
  const now = new Date();
  const startOfToday = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
  const startOfDue = new Date(due.getFullYear(), due.getMonth(), due.getDate()).getTime();
  const dayDiff = Math.round((startOfDue - startOfToday) / 86400000);
  const timeText = hasTime ? " " + due.toLocaleTimeString(editorLocale(), { hour: "2-digit", minute: "2-digit", hour12: false }) : "";
  let dateText: string;
  if (dayDiff === 0) dateText = editorText("今天", "Today");
  else if (dayDiff === 1) dateText = editorText("明天", "Tomorrow");
  else if (dayDiff === -1) dateText = editorText("昨天", "Yesterday");
  else if (due.getFullYear() === now.getFullYear()) dateText = `${due.getMonth() + 1}/${due.getDate()}`;
  else dateText = `${due.getFullYear()}/${due.getMonth() + 1}/${due.getDate()}`;
  const overdue = hasTime ? due.getTime() < now.getTime() : startOfDue < startOfToday;
  return { label: dateText + timeText, overdue };
}

function buildCheckmarkSvg(): SVGSVGElement {
  const svg = document.createElementNS(SVG_NS, "svg");
  svg.setAttribute("viewBox", "0 0 12 12"); svg.setAttribute("width", "10"); svg.setAttribute("height", "10"); svg.setAttribute("aria-hidden", "true");
  const path = document.createElementNS(SVG_NS, "path");
  path.setAttribute("d", "M2.6 6.2L5 8.55L9.45 3.6");
  path.setAttribute("fill", "none"); path.setAttribute("stroke", "currentColor");
  path.setAttribute("stroke-width", "2.15"); path.setAttribute("stroke-linecap", "round"); path.setAttribute("stroke-linejoin", "round");
  svg.append(path);
  return svg;
}

function buildFlagSvg(): SVGSVGElement {
  const svg = document.createElementNS(SVG_NS, "svg");
  svg.setAttribute("viewBox", "0 0 12 12"); svg.setAttribute("width", "10"); svg.setAttribute("height", "10"); svg.setAttribute("aria-hidden", "true");
  const path = document.createElementNS(SVG_NS, "path");
  path.setAttribute("d", "M2.5 1.8V10.4M2.5 2.1L9.6 4.1L2.5 6.3Z");
  path.setAttribute("fill", "currentColor"); path.setAttribute("stroke", "currentColor");
  path.setAttribute("stroke-width", "1.15"); path.setAttribute("stroke-linejoin", "round"); path.setAttribute("stroke-linecap", "round");
  svg.append(path);
  return svg;
}

/** Gutter controls and task metadata are presentation decorations, never persisted text runs. */
export function paragraphWidgets(node: ProseMirrorNode, position: number, categories: readonly TaskCategoryReference[]): Decoration[] {
  const id = text(node.attrs.id), locale = editorLocale();
  if (node.attrs.style === "checklist") {
    const checked = node.attrs.isChecked === true;
    const task = record(node.attrs.taskMeta);
    const priority = Math.max(0, Math.min(3, Math.trunc(number(task.priority))));
    const flagged = task.isFlagged === true;
    const due = number(task.dueDate, NaN);
    const hasDue = Number.isFinite(due);
    const categoryId = text(task.categoryId);
    const category = categoryId ? categories.find(value => value.id === categoryId) : undefined;
    const catColor = safeColor(category?.colorHex) ?? undefined;
    const ringColor = PRIORITY_COLORS[priority] ?? (catColor ? `color-mix(in srgb, ${catColor} 75%, transparent)` : "");
    const hasChips = Boolean(category || hasDue || priority > 0 || flagged);
    return [
      Decoration.widget(position + 1, () => {
        const element = button("check", "ax-editor-gutter ax-editor-checkbox", checked ? editorText("取消完成任务", "Mark Task Incomplete") : editorText("完成任务", "Complete Task"));
        element.setAttribute("role", "checkbox"); element.setAttribute("aria-checked", String(checked));
        if (checked && catColor) {
          element.style.background = catColor;
          element.style.borderColor = catColor;
          element.style.color = "#fff";
        } else if (!checked && ringColor) {
          element.style.borderColor = ringColor;
        }
        if (checked) element.append(buildCheckmarkSvg());
        return element;
      }, { side: -1, key: `check:${id}:${checked}:${priority}:${catColor ?? ""}:${locale}` }),
      Decoration.widget(position + node.nodeSize - 1, () => {
        if (!hasChips) {
          const more = button("task", "ax-editor-task-more", editorText("编辑任务分类、日期与优先级", "Edit Task Category, Date and Priority"));
          more.textContent = "⋯";
          more.title = editorText("任务详情", "Task Details");
          return more;
        }
        const cluster = document.createElement("span");
        cluster.className = "ax-editor-task-cluster";
        cluster.contentEditable = "false";
        if (category) {
          const chip = button("task", "ax-editor-task-pill is-category", category.name);
          const dot = document.createElement("i");
          dot.className = "ax-editor-task-dot";
          if (catColor) {
            dot.style.background = catColor;
            chip.style.setProperty("--task-pill-tint", catColor);
          }
          const label = document.createElement("span");
          label.textContent = category.name;
          chip.append(dot, label);
          cluster.append(chip);
        }
        if (hasDue) {
          const info = formatDueBadge(due, task.hasTime === true);
          const chip = button("task", "ax-editor-task-pill is-due" + (info.overdue && !checked ? " is-overdue" : ""), info.label);
          chip.textContent = info.label;
          cluster.append(chip);
        }
        if (priority > 0) {
          const marks = "!".repeat(priority);
          const chip = button("task", `ax-editor-task-pill is-priority p${priority}`, marks);
          chip.textContent = marks;
          cluster.append(chip);
        }
        if (flagged) {
          const flag = button("flag", "ax-editor-task-pill is-flag", editorText("取消旗标", "Clear Flag"));
          flag.title = editorText("切换旗标", "Toggle Flag");
          flag.append(buildFlagSvg());
          cluster.append(flag);
        }
        return cluster;
      }, { side: 1, key: `task:${id}:${checked}:${jsonKey([task, category?.name, category?.colorHex, locale])}` }),
    ];
  }
  if (!headingFoldLevel(node.attrs.style)) return [];
  const collapsed = node.attrs.isCollapsed === true;
  const widgets = [Decoration.widget(position + 1, () => {
    const element = button("fold", "ax-editor-gutter ax-editor-fold" + (collapsed ? " is-collapsed" : ""), collapsed ? editorText("展开标题", "Expand Heading") : editorText("折叠标题", "Collapse Heading"));
    element.setAttribute("aria-expanded", String(!collapsed));
    const svg = document.createElementNS(SVG_NS, "svg"), path = document.createElementNS(SVG_NS, "path");
    svg.setAttribute("viewBox", "0 0 16 16"); svg.setAttribute("width", "12"); svg.setAttribute("height", "12"); svg.setAttribute("aria-hidden", "true");
    path.setAttribute("d", "M4 6l4 4 4-4"); path.setAttribute("fill", "none"); path.setAttribute("stroke", "currentColor"); path.setAttribute("stroke-width", "1.8"); path.setAttribute("stroke-linecap", "round"); path.setAttribute("stroke-linejoin", "round");
    svg.append(path); element.append(svg); return element;
  }, { side: -1, key: `fold:${id}:${collapsed}:${locale}` })];
  if (collapsed) {
    widgets.push(Decoration.widget(position + node.nodeSize - 1, () => {
      const pill = button("fold", "ax-editor-fold-pill", editorText("展开折叠内容", "Expand Folded Section"));
      pill.textContent = "•••";
      return pill;
    }, { side: 1, key: `fold-pill:${id}:${locale}` }));
  }
  return widgets;
}
