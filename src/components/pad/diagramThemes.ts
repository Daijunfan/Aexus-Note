export const DIAGRAM_THEME_OPTIONS = [
  { id: 'paper', labelZh: '论文黑白', labelEn: 'Paper B&W', descZh: '纯灰阶，适合论文与黑白打印', descEn: 'Grayscale for papers and print', swatches: ['#FFFFFF', '#F3F4F6', '#111111'] },
  { id: 'warm', labelZh: '暖纸原色', labelEn: 'Warm Paper', descZh: '象牙纸底与编辑级彩墨', descEn: 'Ivory paper and editorial inks', swatches: ['#FAF8F4', '#EEF4FB', '#2563EB'] },
  { id: 'academic', labelZh: '顶刊蓝灰', labelEn: 'Academic IEEE', descZh: '钢蓝与青绿，适合顶刊论文', descEn: 'Steel blue and teal for papers', swatches: ['#FFFFFF', '#EFF6FF', '#1D4ED8'] },
  { id: 'nature', labelZh: '自然科研', labelEn: 'Nature Sage', descZh: '鼠尾草绿与琥珀赭石', descEn: 'Botanical sage and amber ochre', swatches: ['#FFFFFF', '#ECFDF5', '#2D6A4F'] },
  { id: 'neutral', labelZh: '瑞士中性', labelEn: 'Neutral', descZh: '瑞士冷灰与高对比石墨', descEn: 'Swiss cool gray and graphite', swatches: ['#FFFFFF', '#F4F4F5', '#18181B'] },
  { id: 'dark', labelZh: '暗夜曜石', labelEn: 'Obsidian Dark', descZh: '曜石暗底与高明度彩墨', descEn: 'Luminous accents on obsidian', swatches: ['#13161C', '#1E2D45', '#60A5FA'] },
] as const;

export type DiagramTheme = typeof DIAGRAM_THEME_OPTIONS[number]['id'];

export function normalizeDiagramTheme(raw?: string): DiagramTheme {
  if (raw === 'default') return 'academic';
  if (raw === 'forest') return 'nature';
  return DIAGRAM_THEME_OPTIONS.find(option => option.id === raw)?.id ?? 'warm';
}

export function diagramBackground(theme: DiagramTheme): string {
  return DIAGRAM_THEME_OPTIONS.find(option => option.id === theme)!.swatches[0];
}

export interface DiagramPalette {
  dark: boolean;
  bg: string;
  card: string;
  subtle: string;
  ink: string;
  muted: string;
  line: string;
  border: string;
  grid: string;
  series: readonly string[];
  surfaces: readonly string[];
  strokes: readonly string[];
}

