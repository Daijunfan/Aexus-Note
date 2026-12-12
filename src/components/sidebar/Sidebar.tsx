import { lazy, Suspense, useCallback, useEffect, useLayoutEffect, useRef, useState } from 'react';
import { flushSync } from 'react-dom';
import { useWorkspaceStore } from '../../store';
import { useSidebarProjection } from './useSidebarProjection';
import { TagsSidebar } from './TagsSidebar';
import { TreeSidebar } from './TreeSidebar';
import { AttachmentsSidebar, TrashSidebar } from './UtilitySidebars';
import type { SidebarFilter, SidebarProps } from './props';
import type { TagsSidebarViewState } from './viewState';
import './sidebar.css';

const MapLibrary = lazy(() => import('../map').then(m => ({ default: m.MapLibrary })));
const PadLibrary = lazy(() => import('../pad').then(m => ({ default: m.PadLibrary })));

export function Sidebar(props: SidebarProps) {
  const generation = useRef(0);
  const [session, setSession] = useState<number | null>(0);
  useLayoutEffect(() => {
    let live = true;
    const replace = () => {
      const next = ++generation.current;
      // The shared store resets navigation immediately after this event. Remove
      // old inputs, portals and command owners before mounting the new tree.
      flushSync(() => setSession(null));
      queueMicrotask(() => {
        if (live && generation.current === next) setSession(next);
      });
    };
    window.addEventListener('aexus:store-replaced', replace);
    return () => {
      live = false;
      window.removeEventListener('aexus:store-replaced', replace);
    };
  }, []);
  if (session === null) return null;
  return <SidebarSession key={session} {...props} onSelect={(id, kind) => {
    if (session === generation.current) props.onSelect(id, kind);
  }} />;
}

function SidebarSession(props: SidebarProps) {
  const [folderRequest, setFolderRequest] = useState<number | null>(null);
  const [smartRequest, setSmartRequest] = useState<number | null>(null);
  const [selectTagRequest, setSelectTagRequest] = useState<string | null>(null);
  const [tagsView, setTagsView] = useState<TagsSidebarViewState>();
  const [attachmentKind, setAttachmentKind] = useState<string | null>(null);
  const [trashKind, setTrashKind] = useState<'notes' | 'notion' | null>(null);
  const [attachmentEpoch, setAttachmentEpoch] = useState(0);
  useSidebarProjection(() => {
    setSelectTagRequest(null);
    setTagsView(undefined);
    setAttachmentEpoch(value => value + 1);
  });
  const updateFilter = useCallback((filter: SidebarFilter) => {
    if ('attachmentKind' in filter) setAttachmentKind(filter.attachmentKind ?? null);
    if ('trashKind' in filter) setTrashKind(filter.trashKind ?? null);
    props.onFilterChange?.(filter);
  }, [props.onFilterChange]);
  useEffect(() => {
    const folder = () => setFolderRequest(value => (value ?? 0) + 1);
    const smart = () => setSmartRequest(value => (value ?? 0) + 1);
    const selectTag = (event: Event) => {
      const detail: unknown = (event as CustomEvent<unknown>).detail;
      if (!detail || typeof detail !== 'object' || !('tag' in detail) || typeof detail.tag !== 'string') return;
      const tag = detail.tag.trim().replace(/^#+|#+$/g, '');
      if (tag) setSelectTagRequest(tag);
    };
    window.addEventListener('aexus:create-folder', folder);
    window.addEventListener('aexus:create-smart-folder', smart);
    window.addEventListener('aexus:select-tag', selectTag);
    return () => {
      window.removeEventListener('aexus:create-folder', folder);
      window.removeEventListener('aexus:create-smart-folder', smart);
      window.removeEventListener('aexus:select-tag', selectTag);
    };
  }, []);
  const padSelectedId = useWorkspaceStore(state => state.selectedBySection.pad);
  const mapSelectedId = useWorkspaceStore(state => state.selectedBySection.map);
  const group = props.section === 'pad' ? 'pad'
    : props.section === 'map' ? 'map'
    : props.section === 'tags' || props.section === 'smart-folders' ? 'tags'
    : props.section === 'attachments' ? 'attachments'
    : props.section === 'trash' ? 'trash'
    : 'tree';
  const lastTreeSelectedRef = useRef<string | null>(props.selectedId);
  if (group === 'tree') lastTreeSelectedRef.current = props.selectedId;
  const [mounted, setMounted] = useState<{ tree: boolean; pad: boolean; map: boolean }>(() => ({
    tree: group === 'tree', pad: group === 'pad', map: group === 'map',
  }));
  useEffect(() => {
    if ((group === 'tree' && !mounted.tree) || (group === 'pad' && !mounted.pad) || (group === 'map' && !mounted.map)) {
      setMounted(current => ({ ...current, [group]: true }));
    }
  }, [group, mounted.tree, mounted.pad, mounted.map]);
  return <>
    {(mounted.tree || group === 'tree') && <div className="ax-sidebar-slot" hidden={group !== 'tree'} inert={group !== 'tree'} aria-hidden={group !== 'tree'}>
      <TreeSidebar {...props} selectedId={group === 'tree' ? props.selectedId : lastTreeSelectedRef.current} onSelect={(id, kind) => { if (useWorkspaceStore.getState().section === props.section) props.onSelect(id, kind); }} onReserveSectionIntent={props.onReserveSectionIntent ? () => { const originSection = props.section; return useWorkspaceStore.getState().section === originSection ? props.onReserveSectionIntent!() : () => false; } : undefined} onSectionChange={(next, options) => { const originSection = props.section; if (useWorkspaceStore.getState().section === originSection) props.onSectionChange(next, { ...options, canCommit: () => useWorkspaceStore.getState().section === originSection && options?.canCommit?.() !== false }); }} createFolderRequest={folderRequest} onCreateFolderRequestConsumed={() => setFolderRequest(null)} />
    </div>}
    {(mounted.pad || group === 'pad') && <div className="ax-sidebar-slot" hidden={group !== 'pad'} inert={group !== 'pad'} aria-hidden={group !== 'pad'}>
      <Suspense><PadLibrary selectedId={padSelectedId} onSelect={id => { if (useWorkspaceStore.getState().section === 'pad') props.onSelect(id ?? '', id ? 'drawio' : 'none'); }} /></Suspense>
    </div>}
    {(mounted.map || group === 'map') && <div className="ax-sidebar-slot" hidden={group !== 'map'} inert={group !== 'map'} aria-hidden={group !== 'map'}>
      <Suspense><MapLibrary selectedId={mapSelectedId} onSelect={id => { if (useWorkspaceStore.getState().section === 'map') props.onSelect(id ?? '', id ? 'topology' : 'none'); }} /></Suspense>
    </div>}
    {group === 'tags' && <TagsSidebar {...props} selectTagRequest={selectTagRequest} onSelectTagRequestConsumed={() => setSelectTagRequest(null)} viewState={tagsView} onViewStateChange={setTagsView} createSmartFolderRequest={smartRequest} onCreateSmartFolderRequestConsumed={() => setSmartRequest(null)} />}
    {group === 'attachments' && <AttachmentsSidebar key={attachmentEpoch} {...props} initialKind={props.attachmentKind === undefined ? attachmentKind : props.attachmentKind} onFilterChange={updateFilter} />}
    {group === 'trash' && <TrashSidebar {...props} initialKind={trashKind} onFilterChange={updateFilter} />}
  </>;
}
export default Sidebar;
