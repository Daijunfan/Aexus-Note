/** Native palette adapters. These resolve display colors without changing documents. */
export type ColorScheme = 'light' | 'dark';

export interface RgbaColor {
  red: number;
  green: number;
  blue: number;
  alpha: number;
}

export interface EditorTextColorPreset {
  id: string;
  name: string;
  nameZh: string;
  lightHex: string | null;
  darkHex: string | null;
  swatchHex: string;
}

/** EditorCommands.swift: canonical persisted values are the Light Paper hexes. */
export const EDITOR_TEXT_COLORS: readonly EditorTextColorPreset[] = [
  { id: 'default', name: 'Default', nameZh: '默认', lightHex: null, darkHex: null, swatchHex: '#1C1C1E' },
  { id: 'graphite', name: 'Graphite', nameZh: '石墨灰', lightHex: '#4B5563', darkHex: '#9CA3AF', swatchHex: '#4B5563' },
  { id: 'crimson', name: 'Crimson Red', nameZh: '绯红', lightHex: '#DC2626', darkHex: '#F87171', swatchHex: '#DC2626' },
  { id: 'coral', name: 'Coral Orange', nameZh: '珊瑚橙', lightHex: '#C2410C', darkHex: '#FB923C', swatchHex: '#C2410C' },
  { id: 'amber', name: 'Amber Gold', nameZh: '琥珀金', lightHex: '#B45309', darkHex: '#FBBF24', swatchHex: '#B45309' },
  { id: 'emerald', name: 'Emerald Green', nameZh: '翠绿', lightHex: '#047857', darkHex: '#34D399', swatchHex: '#047857' },
  { id: 'teal', name: 'Teal', nameZh: '青碧', lightHex: '#0F766E', darkHex: '#2DD4BF', swatchHex: '#0F766E' },
  { id: 'cobalt', name: 'Cobalt Blue', nameZh: '钴蓝', lightHex: '#2563EB', darkHex: '#60A5FA', swatchHex: '#2563EB' },
  { id: 'indigo', name: 'Indigo', nameZh: '靛蓝', lightHex: '#4F46E5', darkHex: '#818CF8', swatchHex: '#4F46E5' },
  { id: 'purple', name: 'Royal Purple', nameZh: '绛紫', lightHex: '#7C3AED', darkHex: '#A78BFA', swatchHex: '#7C3AED' },
  { id: 'rose', name: 'Rose Pink', nameZh: '玫瑰粉', lightHex: '#E11D48', darkHex: '#FB7185', swatchHex: '#E11D48' },
];

export const EDITOR_HIGHLIGHTS = {
  purple: '#AF52DE',
  pink: '#FF2D55',
  orange: '#FF9500',
  mint: '#00C7BE',
  blue: '#007AFF',
} as const;

export type EditorHighlightName = keyof typeof EDITOR_HIGHLIGHTS;

export const FOLDER_COLOR_SWATCHES = [
  { name: 'Apple Gold', hex: '#E5A900' },
  { name: 'Amber', hex: '#FF9500' },
  { name: 'Coral Red', hex: '#FF3B30' },
  { name: 'Rose Pink', hex: '#FF2D55' },
  { name: 'Royal Purple', hex: '#AF52DE' },
  { name: 'Ocean Blue', hex: '#007AFF' },
  { name: 'Teal Mint', hex: '#00C7BE' },
  { name: 'Forest Green', hex: '#34C759' },
  { name: 'Warm Graphite', hex: '#8E8E93' },
] as const;

