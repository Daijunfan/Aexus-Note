import { invoke } from '@tauri-apps/api/core';
import { accessibleAccentColor, contrastingAccentColor, normalizeHexColor, parseHexColor, rgbaCss } from './colors';

export type ThemePreference = 'light' | 'dark' | 'system';
export type ResolvedTheme = 'light' | 'dark';
export type HostPlatform = 'macos' | 'windows' | 'linux' | 'web';

export { applyTypography, resolveTypography, resolveSidebarMetrics } from './typography';
export type { TypographySettings, EditorTypography, SidebarMetricOptions, SidebarMetrics } from './typography';
export {
  EDITOR_TEXT_COLORS, EDITOR_HIGHLIGHTS, FOLDER_COLOR_SWATCHES,
  canonicalEditorTextColor, resolveEditorTextColor, resolveHighlightColors,
  normalizeHexColor, parseHexColor, contrastingAccentColor, accessibleAccentColor,
} from './colors';
export type { ColorScheme, RgbaColor, EditorTextColorPreset, EditorHighlightName } from './colors';

function documentRoot(root?: HTMLElement): HTMLElement | undefined {
  return root ?? (typeof document === 'undefined' ? undefined : document.documentElement);
}

function darkMediaQuery(root?: HTMLElement): MediaQueryList | undefined {
  const view = root?.ownerDocument.defaultView ?? (typeof window === 'undefined' ? undefined : window);
  return view?.matchMedia?.('(prefers-color-scheme: dark)');
}

export function normalizeThemePreference(value: unknown): ThemePreference {
  return value === 'light' || value === 'dark' ? value : 'system';
}

export function resolveTheme(preference: ThemePreference, systemDark?: boolean): ResolvedTheme {
  if (preference !== 'system') return preference;
  return (systemDark ?? darkMediaQuery()?.matches ?? false) ? 'dark' : 'light';
}

let lastNativeTheme: string | null = null;

/** No persistence here: settings remain owned by the shared Rust store. */
export function applyTheme(preference: ThemePreference, root?: HTMLElement): ResolvedTheme {
  const target = documentRoot(root);
  const normalized = normalizeThemePreference(preference);
  const resolved = resolveTheme(normalized, darkMediaQuery(target)?.matches);
  if (target) {
    target.dataset.theme = normalized;
    target.dataset.resolvedTheme = resolved;
  }
  const nativeKey = `${normalized}:${resolved}`;
  if (!root && typeof window !== 'undefined' && '__TAURI_INTERNALS__' in window && lastNativeTheme !== nativeKey) {
    lastNativeTheme = nativeKey;
    void invoke('set_window_theme', { appearance: normalized }).catch(() => { lastNativeTheme = null; });
  }
  return resolved;
}

/** Returns a disposer; safe for a React StrictMode effect to install and remove. */
export function watchSystemTheme(
  onChange?: (theme: ResolvedTheme) => void,
  root?: HTMLElement,
): () => void {
  const target = documentRoot(root);
  const query = darkMediaQuery(target);
  if (!query) return () => undefined;
  const update = (): void => {
    if (normalizeThemePreference(target?.dataset.theme) !== 'system') return;
    const resolved = applyTheme('system', root);
    onChange?.(resolved);
  };
  update();
  query.addEventListener('change', update);
  return () => query.removeEventListener('change', update);
}

export function detectHostPlatform(): HostPlatform {
  if (typeof document !== 'undefined') {
    const declared = document.documentElement.dataset.platform;
    if (declared === 'macos' || declared === 'windows' || declared === 'linux' || declared === 'web') return declared;
  }
  if (typeof navigator === 'undefined') return 'web';
  const nav = navigator as Navigator & { userAgentData?: { platform?: string } };
  const platform = nav.userAgentData?.platform || nav.platform || nav.userAgent;
  if (/mac|iphone|ipad|ipod/i.test(platform)) return 'macos';
  if (/win/i.test(platform)) return 'windows';
  if (/linux/i.test(platform)) return 'linux';
  return 'web';
}

/** OS controls stay native; this only exposes spacing and keyboard hints to CSS. */
export function applyPlatform(platform: HostPlatform = detectHostPlatform(), root?: HTMLElement): HostPlatform {
  const target = documentRoot(root);
  if (target) target.dataset.platform = platform;
  return platform;
}

export function applyAccent(value: string, root?: HTMLElement): string {
  const hex = normalizeHexColor(value) ?? '#E5A900';
  const color = parseHexColor(hex);
  const target = documentRoot(root);
  if (!target || !color) return hex;
  const variables: Record<string, string> = {
    '--notes-accent': hex,
    '--notes-accent-rgb': color.red + ', ' + color.green + ', ' + color.blue,
    '--notes-accent-ink-light': accessibleAccentColor(hex, 'light'),
    '--notes-accent-ink-dark': accessibleAccentColor(hex, 'dark'),
    '--notes-on-accent': contrastingAccentColor(hex),
    '--notes-on-accent-secondary': contrastingAccentColor(hex, true),
    '--notes-selection': rgbaCss(color, 0.24),
    '--notes-selection-border': rgbaCss(color, 0.55),
    '--notes-sidebar-selection': rgbaCss(color, 0.14),
    '--notes-sidebar-selection-border': rgbaCss(color, 0.32),
    '--notes-rail-selection': rgbaCss(color, 0.15),
    '--editor-accent-light': accessibleAccentColor(hex, 'light'),
    '--editor-accent-dark': accessibleAccentColor(hex, 'dark'),
  };
  for (const [name, colorValue] of Object.entries(variables)) target.style.setProperty(name, colorValue);
  return hex;
}
