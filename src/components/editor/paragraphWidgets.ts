import type { Node as ProseMirrorNode } from "@tiptap/pm/model";
import { Decoration } from "@tiptap/pm/view";
import { editorLocale, editorText } from "./localization";
import { headingLevel, jsonKey, record, text } from "./model";
import { taskDescription } from "./smartInput";
import type { TaskCategoryReference } from "./types";

function button(action: string, className: string, label: string): HTMLButtonElement {
  const element = document.createElement("button");
  element.type = "button"; element.contentEditable = "false"; element.tabIndex = -1;
  element.className = className; element.dataset.aexusToggle = action; element.setAttribute("aria-label", label);
  return element;
}

/** Gutter controls and task metadata are presentation decorations, never persisted text runs. */
export function paragraphWidgets(node: ProseMirrorNode, position: number, categories: readonly TaskCategoryReference[]): Decoration[] {
  const id = text(node.attrs.id), locale = editorLocale();
  if (node.attrs.style === "checklist") {
    const checked = node.attrs.isChecked === true;
    const category = categories.find(value => value.id === text(record(node.attrs.taskMeta).categoryId));
    const description = taskDescription(node.attrs.taskMeta, categories) || "⋯";
    return [
      Decoration.widget(position + 1, () => {
        const element = button("check", "ax-editor-gutter ax-editor-checkbox", checked ? editorText("取消完成任务", "Mark Task Incomplete") : editorText("完成任务", "Complete Task"));
        element.setAttribute("role", "checkbox"); element.setAttribute("aria-checked", String(checked));
        const mark = document.createElement("span"); mark.setAttribute("aria-hidden", "true"); mark.textContent = checked ? "✓" : ""; element.append(mark);
        return element;
      }, { side: -1, key: "check:" + id + ":" + checked + ":" + locale }),
      Decoration.widget(position + node.nodeSize - 1, () => {
        const element = button("task", "ax-editor-task-chips", editorText("编辑任务分类、日期与优先级", "Edit Task Category, Date and Priority"));
        element.textContent = description; element.title = description === "⋯" ? editorText("任务详情", "Task Details") : description;
        return element;
      }, { side: 1, key: "task:" + id + ":" + jsonKey([node.attrs.taskMeta, category, locale]) }),
    ];
  }
  if (!headingLevel(node.attrs.style)) return [];
  const collapsed = node.attrs.isCollapsed === true;
  return [Decoration.widget(position + 1, () => {
    const element = button("fold", "ax-editor-gutter ax-editor-fold" + (collapsed ? " is-collapsed" : ""), collapsed ? editorText("展开标题", "Expand Heading") : editorText("折叠标题", "Collapse Heading"));
    element.setAttribute("aria-expanded", String(!collapsed));
    const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg"), path = document.createElementNS("http://www.w3.org/2000/svg", "path");
    svg.setAttribute("viewBox", "0 0 16 16"); svg.setAttribute("width", "12"); svg.setAttribute("height", "12"); svg.setAttribute("aria-hidden", "true");
    path.setAttribute("d", "M4 6l4 4 4-4"); path.setAttribute("fill", "none"); path.setAttribute("stroke", "currentColor"); path.setAttribute("stroke-width", "1.6");
    svg.append(path); element.append(svg); return element;
  }, { side: -1, key: "fold:" + id + ":" + collapsed + ":" + locale })];
}