export function normalizeHexColor(value: string, allowShort = true): string | null {
  let digits = value.trim().replace(/^#/, '');
  if (allowShort && /^[0-9a-f]{3}$/i.test(digits)) {
    digits = [...digits].map((digit) => digit + digit).join('');
  }
  return /^(?:[0-9a-f]{6}|[0-9a-f]{8})$/i.test(digits) ? '#' + digits.toUpperCase() : null;
}

export function parseHexColor(value: string): RgbaColor | null {
  const hex = normalizeHexColor(value);
  if (!hex) return null;
  return {
    red: Number.parseInt(hex.slice(1, 3), 16),
    green: Number.parseInt(hex.slice(3, 5), 16),
    blue: Number.parseInt(hex.slice(5, 7), 16),
    alpha: hex.length === 9 ? Number.parseInt(hex.slice(7, 9), 16) / 255 : 1,
  };
}

export function rgbaCss(color: RgbaColor, opacity = 1): string {
  const alpha = Math.max(0, Math.min(1, color.alpha * opacity));
  return 'rgba(' + color.red + ', ' + color.green + ', ' + color.blue + ', ' + alpha + ')';
}

function editorPreset(hex: string): EditorTextColorPreset | undefined {
  const normalized = normalizeHexColor(hex, false);
  if (normalized === '#EA580C') return EDITOR_TEXT_COLORS.find((preset) => preset.id === 'coral');
  return EDITOR_TEXT_COLORS.find((preset) =>
    preset.lightHex === normalized || preset.darkHex === normalized);
}

export function canonicalEditorTextColor(hex: string | null | undefined): string | null {
  if (!hex) return null;
  const normalized = normalizeHexColor(hex, false);
  if (!normalized) return null;
  return editorPreset(normalized)?.lightHex ?? normalized;
}

export function resolveEditorTextColor(hex: string | null | undefined, scheme: ColorScheme): string | null {
  if (!hex) return null;
  const normalized = normalizeHexColor(hex, false);
  if (!normalized) return null;
  const preset = editorPreset(normalized);
  return preset ? (scheme === 'dark' ? preset.darkHex : preset.lightHex) : normalized;
}

/** RichNoteConverter.swift: highlight ink is independently adapted from its fill. */
export function resolveHighlightColors(name: EditorHighlightName, scheme: ColorScheme): {
  foreground: string;
  background: string;
} {
  const color = parseHexColor(EDITOR_HIGHLIGHTS[name]);
  if (!color) return { foreground: 'inherit', background: 'transparent' };
  const adapt = (channel: number): number =>
    scheme === 'dark' ? Math.min(255, channel * 0.65 + 255 * 0.35) : Math.max(0, channel * 0.78);
  return {
    foreground: rgbaCss({ red: adapt(color.red), green: adapt(color.green), blue: adapt(color.blue), alpha: 1 }),
    background: rgbaCss(color, scheme === 'dark' ? 0.28 : 0.22),
  };
}

/** AppleNotesTheme.swift uses sRGB channel weights, not gamma-corrected luminance. */
export function contrastingAccentColor(hex: string, secondary = false): string {
  const color = parseHexColor(hex);
  const luminance = color ? (0.2126 * color.red + 0.7152 * color.green + 0.0722 * color.blue) / 255 : 1;
  return luminance > 0.52
    ? 'rgba(0, 0, 0, ' + (secondary ? 0.68 : 0.88) + ')'
    : 'rgba(255, 255, 255, ' + (secondary ? 0.86 : 1) + ')';
}

export function accessibleAccentColor(hex: string, scheme: ColorScheme): string {
  const color = parseHexColor(hex);
  if (!color) return scheme === 'dark' ? '#F5C211' : '#8F6000';
  const luminance = (0.2126 * color.red + 0.7152 * color.green + 0.0722 * color.blue) / 255;
  if (scheme === 'dark') {
    if (luminance >= 0.45) return rgbaCss({ ...color, alpha: 1 });
    const lift = (channel: number) => Math.min(255, Math.round(channel + (255 - channel) * 0.42));
    return rgbaCss({ red: lift(color.red), green: lift(color.green), blue: lift(color.blue), alpha: 1 });
  }
  if (luminance <= 0.45) return rgbaCss(color);
  return rgbaCss({ red: color.red * 0.58, green: color.green * 0.54, blue: color.blue * 0.45, alpha: 1 });
}
