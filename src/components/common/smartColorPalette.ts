import { useSyncExternalStore } from 'react';

export type SmartColorPaletteKind = 'textColor' | 'highlight';

export interface SmartColorSwatch {
  hex: string;
  name: string;
  nameZh?: string;
  isPinned: boolean;
  manualOrder: number | null;
  useCount: number;
  lastUsedAt: number | null;
  isCustom: boolean;
}

const MAX_VISIBLE = 10;
const MAX_STORED = 24;
const STORAGE_PREFIX = 'aexus.smartColorPalette.v1';

export const DEFAULT_TEXT_SWATCHES: readonly SmartColorSwatch[] = [
  { hex: '#E53935', name: 'Crimson Red', nameZh: '绯红', isPinned: false, manualOrder: null, useCount: 0, lastUsedAt: null, isCustom: false },
  { hex: '#F4511E', name: 'Coral Orange', nameZh: '珊瑚橙', isPinned: false, manualOrder: null, useCount: 0, lastUsedAt: null, isCustom: false },
  { hex: '#D97706', name: 'Amber Gold', nameZh: '琥珀金', isPinned: false, manualOrder: null, useCount: 0, lastUsedAt: null, isCustom: false },
  { hex: '#16A34A', name: 'Emerald Green', nameZh: '翠绿', isPinned: false, manualOrder: null, useCount: 0, lastUsedAt: null, isCustom: false },
  { hex: '#0D9488', name: 'Teal', nameZh: '青碧', isPinned: false, manualOrder: null, useCount: 0, lastUsedAt: null, isCustom: false },
  { hex: '#2563EB', name: 'Cobalt Blue', nameZh: '钴蓝', isPinned: false, manualOrder: null, useCount: 0, lastUsedAt: null, isCustom: false },
  { hex: '#4F46E5', name: 'Indigo', nameZh: '靛蓝', isPinned: false, manualOrder: null, useCount: 0, lastUsedAt: null, isCustom: false },
  { hex: '#9333EA', name: 'Royal Purple', nameZh: '绛紫', isPinned: false, manualOrder: null, useCount: 0, lastUsedAt: null, isCustom: false },
  { hex: '#E11D48', name: 'Rose Pink', nameZh: '玫瑰粉', isPinned: false, manualOrder: null, useCount: 0, lastUsedAt: null, isCustom: false },
  { hex: '#52525B', name: 'Graphite', nameZh: '石墨灰', isPinned: false, manualOrder: null, useCount: 0, lastUsedAt: null, isCustom: false },
];

export const DEFAULT_HIGHLIGHT_SWATCHES: readonly SmartColorSwatch[] = [
  { hex: '#FEF08A', name: 'Yellow', nameZh: '黄色', isPinned: false, manualOrder: null, useCount: 0, lastUsedAt: null, isCustom: false },
  { hex: '#BBF7D0', name: 'Green', nameZh: '薄荷绿', isPinned: false, manualOrder: null, useCount: 0, lastUsedAt: null, isCustom: false },
  { hex: '#BFDBFE', name: 'Blue', nameZh: '蓝色', isPinned: false, manualOrder: null, useCount: 0, lastUsedAt: null, isCustom: false },
  { hex: '#FBCFE8', name: 'Pink', nameZh: '粉色', isPinned: false, manualOrder: null, useCount: 0, lastUsedAt: null, isCustom: false },
  { hex: '#E9D5FF', name: 'Purple', nameZh: '紫色', isPinned: false, manualOrder: null, useCount: 0, lastUsedAt: null, isCustom: false },
  { hex: '#FED7AA', name: 'Orange', nameZh: '橙色', isPinned: false, manualOrder: null, useCount: 0, lastUsedAt: null, isCustom: false },
  { hex: '#FECACA', name: 'Red', nameZh: '浅红', isPinned: false, manualOrder: null, useCount: 0, lastUsedAt: null, isCustom: false },
  { hex: '#E4E4E7', name: 'Gray', nameZh: '浅灰', isPinned: false, manualOrder: null, useCount: 0, lastUsedAt: null, isCustom: false },
];

export const SEQUOIA_HIGHLIGHT_TO_HEX: Readonly<Record<string, string>> = {
  purple: '#E9D5FF',
  pink: '#FBCFE8',
  orange: '#FED7AA',
  mint: '#BBF7D0',
  blue: '#BFDBFE',
};

const HEX_TO_SEQUOIA_HIGHLIGHT: Readonly<Record<string, string>> = {
  '#E9D5FF': 'purple',
  '#FBCFE8': 'pink',
  '#FED7AA': 'orange',
  '#BBF7D0': 'mint',
  '#BFDBFE': 'blue',
};

