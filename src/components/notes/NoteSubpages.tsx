import { useCallback, useEffect, useId, useLayoutEffect, useRef, useState } from 'react';
import { flushSync } from 'react-dom';
import { ChevronRight, FilePlus2, FileText, Plus } from 'lucide-react';
import { request } from '../../api';
import { withWorkspaceWriteBarrier } from '../../store';
import { PageBadge } from '../common/PageBadge';
import { ErrorState } from '../common/ResourceState';
import { formatForDisplay } from '../common/formulaDisplay';
import { message, preferences } from '../common/models';
import { useLanguage } from '../common/useLanguage';
import { makeRichText } from '../editor/model';
import { buildPageCreationItems } from '../sidebar/pageMenuItems';
import { anchorAt, SidebarMenu } from '../sidebar/ui';
import type { MenuAnchor } from '../sidebar/ui';
import { createStudioPageInit, getStudioPageKind } from '../workspace/studioPageCatalog';
import type { StudioPageKind } from '../workspace/studioPageCatalog';
import './note-subpages.css';

type Kind = 'notes' | 'notion';
interface PageRef { id: string; kind: Kind }
interface Entry extends PageRef {
  parent: PageRef | null; title: string; icon: string; isDeleted: boolean; isLocked: boolean;
}
interface Props {
  noteId: string; revision: number; readOnly: boolean; zoomScale: number; active?: boolean;
  onOpen: (id: string, kind?: string) => void;
  onChanged: () => void;
  onError: (message: string) => void;
}

function StackedPages() {
  return <svg className="ax-subpages-icon" width="12" height="14" viewBox="0 0 12 14" fill="none" stroke="currentColor"
    strokeWidth="1.15" strokeLinejoin="round" strokeLinecap="round" aria-hidden="true">
    <path d="M3.75 2.2V1.7q0-1 1-1h3.4l3.1 3.2v6q0 1-1 1h-.5M8 .85v2.3q0 .75.75.75h2.3" />
    <path d="M.8 4.5q0-1 1-1h3.25L8.2 6.8v5.45q0 1-1 1H1.8q-1 0-1-1ZM5 3.7V6q0 .8.8.8h2.1" />
  </svg>;
}

export function NoteSubpages(props: Props) {
  return <SubpageIndex key={props.noteId} {...props} />;
}

