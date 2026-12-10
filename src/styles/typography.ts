/** Native RichNoteTypography.swift metrics; setting changes affect fonts and gutters together. */
export interface TypographySettings {
  defaultFontSize?: number;
  zoomScale?: number;
}

export interface EditorTypography {
  zoomScale: number;
  scale: number;
  body: number;
  title: number;
  heading: number;
  subheading: number;
  mono: number;
  indentStep: number;
  monoIndentStep: number;
  checklistLeading: number;
  checkboxSize: number;
  markerGap: number;
  checklistIndent: number;
  bulletIndent: number;
  numberedIndent: number;
  quoteIndent: number;
  monoIndent: number;
  lineSpacing: number;
  headingLineSpacing: number;
  monoLineSpacing: number;
}

export function resolveTypography(settings: TypographySettings = {}): EditorTypography {
  const rawZoom = settings.zoomScale ?? 1;
  const zoomScale = Number.isFinite(rawZoom)
    ? Math.round(Math.min(2, Math.max(0.7, rawZoom)) * 100) / 100
    : 1;
  const preferredBody = settings.defaultFontSize ?? 15.5;
  const bodyBase = Math.max(11, Number.isFinite(preferredBody) && preferredBody > 0 ? preferredBody : 15.5);
  const fontScale = (bodyBase / 15.5) * zoomScale;
  const scale = Math.max(0.55, fontScale);
  const halfPoint = (size: number, minimum: number): number => Math.max(minimum, Math.round(size * 2) / 2);
  const checklistLeading = Math.max(2, Math.round(4 * scale));
  const checkboxSize = Math.max(11, Math.round(15.5 * scale));
  const markerGap = Math.max(6, Math.round(8.5 * scale));
  return {
    zoomScale, scale,
    body: halfPoint(bodyBase * zoomScale, 9),
    title: halfPoint(25 * fontScale, 13),
    heading: halfPoint(20 * fontScale, 11.5),
    subheading: halfPoint(17 * fontScale, 10),
    mono: halfPoint(13.5 * fontScale, 8.5),
    indentStep: Math.max(14, Math.round(22 * scale)),
    monoIndentStep: Math.max(12, Math.round(18 * scale)),
    checklistLeading, checkboxSize, markerGap,
    checklistIndent: checklistLeading + checkboxSize + markerGap,
    bulletIndent: Math.max(16, Math.round(24 * scale)),
    numberedIndent: Math.max(24, Math.round(36 * scale)),
    quoteIndent: Math.max(12, Math.round(18 * scale)),
    monoIndent: Math.max(10, Math.round(14 * scale)),
    lineSpacing: Math.max(2, Math.round(4 * scale)),
    headingLineSpacing: Math.max(2, Math.round(3 * scale)),
    monoLineSpacing: Math.max(2, Math.round(3.5 * scale)),
  };
}

/** SidebarStore.uiZoomScale constrains chrome independently of rich text. */
function interfaceScale(zoomScale: number): number {
  return Math.min(1.5, Math.max(0.8, zoomScale));
}

function sidebarWidthFactor(scale: number): number {
  return Math.max(0.85, Math.min(1.3, 1 + (scale - 1) * 0.45));
}