export function normalizeHexColor(raw: string | null | undefined): string | null {
  if (!raw) return null;
  const cleaned = raw.trim().replace(/^#/, '').toUpperCase();
  if (/^[0-9A-F]{3}$/.test(cleaned)) {
    return '#' + cleaned.split('').map(ch => ch + ch).join('');
  }
  if (/^[0-9A-F]{6}$/.test(cleaned)) {
    return '#' + cleaned;
  }
  return null;
}

export function resolveNoteHighlightPatch(rawHex: string | null): { highlight: string | null; highlightHex: string | null } {
  if (!rawHex) return { highlight: null, highlightHex: null };
  const lower = rawHex.trim().toLowerCase();
  if (lower in SEQUOIA_HIGHLIGHT_TO_HEX) return { highlight: lower, highlightHex: null };
  const hex = normalizeHexColor(rawHex);
  if (!hex) return { highlight: null, highlightHex: null };
  const named = HEX_TO_SEQUOIA_HIGHLIGHT[hex];
  return named ? { highlight: named, highlightHex: null } : { highlight: null, highlightHex: hex };
}

export function activeNoteHighlightHex(highlight: unknown, highlightHex: unknown): string | null {
  if (typeof highlight === 'string' && highlight in SEQUOIA_HIGHLIGHT_TO_HEX) {
    return SEQUOIA_HIGHLIGHT_TO_HEX[highlight];
  }
  return typeof highlightHex === 'string' ? normalizeHexColor(highlightHex) : null;
}

function defaultsFor(kind: SmartColorPaletteKind): SmartColorSwatch[] {
  const source = kind === 'textColor' ? DEFAULT_TEXT_SWATCHES : DEFAULT_HIGHLIGHT_SWATCHES;
  return source.map(item => ({ ...item }));
}

function storageKey(kind: SmartColorPaletteKind): string {
  return `${STORAGE_PREFIX}.${kind === 'textColor' ? 'text' : 'highlight'}`;
}

function loadList(kind: SmartColorPaletteKind): SmartColorSwatch[] {
  const defaults = defaultsFor(kind);
  if (typeof localStorage === 'undefined') return defaults;
  try {
    const raw = localStorage.getItem(storageKey(kind));
    if (!raw) return defaults;
    const parsed: unknown = JSON.parse(raw);
    if (!Array.isArray(parsed) || parsed.length === 0) return defaults;
    const zhByHex = new Map(defaults.map(item => [item.hex, item.nameZh]));
    const loaded: SmartColorSwatch[] = [];
    const seen = new Set<string>();
    for (const entry of parsed) {
      if (!entry || typeof entry !== 'object') continue;
      const obj = entry as Record<string, unknown>;
      const hex = normalizeHexColor(typeof obj.hex === 'string' ? obj.hex : null);
      if (!hex || seen.has(hex)) continue;
      seen.add(hex);
      loaded.push({
        hex,
        name: typeof obj.name === 'string' && obj.name.trim() ? obj.name : hex,
        nameZh: typeof obj.nameZh === 'string' ? obj.nameZh : zhByHex.get(hex),
        isPinned: obj.isPinned === true,
        manualOrder: typeof obj.manualOrder === 'number' && Number.isFinite(obj.manualOrder) ? obj.manualOrder : null,
        useCount: typeof obj.useCount === 'number' && Number.isFinite(obj.useCount) ? obj.useCount : 0,
        lastUsedAt: typeof obj.lastUsedAt === 'number' && Number.isFinite(obj.lastUsedAt) ? obj.lastUsedAt : null,
        isCustom: obj.isCustom === true,
      });
    }
    return loaded.length > 0 ? loaded : defaults;
  } catch {
    return defaults;
  }
}

function frecencyScore(swatch: SmartColorSwatch, nowSec: number): number {
  if (swatch.useCount <= 0 || swatch.lastUsedAt === null) return 0;
  const elapsed = Math.max(0, nowSec - swatch.lastUsedAt);
  const sevenDays = 7 * 24 * 3600;
  const oneHour = 3600;
  return swatch.useCount * Math.pow(0.5, elapsed / sevenDays) + 2.0 * Math.pow(0.5, elapsed / oneHour);
}

function sortSwatches(list: readonly SmartColorSwatch[], nowSec = Date.now() / 1000): SmartColorSwatch[] {
  return list
    .map((item, index) => ({ item, index }))
    .sort((lhs, rhs) => {
      const a = lhs.item, b = rhs.item;
      if (a.isPinned !== b.isPinned) return a.isPinned ? -1 : 1;
      if (a.manualOrder !== null && b.manualOrder !== null && a.manualOrder !== b.manualOrder) {
        return a.manualOrder - b.manualOrder;
      }
      if (a.manualOrder !== null && b.manualOrder === null) return -1;
      if (a.manualOrder === null && b.manualOrder !== null) return 1;
      const sa = frecencyScore(a, nowSec);
      const sb = frecencyScore(b, nowSec);
      if (Math.abs(sa - sb) > 0.0001) return sb - sa;
      return lhs.index - rhs.index;
    })
    .slice(0, MAX_VISIBLE)
    .map(entry => entry.item);
}

const state: Record<SmartColorPaletteKind, SmartColorSwatch[]> = {
  textColor: loadList('textColor'),
  highlight: loadList('highlight'),
};

const snapshot: Record<SmartColorPaletteKind, readonly SmartColorSwatch[]> = {
  textColor: sortSwatches(state.textColor),
  highlight: sortSwatches(state.highlight),
};

const listeners = new Set<() => void>();

function commit(kind: SmartColorPaletteKind, next: SmartColorSwatch[]): void {
  state[kind] = next;
  snapshot[kind] = sortSwatches(next);
  try {
    localStorage.setItem(storageKey(kind), JSON.stringify(next));
  } catch { /* Ignore quota/storage denial. */ }
  listeners.forEach(listener => listener());
}

export function getOrderedStripSwatches(kind: SmartColorPaletteKind): readonly SmartColorSwatch[] {
  return snapshot[kind];
}

export function getCustomSwatches(kind: SmartColorPaletteKind): readonly SmartColorSwatch[] {
  return state[kind].filter(item => item.isCustom);
}

export function recordColorUsage(kind: SmartColorPaletteKind, rawHex: string, name?: string): void {
  const hex = normalizeHexColor(rawHex);
  if (!hex) return;
  const nowSec = Date.now() / 1000;
  const list = state[kind].map(item => ({ ...item }));
  const index = list.findIndex(item => item.hex === hex);
  if (index >= 0) {
    list[index].useCount += 1;
    list[index].lastUsedAt = nowSec;
  } else {
    const label = name?.trim() || hex;
    list.unshift({
      hex,
      name: label,
      isPinned: false,
      manualOrder: null,
      useCount: 1,
      lastUsedAt: nowSec,
      isCustom: true,
    });
    if (list.length > MAX_STORED) {
      for (let i = list.length - 1; i >= 0; i--) {
        if (!list[i].isPinned) {
          list.splice(i, 1);
          break;
        }
      }
    }
  }
  commit(kind, list);
}

export function togglePinColor(kind: SmartColorPaletteKind, rawHex: string): boolean {
  const hex = normalizeHexColor(rawHex);
  if (!hex) return false;
  const list = state[kind].map(item => ({ ...item }));
  const index = list.findIndex(item => item.hex === hex);
  if (index < 0) return false;
  const nextPinned = !list[index].isPinned;
  list[index].isPinned = nextPinned;
  if (nextPinned) {
    let maxOrder = -1;
    for (const item of list) {
      if (item.isPinned && item.hex !== hex && item.manualOrder !== null && item.manualOrder > maxOrder) {
        maxOrder = item.manualOrder;
      }
    }
    list[index].manualOrder = maxOrder + 1;
  } else {
    list[index].manualOrder = null;
  }
  commit(kind, list);
  return nextPinned;
}

export function reorderStripColor(kind: SmartColorPaletteKind, rawHex: string, targetIndex: number): void {
  const hex = normalizeHexColor(rawHex);
  if (!hex) return;
  const visible = [...sortSwatches(state[kind])];
  const fromIndex = visible.findIndex(item => item.hex === hex);
  if (fromIndex < 0) return;
  const clamped = Math.min(Math.max(0, targetIndex), Math.max(0, visible.length - 1));
  if (fromIndex === clamped) return;
  const [moved] = visible.splice(fromIndex, 1);
  visible.splice(clamped, 0, moved);
  const orderByHex = new Map(visible.map((item, idx) => [item.hex, idx]));
  const next = state[kind].map(item => orderByHex.has(item.hex) ? { ...item, manualOrder: orderByHex.get(item.hex)! } : item);
  commit(kind, next);
}

function subscribe(listener: () => void): () => void {
  listeners.add(listener);
  return () => listeners.delete(listener);
}

export function useSmartColorSwatches(kind: SmartColorPaletteKind): readonly SmartColorSwatch[] {
  return useSyncExternalStore(subscribe, () => snapshot[kind], () => snapshot[kind]);
}
