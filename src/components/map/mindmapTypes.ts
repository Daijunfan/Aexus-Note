import type { NoteBinding, Point } from './types';

export type MindSkeletonKey =
  | 'mindmap' | 'clockwise' | 'counterclockwise' | 'left' | 'right'
  | 'logic' | 'logicLeft' | 'bracket' | 'bracketLeft'
  | 'organization' | 'organizationUp' | 'tree' | 'treeLeft'
  | 'timelineHorizontal' | 'timelineHorizontalUp' | 'timelineHorizontalDown' | 'timelineVertical'
  | 'fishboneLeft' | 'fishboneRight'
  | 'matrix' | 'matrixColumn' | 'treeTable' | 'treeTableVertical';

export interface MindTopicStyle {
  shape?: string;
  fill?: string | null;
  border?: string | null;
  textColor?: string | null;
  fontSize?: number | null;
  fontName?: string | null;
  lineWidth?: number;
  lineStyle?: string;
  tapered?: boolean;
  handDrawn?: boolean;
  fillOpacity?: number | null;
  borderWidth?: number | null;
  borderDash?: string | null;
  branchDash?: string | null;
  bold?: boolean;
  italic?: boolean;
  underline?: boolean;
  strikethrough?: boolean;
  textAlignment?: string;
  fixedWidth?: number | null;
  quickStyle?: string | null;
}

export interface MindTopic {
  id: string;
  title: string;
  children: MindTopic[];
  skeleton?: MindSkeletonKey | null;
  style?: MindTopicStyle;
  notes?: string;
  labels?: string[];
  markers?: string[];
  link?: string | null;
  equation?: string | null;
  callout?: string | null;
  collapsed?: boolean;
  position?: Point | null;
  isRedacted?: boolean;
  extras?: {
    noteBinding?: NoteBinding;
    [key: string]: unknown;
  };
  [key: string]: unknown;
}

export interface MindBoundary {
  id: string;
  title: string;
  topics: string[];
  topicIds?: string[];
  shape?: string;
  lineStyle?: string;
  fillColor?: string | null;
  borderColor?: string | null;
  borderWidth?: number;
}

export interface MindSummary {
  id: string;
  title: string;
  topics: string[];
  topicIds?: string[];
  braceShape?: string;
  lineColor?: string | null;
}

export interface MindRelationship {
  id: string;
  source: string;
  target: string;
  sourceId?: string;
  targetId?: string;
  title: string;
  lineStyle?: string;
  lineColor?: string | null;
  lineWidth?: number;
  startArrow?: string;
  endArrow?: string;
  control1?: Point | null;
  control2?: Point | null;
}

export interface MindMapOptions {
  rainbow?: boolean;
  rainbowBranches?: boolean;
  branchLineWidth?: number;
  branchLineStyle?: string;
  autoBalance?: boolean;
  compact?: boolean;
  compactLayout?: boolean;
  background?: string | null;
  taperedBranches?: boolean;
  freePosition?: boolean;
}

export interface MindSheet {
  id: string;
  title: string;
  root: MindTopic;
  floating?: MindTopic[];
  skeleton: MindSkeletonKey;
  theme: string;
  options: MindMapOptions;
  relationships: MindRelationship[];
  boundaries: MindBoundary[];
  summaries: MindSummary[];
  taperedDefault?: boolean;
  [key: string]: unknown;
}

export interface MindLayoutRect {
  x: number;
  y: number;
  width: number;
  height: number;
}

export interface MindLayoutNode {
  id: string;
  parentId: string | null;
  depth: number;
  branchIndex: number;
  side: number;
  x: number;
  y: number;
  width: number;
  height: number;
  resolvedSkeleton: MindSkeletonKey;
  effectiveFill: string;
  effectiveBorder: string;
  effectiveText: string;
  branchColor: string;
  collapsed: boolean;
  childCount: number;
  hasSource: boolean;
  title: string;
  labels: string[];
  markers: string[];
  notesPreview: string;
  equation?: string | null;
  shape: string;
  fontSize: number;
  bold: boolean;
  italic: boolean;
  underline: boolean;
  strikethrough: boolean;
  textAlignment: string;
  borderWidth: number;
  borderDash: string;
  fillOpacity: number;
  taskProgress?: number | null;
  textContentRect?: MindLayoutRect | null;
}

export interface MindLayoutEdge {
  fromId: string;
  toId: string;
  kind: string;
  points: Point[];
  color: string;
  width: number;
  dash: string;
  tapered: boolean;
}

export interface MindLayoutBoundary {
  id: string;
  title: string;
  x: number;
  y: number;
  width: number;
  height: number;
  shape: string;
  lineStyle: string;
  fillColor: string;
  borderColor: string;
  borderWidth: number;
}