export function applyTypography(settings: TypographySettings = {}, root?: HTMLElement): EditorTypography {
  const metrics = resolveTypography(settings);
  const target = root ?? (typeof document === 'undefined' ? undefined : document.documentElement);
  if (!target) return metrics;
  const uiScale = interfaceScale(metrics.zoomScale);
  target.style.setProperty('--ui-scale', String(uiScale));
  target.style.setProperty('--editor-scale', String(metrics.scale));
  const railScale = Math.min(1.18, Math.max(0.88, uiScale));
  target.style.setProperty('--rail-scale', String(railScale));
  target.style.setProperty('--sidebar-width-factor', String(sidebarWidthFactor(uiScale)));
  const sizes: Record<string, number> = {
    '--rail-width': Math.round(62 * railScale),
    '--rail-item-width': 50 * railScale,
    '--rail-item-height': 48 * railScale,
    '--rail-row-height': 52 * railScale,
    '--rail-icon-size': 17 * railScale,
    '--rail-label-size': 10.5 * railScale,
    '--tree-row-height': Math.round(30 * Math.min(1.3, Math.max(0.86, uiScale))) + 1,
    '--tree-indent-step': Math.round(14 * Math.min(1.2, Math.max(0.88, uiScale))),
    '--tree-disclosure-width': Math.round(16 * Math.min(1.2, Math.max(0.88, uiScale))),
    '--font-editor-body': metrics.body,
    '--font-editor-title': metrics.title,
    '--font-editor-heading': metrics.heading,
    '--font-editor-subheading': metrics.subheading,
    '--font-editor-mono': metrics.mono,
    '--editor-indent-step': metrics.indentStep,
    '--editor-mono-indent-step': metrics.monoIndentStep,
    '--editor-checklist-leading': metrics.checklistLeading,
    '--editor-checkbox-size': metrics.checkboxSize,
    '--editor-marker-gap': metrics.markerGap,
    '--editor-checklist-indent': metrics.checklistIndent,
    '--editor-bullet-indent': metrics.bulletIndent,
    '--editor-numbered-indent': metrics.numberedIndent,
    '--editor-quote-indent': metrics.quoteIndent,
    '--editor-mono-indent': metrics.monoIndent,
    '--editor-line-spacing': metrics.lineSpacing,
    '--editor-heading-line-spacing': metrics.headingLineSpacing,
    '--editor-mono-line-spacing': metrics.monoLineSpacing,
  };
  for (const [name, size] of Object.entries(sizes)) target.style.setProperty(name, size + 'px');
  return metrics;
}

export interface SidebarMetricOptions {
  zoomScale?: number;
  availableWidth?: number;
  isCanvas?: boolean;
  persistedWidth?: number;
  liveWidth?: number;
}

export interface SidebarMetrics {
  railWidth: number;
  widthFactor: number;
  minWidth: number;
  maxWidth: number;
  width: number;
}

/** SidebarView.swift/ActivityRailView.swift, including the narrow Pad/Map rule. */
export function resolveSidebarMetrics(options: SidebarMetricOptions = {}): SidebarMetrics {
  const zoom = interfaceScale(resolveTypography({ zoomScale: options.zoomScale }).zoomScale);
  const railWidth = Math.round(62 * Math.min(1.18, Math.max(0.88, zoom)));
  const widthFactor = sidebarWidthFactor(zoom);
  const availableWidth = options.availableWidth;
  const viewport = availableWidth !== undefined && Number.isFinite(availableWidth) && availableWidth > 0
    ? availableWidth : undefined;
  const narrowCanvas = viewport !== undefined && viewport < 1040 && options.isCanvas === true;
  const zoomedMin = Math.round((narrowCanvas ? 212 : 252) * Math.min(1.25, widthFactor));
  const zoomedMax = Math.round(600 * Math.min(1.25, widthFactor));
  const minWidth = viewport !== undefined
    ? Math.min(zoomedMin, Math.max(240, Math.floor(viewport - railWidth - 2 - 360)))
    : zoomedMin;
  const roomForPanel = viewport !== undefined
    ? (narrowCanvas ? Math.floor(viewport * 0.26) : viewport - railWidth - 2 - 360)
    : zoomedMax;
  const maxWidth = Math.max(minWidth, Math.min(zoomedMax, Math.floor(roomForPanel)));
  const preferred = options.persistedWidth ?? 286;
  const savedWidth = Number.isFinite(preferred) && preferred > 0 ? preferred : 286;
  const liveWidth = options.liveWidth;
  const rawWidth = liveWidth !== undefined && Number.isFinite(liveWidth)
    ? liveWidth : Math.round(savedWidth * widthFactor);
  return { railWidth, widthFactor, minWidth, maxWidth, width: Math.min(Math.max(rawWidth, minWidth), maxWidth) };
}