function SubpageIndex({ noteId, revision, readOnly, zoomScale, active = true, onOpen, onChanged, onError }: Props) {
  const t = useLanguage();
  const listId = useId();
  const [expanded, setExpanded] = useState(true);
  const [children, setChildren] = useState<Entry[]>([]);
  const [error, setError] = useState('');
  const [attempt, setAttempt] = useState(0);
  const [busy, setBusy] = useState(false);
  const [addMenuAnchor, setAddMenuAnchor] = useState<MenuAnchor | null>(null);
  const closeAddMenu = useCallback(() => setAddMenuAnchor(null), []);
  const generation = useRef(0);
  const writing = useRef(false);
  const writable = useRef(!readOnly);
  useLayoutEffect(() => { writable.current = !readOnly; }, [readOnly]);
  const completedKey = useRef<string | null>(null);
  useLayoutEffect(() => {
    const invalidate = () => {
      generation.current += 1;
      completedKey.current = null;
      flushSync(() => {
        setChildren([]); setError(''); setBusy(false);
        setAttempt(value => value + 1);
      });
    };
    window.addEventListener('aexus:store-replaced', invalidate);
    window.addEventListener('aexus:note-visibility-invalidated', invalidate);
    return () => {
      generation.current += 1;
      window.removeEventListener('aexus:store-replaced', invalidate);
      window.removeEventListener('aexus:note-visibility-invalidated', invalidate);
    };
  }, []);
  useEffect(() => {
    if (!active) return;
    const owner = generation.current;
    const key = `${noteId}:${revision}:${attempt}:${owner}`;
    if (completedKey.current === key) return;
    let live = true;
    void request<Entry[]>('tree.list', { directParent: { kind: 'notes', id: noteId } }).then(entries => {
      if (!live || generation.current !== owner) return;
      completedKey.current = key;
      // PageLibraryStore.activeChildren preserves the mixed repository order.
      const rows = entries.filter(item => !item.isDeleted && item.parent?.kind === 'notes'
        && item.parent.id === noteId && (item.kind === 'notes' || item.kind === 'notion'));
      setChildren(rows); setError('');
    }).catch((failure: unknown) => {
      if (live && generation.current === owner) { setChildren([]); setError(message(failure)); }
    });
    return () => { live = false; };
  }, [noteId, revision, attempt, active]);

  const create = async (kind: Kind, studioKind?: StudioPageKind) => {
    if (writing.current || !writable.current) return;
    writing.current = true; setBusy(true);
    const owner = generation.current;
    try {
      const created = await withWorkspaceWriteBarrier(async () => {
        if (owner !== generation.current || !writable.current) return;
        if (kind === 'notion' && studioKind) {
          const init = createStudioPageInit(studioKind, t('中文', 'EN') === '中文');
          return request<{ id: string }>('tree.create', {
            kind: 'notion',
            parent: { id: noteId, kind: 'notes' },
            title: init.title,
            icon: init.icon,
            properties: init.properties,
            blocks: init.blocks,
          });
        }
        const document = kind === 'notes' ? {
          schemaVersion: 1, segments: [makeRichText('', preferences(await request('settings.get')).newNoteStartsWith)],
        } : undefined;
        if (owner !== generation.current || !writable.current) return;
        return request<{ id: string }>('tree.create', { kind, parent: { id: noteId, kind: 'notes' }, document });
      });
      if (generation.current !== owner || !created) return;
      if (!created.id) throw new Error(t('创建子页的响应缺少 ID。', 'The new subpage has no ID.'));
      onChanged();
      // Shell navigation enters its own barrier after the creation barrier exits.
      onOpen(created.id, kind);
    } catch (failure) {
      if (owner === generation.current) onError(message(failure));
    } finally {
      writing.current = false;
      if (owner === generation.current) setBusy(false);
    }
  };
  if (error) return <section className="ax-note-subpages">
    <ErrorState error={error} onRetry={() => setAttempt(value => value + 1)} />
  </section>;
  if (!children.length) return null;
  const label = t('子页面索引', 'Subpages');
  const scale = Number.isFinite(zoomScale) && zoomScale > 0 ? zoomScale : 1;
  return <section className="ax-note-subpages" aria-label={label} aria-busy={busy}>
    <header className="ax-subpages-header">
      <button type="button" className="ax-subpages-toggle" aria-expanded={expanded} aria-controls={listId}
        onClick={() => setExpanded(value => !value)}>
        <ChevronRight className="ax-subpages-disclosure" size={12} strokeWidth={3} aria-hidden="true" />
        <StackedPages /><span>{label}</span><span className="ax-subpages-count">{children.length}</span>
      </button>
      {!readOnly && <button type="button" className="ax-menu-trigger ax-subpages-add" disabled={busy}
        aria-label={t('新建子页', 'Add Subpage')} aria-haspopup="menu" aria-expanded={Boolean(addMenuAnchor)}
        title={t('在此笔记下新建子笔记或子页面', 'Create a subnote or subpage under this note')}
        onClick={event => {
          const el = event.currentTarget;
          setAddMenuAnchor(prev => prev ? null : { ...anchorAt(el), trigger: el });
        }}>
        <Plus size={11} strokeWidth={3} aria-hidden="true" />{t('新建子页', 'Add Subpage')}
      </button>}
      {addMenuAnchor && <SidebarMenu
        anchor={addMenuAnchor}
        width={198}
        onClose={closeAddMenu}
        items={[
          { label: t('新建子笔记', 'New Subnote'), icon: <FileText size={14} />, onSelect: () => void create('notes') },
          {
            label: t('新建子页面', 'New Subpage'),
            icon: <FilePlus2 size={14} />,
            submenuWidth: 226,
            children: buildPageCreationItems({
              t,
              onCreateBlockPage: () => void create('notion'),
              onCreateStudioPage: kind => void create('notion', kind),
            }),
          },
        ]}
      />}
    </header>
    <div className="ax-subpages-content" data-collapsed={!expanded || undefined} inert={!expanded} aria-hidden={!expanded || undefined}>
      <ul id={listId} className="ax-subpages-list">
        {children.map(child => {
          const title = formatForDisplay(child.title) || t('无标题页面', 'Untitled Page');
          const studioKind = child.kind === 'notion' ? getStudioPageKind({ icon: child.icon }) : null;
          const kindLabel = child.kind === 'notes'
            ? t('笔记', 'Note')
            : studioKind === 'html' ? 'HTML'
            : studioKind === 'markdown' ? 'MD'
            : studioKind === 'svg' ? 'SVG'
            : studioKind === 'latex' ? 'LaTeX'
            : studioKind === 'slides' ? t('幻灯片', 'Slides')
            : studioKind === 'data' ? t('数据', 'Data')
            : t('页面', 'Page');
          return <li key={child.kind + ':' + child.id}>
            <button type="button" className="ax-subpages-row" aria-label={title} onClick={() => onOpen(child.id, child.kind)}>
              <span className="ax-subpages-badge" aria-hidden="true"><PageBadge icon={child.isLocked ? 'lock.doc' : (child.icon.trim() || (child.kind === 'notes' ? 'note.text' : ''))} size={14} /></span>
              <span className="ax-subpages-name" style={{ fontSize: 12.5 * scale }}>{title}</span>
              <span className="ax-subpages-kind">{kindLabel}</span>
              <ChevronRight size={11} strokeWidth={2.5} aria-hidden="true" />
            </button>
          </li>;
        })}
      </ul>
    </div>
  </section>;
}