export const DIAGRAM_PALETTES: Record<DiagramTheme, DiagramPalette> = {
  paper: {
    dark: false,
    bg: '#FFFFFF',
    card: '#FFFFFF',
    subtle: '#F4F4F5',
    ink: '#111111',
    muted: '#525252',
    line: '#262626',
    border: '#171717',
    grid: '#E5E5E5',
    series: ['#171717', '#525252', '#737373', '#3F3F46', '#A3A3A3', '#262626'],
    surfaces: ['#F5F5F5', '#EBEBEB', '#F9F9F9', '#E5E5E5', '#F0F0F0', '#FAFAFA'],
    strokes: ['#171717', '#404040', '#525252', '#262626', '#666666', '#171717'],
  },
  warm: {
    dark: false,
    bg: '#FAF8F4',
    card: '#FFFFFF',
    subtle: '#F3EFE7',
    ink: '#1C1917',
    muted: '#57534E',
    line: '#57534E',
    border: '#8A7E6E',
    grid: '#E7E1D6',
    series: ['#2563EB', '#0F766E', '#C2591A', '#6D4C9F', '#B45309', '#0E7490'],
    surfaces: ['#EDF4FC', '#E9F6F2', '#FDF1E8', '#F2EFFB', '#FEF6E4', '#EAF5F8'],
    strokes: ['#3B6EA8', '#1F7A68', '#C56833', '#7A5EA8', '#B7791F', '#1D7C8C'],
  },
  academic: {
    dark: false,
    bg: '#FFFFFF',
    card: '#F8FAFC',
    subtle: '#F1F5F9',
    ink: '#0F172A',
    muted: '#475569',
    line: '#334155',
    border: '#1E3A5F',
    grid: '#E2E8F0',
    series: ['#1D4ED8', '#0F766E', '#C2410C', '#6D28D9', '#0369A1', '#BE185D'],
    surfaces: ['#EFF6FF', '#F0FDFA', '#FFF7ED', '#F5F3FF', '#F0F9FF', '#FDF2F8'],
    strokes: ['#2563EB', '#0D9488', '#D97706', '#7C3AED', '#0284C7', '#DB2777'],
  },
  nature: {
    dark: false,
    bg: '#FFFFFF',
    card: '#FAFCFA',
    subtle: '#F1F6F3',
    ink: '#132A1E',
    muted: '#466355',
    line: '#2D5A43',
    border: '#2D5A43',
    grid: '#DFEAE3',
    series: ['#2D6A4F', '#B45309', '#2B6CB0', '#7C3AED', '#0F766E', '#B91C1C'],
    surfaces: ['#ECFDF5', '#FEF3C7', '#EFF6FF', '#F5F3FF', '#F0FDFA', '#FEF2F2'],
    strokes: ['#2D6A4F', '#C2671F', '#3B82F6', '#8B5CF6', '#14B8A6', '#DC2626'],
  },
  neutral: {
    dark: false,
    bg: '#FFFFFF',
    card: '#FAFAFA',
    subtle: '#F4F4F5',
    ink: '#18181B',
    muted: '#52525B',
    line: '#3F3F46',
    border: '#27272A',
    grid: '#E4E4E7',
    series: ['#2563EB', '#18181B', '#0F766E', '#D97706', '#7C3AED', '#52525B'],
    surfaces: ['#F4F4F5', '#EFF6FF', '#F0FDFA', '#FFFBEB', '#F5F3FF', '#E4E4E7'],
    strokes: ['#3F3F46', '#2563EB', '#0D9488', '#D97706', '#7C3AED', '#52525B'],
  },
  dark: {
    dark: true,
    bg: '#13161C',
    card: '#1C212B',
    subtle: '#232936',
    ink: '#F1F5F9',
    muted: '#94A3B8',
    line: '#94A3B8',
    border: '#475569',
    grid: '#2A3241',
    series: ['#60A5FA', '#34D399', '#F59E0B', '#A78BFA', '#38BDF8', '#FB7185'],
    surfaces: ['#1B2A42', '#15332C', '#382815', '#2A2142', '#162F3F', '#3A1D29'],
    strokes: ['#60A5FA', '#34D399', '#F59E0B', '#A78BFA', '#38BDF8', '#FB7185'],
  },
};

export const DIAGRAM_FONT_FAMILY =
  '-apple-system, BlinkMacSystemFont, "PingFang SC", "SF Pro Text", "Helvetica Neue", Arial, "Microsoft YaHei", sans-serif';

export const DIAGRAM_MONO_FAMILY =
  'ui-monospace, "SF Mono", Menlo, Monaco, Consolas, monospace';

export function escapeSvgText(value: string): string {
  return value
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

let measureCanvas: CanvasRenderingContext2D | null | undefined;
export function measureTextWidth(text: string, fontSize = 13, fontWeight = 500, mono = false): number {
  if (typeof document !== 'undefined') {
    if (measureCanvas === undefined) {
      measureCanvas = document.createElement('canvas').getContext('2d');
    }
    if (measureCanvas) {
      measureCanvas.font = `${fontWeight} ${fontSize}px ${mono ? DIAGRAM_MONO_FAMILY : DIAGRAM_FONT_FAMILY}`;
      return Math.ceil(measureCanvas.measureText(text).width);
    }
  }
  let width = 0;
  for (const ch of text) {
    width += ch.charCodeAt(0) > 0x7f ? fontSize * 1.02 : fontSize * 0.58;
  }
  return Math.ceil(width);
}

export function wrapTextLines(text: string, maxWidth: number, fontSize = 13, fontWeight = 500): string[] {
  const clean = text.trim();
  if (!clean) return [''];
  if (measureTextWidth(clean, fontSize, fontWeight) <= maxWidth) return [clean];
  const explicit = clean.split(/<br\s*\/?>|\\n/i);
  const lines: string[] = [];
  for (const seg of explicit) {
    const tokens = seg.match(/[\u4e00-\u9fff\u3000-\u303f\uff00-\uffef]|[^\s\u4e00-\u9fff]+|\s+/g) ?? [seg];
    let cur = '';
    for (const tok of tokens) {
      const candidate = cur ? cur + tok : tok.trimStart();
      if (cur && measureTextWidth(candidate.trimEnd(), fontSize, fontWeight) > maxWidth) {
        lines.push(cur.trimEnd());
        cur = tok.trimStart();
      } else {
        cur = candidate;
      }
    }
    if (cur.trim()) lines.push(cur.trim());
  }
  return lines.length ? lines : [clean];
}