export interface MindLayoutSummary {
  id: string;
  title: string;
  braceX: number;
  braceY1: number;
  braceY2: number;
  labelX: number;
  labelY: number;
  braceShape: string;
  lineColor: string;
}

export interface MindLayoutRelationship {
  id: string;
  sourceId: string;
  targetId: string;
  title: string;
  p0: Point;
  c1: Point;
  c2: Point;
  p3: Point;
  lineStyle: string;
  lineColor: string;
  lineWidth: number;
  startArrow: string;
  endArrow: string;
}

export interface MindLayoutCallout {
  topicId: string;
  text: string;
  body: MindLayoutRect;
  textRect: MindLayoutRect;
  tail: Point[];
  bounds: MindLayoutRect;
  cornerRadius: number;
  fontSize: number;
}

export interface MindCanvasPalette {
  paper?: string;
  ink?: string;
  calloutFill?: string;
  calloutText?: string;
  usesHostPaper?: boolean;
}

export interface MindSheetLayout {
  sheetId: string;
  canvasPalette?: MindCanvasPalette;
  skeleton: MindSkeletonKey;
  nodes: MindLayoutNode[];
  edges: MindLayoutEdge[];
  boundaries: MindLayoutBoundary[];
  summaries: MindLayoutSummary[];
  relationships: MindLayoutRelationship[];
  callouts: MindLayoutCallout[];
  boundsMinX: number;
  boundsMinY: number;
  boundsMaxX: number;
  boundsMaxY: number;
  topicCount: number;
  wordCount: number;
}

export interface MindSkeletonInfo {
  key: MindSkeletonKey;
  zh: string;
  en: string;
  groupZh: string;
  groupEn: string;
}

export const MIND_SKELETON_GROUPS: readonly MindSkeletonInfo[] = [
  { key: 'mindmap', zh: '思维导图', en: 'Mind Map', groupZh: '导图', groupEn: 'Mind Maps' },
  { key: 'right', zh: '向右导图', en: 'Mind Map · Right', groupZh: '导图', groupEn: 'Mind Maps' },
  { key: 'left', zh: '向左导图', en: 'Mind Map · Left', groupZh: '导图', groupEn: 'Mind Maps' },
  { key: 'clockwise', zh: '顺时针导图', en: 'Clockwise', groupZh: '导图', groupEn: 'Mind Maps' },
  { key: 'logic', zh: '逻辑图 · 右', en: 'Logic · Right', groupZh: '逻辑与层级', groupEn: 'Logic & Tree' },
  { key: 'logicLeft', zh: '逻辑图 · 左', en: 'Logic · Left', groupZh: '逻辑与层级', groupEn: 'Logic & Tree' },
  { key: 'bracket', zh: '括号图 · 右', en: 'Brace · Right', groupZh: '逻辑与层级', groupEn: 'Logic & Tree' },
  { key: 'organization', zh: '组织架构 · 下', en: 'Org Chart · Down', groupZh: '逻辑与层级', groupEn: 'Logic & Tree' },
  { key: 'tree', zh: '树状图 · 右', en: 'Tree · Right', groupZh: '逻辑与层级', groupEn: 'Logic & Tree' },
  { key: 'timelineHorizontal', zh: '水平时间轴', en: 'Timeline · Horizontal', groupZh: '时间与因果', groupEn: 'Timeline & Fishbone' },
  { key: 'timelineVertical', zh: '垂直时间轴', en: 'Timeline · Vertical', groupZh: '时间与因果', groupEn: 'Timeline & Fishbone' },
  { key: 'fishboneLeft', zh: '鱼骨图 · 左', en: 'Fishbone · Left', groupZh: '时间与因果', groupEn: 'Timeline & Fishbone' },
  { key: 'fishboneRight', zh: '鱼骨图 · 右', en: 'Fishbone · Right', groupZh: '时间与因果', groupEn: 'Timeline & Fishbone' },
  { key: 'matrix', zh: '矩阵图 · 行', en: 'Matrix · Rows', groupZh: '矩阵与表格', groupEn: 'Matrix & Table' },
  { key: 'treeTable', zh: '树型表格', en: 'Tree Table', groupZh: '矩阵与表格', groupEn: 'Matrix & Table' },
];

