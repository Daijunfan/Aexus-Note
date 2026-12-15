import type { LucideIcon } from 'lucide-react';
import {
  BookOpen, Braces, Calendar, Code2, Compass, FileCode, FileLock2, FileText, Folder,
  GraduationCap, Leaf, Lightbulb, PenTool, Presentation, Scale, Sigma, Sparkles, Sun, Table2, Target,
} from 'lucide-react';

const symbolIcons = new Map<string, LucideIcon>([
  ['sun', Sun], ['cloudsun', Sun], ['sun.max.fill', Sun], ['calendardays', Calendar], ['calendar', Calendar],
  ['folder', Folder], ['folder.fill', Folder], ['target', Target], ['bookopen', BookOpen], ['book', BookOpen], ['book.pages', BookOpen],
  ['clipboardlist', Table2], ['database', Table2], ['tablecells', Table2], ['leaf', Leaf], ['sprout', Leaf],
  ['leaf.fill', Leaf], ['microscope', Sparkles], ['sparkles.rectangle.stack', Sparkles],
  ['graduationcap', GraduationCap], ['graduationcap.fill', GraduationCap], ['compass', Compass], ['safari', Compass],
  ['scale', Scale], ['scalemass.fill', Scale], ['sparkles', Lightbulb], ['lightbulb', Lightbulb],
  ['lightbulb.fill', Lightbulb], ['doc.text', FileText], ['lock.doc', FileLock2],
  ['studio.html', Code2], ['studio.markdown', FileCode], ['studio.svg', PenTool],
  ['studio.latex', Sigma], ['studio.slides', Presentation], ['studio.data', Braces],
]);

export function PageBadge({ icon, size = 15 }: { icon?: string; size?: number }) {
  const raw = icon?.trim() ?? '';
  if (!raw.startsWith('icon:') && !raw.includes('.') && /[^\x00-\x7F]/.test(raw)) {
    return <span className="ax-entity-emoji" style={{ fontSize: size }} aria-hidden="true">{raw}</span>;
  }
  const symbol = raw.startsWith('icon:') ? raw.split(':')[1].toLowerCase() : raw;
  const Icon = symbolIcons.get(symbol);
  if (Icon) return <Icon size={size} strokeWidth={2.05} aria-hidden="true" />;
  return <svg width={size} height={size} viewBox="0 0 16 16" fill="none" stroke="currentColor" strokeWidth="1.35"
    strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"
    style={symbol === 'note.text' ? { color: 'var(--ax-accent-ink, #9a6700)' } : undefined}>
    {symbol === 'note.text' ? <>
      <rect x="1.4" y="2" width="13.2" height="12" rx="1.8" />
      <path d="M2 3.3H14V4.5H2Z" fill="currentColor" />
      <path d="M4 7h8M4 9h8M4 11h5" strokeWidth="1.05" />
    </> : <>
      <rect x="2.6" y="1.2" width="10.8" height="13.6" rx="1.45" />
      <path d="M5 4h2m2 0h2M5 6h1.2M9 6h2M5 8.5h6v3.8H5zM5 11.6l1.6-1.4 1.7 1.4 1.5-1 1.2 1" strokeWidth="1" />
    </>}
  </svg>;
}
