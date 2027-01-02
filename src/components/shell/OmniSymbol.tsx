import {
  AudioLines, Bookmark, BookOpen, Braces, CalendarDays, Code2, File, FileCode, Flag, Folder,
  Globe, Heart, House, Image, Lightbulb, Link, List, ListChecks, Clock3, PencilLine, PenTool,
  Presentation, Sigma, Star, Table2, Tag, User,
} from 'lucide-react';
import type { LucideIcon } from 'lucide-react';
import type { OmniResult } from './useOmniResults';

const symbols: Record<string, LucideIcon> = {
  photo: Image, 'scribble.variable': PencilLine, waveform: AudioLines, 'doc.fill': File,
  book: BookOpen, 'books.vertical': BookOpen, bookmark: Bookmark, calendar: CalendarDays, checklist: ListChecks,
  clock: Clock3, doc: File, flag: Flag, folder: Folder, globe: Globe, heart: Heart, house: House,
  lightbulb: Lightbulb, link: Link, 'list.bullet': List, person: User, star: Star, tablecells: Table2, tag: Tag,
  'studio.html': Code2, 'studio.markdown': FileCode, 'studio.svg': PenTool,
  'studio.latex': Sigma, 'studio.slides': Presentation, 'studio.data': Braces,
};

export function resultSymbol(hit: OmniResult): string {
  switch (hit.kind) {
    case 'note': return hit.isLocked ? 'lock.doc' : 'doc.text';
    case 'page': return hit.icon || 'doc.richtext';
    case 'canvas': return hit.padKind === 'code' ? 'studio.html' : 'rectangle.3.group';
    case 'topology': return 'point.3.connected.trianglepath.dotted';
    case 'attachment':
      switch (hit.attachmentKind) {
        case 'image': return 'photo';
        case 'sketch': return 'scribble.variable';
        case 'pdf': return 'doc.richtext';
        case 'audio': return 'waveform';
        default: return 'doc.fill';
      }
  }
}

function documentSymbol(name: string) {
  return <>
    <path d="M4.7 1.1h5.1l3.4 3.5v8.6c0 1-.7 1.7-1.7 1.7H4.7c-1 0-1.8-.7-1.8-1.7V2.8c0-1 .8-1.7 1.8-1.7Z" />
    <path d="M9.6 1.35v2.3q0 1.15 1.15 1.15h2.2" />
    {name === 'lock.doc' ? <>
      <rect x="5.8" y="8.8" width="4.4" height="3.6" rx=".65" fill="currentColor" />
      <path d="M6.55 8.8V7.7a1.45 1.45 0 1 1 2.9 0v1.1" />
    </> : name === 'doc.text' ? <path d="M5.5 7.1h5M5.5 9.45h5M5.5 11.8h3.2" />
      : <><rect x="5.2" y="6.8" width="5.6" height="3.4" rx=".3" fill="currentColor" stroke="none" /><path d="M5.5 12h5" /></>}
  </>;
}

function artwork(name: string) {
  switch (name) {
    case 'terminal': return <>
      <rect x=".9" y="2.4" width="14.2" height="11.2" rx="1.85" />
      <path d="m4.1 5.7 2 2.1-2 2M8 10.1h2.6" />
    </>;
    case 'square.and.pencil': return <>
      <path d="M8.4 3.1H3.5q-2 0-2 2v7.4q0 2 2 2h7.4q2 0 2-2V7.6" />
      <path d="m5.35 10.7.6-2.35L12.8 1.5q.7-.75 1.55.1t.1 1.55L7.6 10Z" fill="currentColor" />
    </>;
    case 'rectangle.3.group': return <>
      <rect x=".8" y="1.7" width="6.3" height="5.3" rx=".95" />
      <rect x=".8" y="9" width="6.3" height="5.3" rx=".95" />
      <rect x="9.1" y="3.5" width="6.1" height="9" rx=".95" />
    </>;
    case 'point.3.connected.trianglepath.dotted': return <>
      <path d="M5.3 3.3h5.4M4 5l3.1 6M12 5l-3.1 6" strokeDasharray=".1 2" strokeWidth="1.6" />
      <circle cx="3.1" cy="3.3" r="1.7" /><circle cx="12.9" cy="3.3" r="1.7" /><circle cx="8" cy="12.8" r="1.7" />
    </>;
    case 'keyboard': return <>
      <rect x=".8" y="3.2" width="14.4" height="9.6" rx="1.6" />
      <path d="M3.5 5.9h9M3.5 8.3h9" strokeDasharray=".15 2.05" strokeWidth="1.4" />
      <path d="M5.1 10.4h5.8" />
    </>;
    case 'sidebar.right': return <>
      <rect x=".9" y="2.2" width="14.2" height="11.6" rx="1.8" />
      <path d="M9.4 2.3v11.4M11.5 5h1.5M11.5 7.4h1.5M11.5 9.8h1.5" />
    </>;
    default: return documentSymbol(name);
  }
}

export function OmniSymbol({ name, size = 14 }: { name: string; size?: number }) {
  if (/[^\x00-\x7f]/.test(name) && !name.includes('.')) return <span>{name}</span>;
  const base = name.replace(/\.fill$/, '');
  const Icon = Object.hasOwn(symbols, name) ? symbols[name] : Object.hasOwn(symbols, base) ? symbols[base] : undefined;
  if (Icon) return <Icon size={size} strokeWidth={1.9} fill={name.endsWith('.fill') ? 'currentColor' : 'none'} />;
  return <svg width={size} height={size} viewBox="0 0 16 16" stroke="currentColor" fill="none"
    strokeWidth={name === 'terminal' ? 1.5 : 1.25} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    {artwork(name)}
  </svg>;
}