export const MIND_THEME_PRESETS = [
  { id: 'warm', zh: '暖纸金', en: 'Warm Paper', swatch: '#B47B00', bg: '#FAF8F4' },
  { id: 'paper', zh: '素笺', en: 'Paper', swatch: '#2D6A4F', bg: '#FBFBF9' },
  { id: 'classic', zh: '经典', en: 'Classic', swatch: '#2563EB', bg: '#FFFFFF' },
  { id: 'morandi', zh: '莫兰迪', en: 'Morandi', swatch: '#8D7B68', bg: '#F7F5F0' },
  { id: 'forest', zh: '松林', en: 'Forest', swatch: '#2F6F4E', bg: '#F6FAF7' },
  { id: 'ocean', zh: '深海', en: 'Ocean', swatch: '#0284C7', bg: '#F5FAFE' },
  { id: 'academic', zh: '学术', en: 'Academic', swatch: '#334155', bg: '#F8FAFC' },
  { id: 'aurora', zh: '极光', en: 'Aurora', swatch: '#7C3AED', bg: '#FAF8FF' },
  { id: 'midnight', zh: '午夜', en: 'Midnight', swatch: '#38BDF8', bg: '#0F172A' },
] as const;

export function createTopic(title: string, children: MindTopic[] = []): MindTopic {
  return {
    id: crypto.randomUUID().toUpperCase(),
    title,
    children,
    collapsed: false,
    extras: { noteBinding: { kind: 'none' } },
  };
}

export function createDefaultMindSheet(title: string, isChinese: boolean): MindSheet {
  const rootTitle = title.trim() || (isChinese ? '中心主题' : 'Central Topic');
  return {
    id: crypto.randomUUID().toUpperCase(),
    title: rootTitle,
    skeleton: 'mindmap',
    theme: 'warm',
    options: {
      rainbow: true,
      branchLineWidth: 2,
      branchLineStyle: 'bezier',
      autoBalance: true,
      compact: false,
      taperedBranches: true,
    },
    root: createTopic(rootTitle, [
      createTopic(isChinese ? '核心脉络' : 'Core Concept', [
        createTopic(isChinese ? '关键论点' : 'Key Idea'),
      ]),
      createTopic(isChinese ? '延伸思考' : 'Exploration'),
      createTopic(isChinese ? '参考笔记' : 'Reference Notes'),
    ]),
    floating: [],
    relationships: [],
    boundaries: [],
    summaries: [],
    taperedDefault: true,
  };
}

export function getTopicBinding(topic: MindTopic | null | undefined): NoteBinding {
  const binding = topic?.extras?.noteBinding;
  if (binding?.kind === 'linkedNote' && binding.noteId) return binding;
  if (binding?.kind === 'detachedMapNote' && binding.mapNoteId) return binding;
  return { kind: 'none' };
}

export function withTopicBinding(topic: MindTopic, binding: NoteBinding): MindTopic {
  return {
    ...topic,
    isRedacted: undefined,
    extras: { ...(topic.extras ?? {}), noteBinding: binding },
  };
}

export function findTopic(root: MindTopic, id: string): MindTopic | null {
  if (root.id === id) return root;
  for (const child of root.children ?? []) {
    const found = findTopic(child, id);
    if (found) return found;
  }
  return null;
}

export function findTopicParent(root: MindTopic, id: string): { parent: MindTopic; index: number } | null {
  const children = root.children ?? [];
  for (let i = 0; i < children.length; i += 1) {
    if (children[i].id === id) return { parent: root, index: i };
    const nested = findTopicParent(children[i], id);
    if (nested) return nested;
  }
  return null;
}

export function isDescendantTopic(root: MindTopic, ancestorId: string, candidateId: string): boolean {
  if (ancestorId === candidateId) return true;
  const ancestor = findTopic(root, ancestorId);
  return ancestor ? findTopic(ancestor, candidateId) !== null : false;
}

export function mapTopicTree(root: MindTopic, fn: (topic: MindTopic) => MindTopic): MindTopic {
  const mapped = fn(root);
  const children = (mapped.children ?? []).map(child => mapTopicTree(child, fn));
  return { ...mapped, children };
}

export function updateTopicInSheet(sheet: MindSheet, id: string, updater: (topic: MindTopic) => MindTopic): MindSheet {
  return {
    ...sheet,
    root: mapTopicTree(sheet.root, topic => (topic.id === id ? updater(topic) : topic)),
  };
}

export function addChildTopicToSheet(sheet: MindSheet, parentId: string, title: string, forcedId?: string): { sheet: MindSheet; newId: string } {
  const created = { ...createTopic(title), ...(forcedId ? { id: forcedId } : {}) };
  const next = updateTopicInSheet(sheet, parentId, topic => ({
    ...topic,
    collapsed: false,
    children: [...(topic.children ?? []), created],
  }));
  return { sheet: next, newId: created.id };
}

