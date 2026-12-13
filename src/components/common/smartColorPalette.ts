import { useSyncExternalStore } from 'react';
import { EDITOR_TEXT_COLORS, normalizeHexColor as normalizeColorHex } from '../../styles/colors';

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

const TEXT_SWATCH_ORDER = ['crimson', 'coral', 'amber', 'emerald', 'teal', 'cobalt', 'indigo', 'purple', 'rose', 'graphite'] as const;

const LEGACY_TEXT_HEX_MIGRATION: Readonly<Record<string, string>> = {
  '#E53935': '#DC2626',
  '#F4511E': '#C2410C',
  '#EA580C': '#C2410C',
  '#D97706': '#B45309',
  '#16A34A': '#047857',
  '#0D9488': '#0F766E',
  '#9333EA': '#7C3AED',
  '#52525B': '#4B5563',
};

export const DEFAULT_TEXT_SWATCHES: readonly SmartColorSwatch[] = TEXT_SWATCH_ORDER
  .map(id => EDITOR_TEXT_COLORS.find(preset => preset.id === id))
  .filter((preset): preset is (typeof EDITOR_TEXT_COLORS)[number] & { lightHex: string } => Boolean(preset?.lightHex))
  .map(preset => ({
    hex: preset.lightHex,
    name: preset.name,
    nameZh: preset.nameZh,
    isPinned: false,
    manualOrder: null,
    useCount: 0,
    lastUsedAt: null,
    isCustom: false,
  }));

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
  const normalized = normalizeColorHex(raw, true);
  return normalized && normalized.length === 7 ? normalized : null;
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
      const rawHex = normalizeHexColor(typeof obj.hex === 'string' ? obj.hex : null);
      const isCustom = obj.isCustom === true;
      const hex = rawHex && kind === 'textColor' && !isCustom
        ? (LEGACY_TEXT_HEX_MIGRATION[rawHex] ?? rawHex)
        : rawHex;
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
        isCustom,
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
  const visible = sortSwatches(list, nowSec);
  if (!visible.some(item => item.hex === hex)) {
    const pinnedCount = list.filter(item => item.isPinned).length;
    const unpinnedSlots = Math.max(0, MAX_VISIBLE - pinnedCount);
    if (unpinnedSlots > 0) {
      const target = list.find(item => item.hex === hex);
      if (target && !target.isPinned) {
        const visibleUnpinned = visible.filter(item => !item.isPinned);
        const keptUnpinned = [target, ...visibleUnpinned.filter(item => item.hex !== hex)].slice(0, unpinnedSlots);
        const orderByHex = new Map(keptUnpinned.map((item, idx) => [item.hex, idx]));
        for (const item of list) {
          if (item.isPinned) continue;
          item.manualOrder = orderByHex.has(item.hex) ? orderByHex.get(item.hex)! : null;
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
  const pinnedCount = visible.filter(item => item.isPinned).length;
  const isPinned = visible[fromIndex].isPinned;
  const minIndex = isPinned ? 0 : pinnedCount;
  const maxIndex = isPinned ? Math.max(0, pinnedCount - 1) : Math.max(pinnedCount, visible.length - 1);
  const clamped = Math.min(Math.max(minIndex, targetIndex), maxIndex);
  if (fromIndex === clamped) return;
  const [moved] = visible.splice(fromIndex, 1);
  visible.splice(clamped, 0, moved);
  const partition = visible.slice(minIndex, maxIndex + 1);
  const orderByHex = new Map(partition.map((item, idx) => [item.hex, idx]));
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