export function addSiblingTopicToSheet(sheet: MindSheet, targetId: string, title: string, before = false, forcedId?: string): { sheet: MindSheet; newId: string } | null {
  const located = findTopicParent(sheet.root, targetId);
  if (!located) return addChildTopicToSheet(sheet, sheet.root.id, title, forcedId);
  const created = { ...createTopic(title), ...(forcedId ? { id: forcedId } : {}) };
  const insertAt = before ? located.index : located.index + 1;
  const next = updateTopicInSheet(sheet, located.parent.id, parent => {
    const children = [...(parent.children ?? [])];
    children.splice(insertAt, 0, created);
    return { ...parent, collapsed: false, children };
  });
  return { sheet: next, newId: created.id };
}

export function removeTopicFromSheet(sheet: MindSheet, targetId: string): { sheet: MindSheet; fallbackId: string } | null {
  if (sheet.root.id === targetId) return null;
  const located = findTopicParent(sheet.root, targetId);
  if (!located) return null;
  const removedIds = new Set<string>();
  const collect = (t: MindTopic) => {
    removedIds.add(t.id);
    for (const c of t.children ?? []) collect(c);
  };
  const target = located.parent.children[located.index];
  if (target) collect(target);
  const siblings = located.parent.children;
  const fallbackId = siblings[located.index + 1]?.id ?? siblings[located.index - 1]?.id ?? located.parent.id;
  const nextRoot = updateTopicInSheet(sheet, located.parent.id, parent => ({
    ...parent,
    children: (parent.children ?? []).filter(child => child.id !== targetId),
  })).root;
  return {
    sheet: {
      ...sheet,
      root: nextRoot,
      relationships: (sheet.relationships ?? [])
        .map(({ sourceId, targetId, ...r }) => ({ ...r, source: r.source ?? sourceId ?? '', target: r.target ?? targetId ?? '' }))
        .filter(r => r.source && r.target && !removedIds.has(r.source) && !removedIds.has(r.target)),
      boundaries: (sheet.boundaries ?? [])
        .map(({ topicIds, ...b }) => ({ ...b, topics: (b.topics ?? topicIds ?? []).filter(id => !removedIds.has(id)) }))
        .filter(b => b.topics.length > 0),
      summaries: (sheet.summaries ?? [])
        .map(({ topicIds, ...s }) => ({ ...s, topics: (s.topics ?? topicIds ?? []).filter(id => !removedIds.has(id)) }))
        .filter(s => s.topics.length > 0),
    },
    fallbackId,
  };
}

export function reparentTopicInSheet(
  sheet: MindSheet,
  sourceId: string,
  targetId: string,
  placement: 'child' | 'before' | 'after',
): MindSheet | null {
  if (sourceId === sheet.root.id || sourceId === targetId) return null;
  if (isDescendantTopic(sheet.root, sourceId, targetId)) return null;
  const sourceNode = findTopic(sheet.root, sourceId);
  if (!sourceNode) return null;
  const sourceLoc = findTopicParent(sheet.root, sourceId);
  if (!sourceLoc) return null;
  // Remove source from current parent
  const stripped = updateTopicInSheet(sheet, sourceLoc.parent.id, parent => ({
    ...parent,
    children: (parent.children ?? []).filter(c => c.id !== sourceId),
  }));
  if (placement === 'child') {
    return updateTopicInSheet(stripped, targetId, target => ({
      ...target,
      collapsed: false,
      children: [...(target.children ?? []), sourceNode],
    }));
  }
  const targetLoc = findTopicParent(stripped.root, targetId);
  if (!targetLoc) return null;
  const insertAt = placement === 'before' ? targetLoc.index : targetLoc.index + 1;
  return updateTopicInSheet(stripped, targetLoc.parent.id, parent => {
    const children = [...(parent.children ?? [])];
    children.splice(insertAt, 0, sourceNode);
    return { ...parent, collapsed: false, children };
  });
}

export function walkTopics(root: MindTopic, visit: (topic: MindTopic) => void): void {
  visit(root);
  for (const child of root.children ?? []) walkTopics(child, visit);
}

export function countSheetTopics(sheet: MindSheet | null | undefined): { topics: number; bound: number } {
  if (!sheet?.root) return { topics: 0, bound: 0 };
  let topics = 0;
  let bound = 0;
  walkTopics(sheet.root, topic => {
    topics += 1;
    if (getTopicBinding(topic).kind !== 'none') bound += 1;
  });
  return { topics, bound };
}

export function findTopicIdByNoteId(sheet: MindSheet | null | undefined, noteId: string): string | null {
  if (!sheet?.root) return null;
  const target = noteId.toUpperCase();
  let matched: string | null = null;
  walkTopics(sheet.root, topic => {
    if (matched) return;
    const binding = getTopicBinding(topic);
    if ((binding.kind === 'linkedNote' && binding.noteId.toUpperCase() === target)
      || (binding.kind === 'detachedMapNote' && binding.mapNoteId.toUpperCase() === target)) {
      matched = topic.id;
    }
  });
  return matched;
}
