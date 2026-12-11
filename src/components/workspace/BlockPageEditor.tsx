import { useDeferredValue, useEffect, useLayoutEffect, useMemo, useRef, useState, useSyncExternalStore } from 'react';
import type { CSSProperties } from 'react';
import { convertFileSrc, invoke } from '@tauri-apps/api/core';
import { save } from '@tauri-apps/plugin-dialog';
import { writeTextFile } from '@tauri-apps/plugin-fs';
import { AlignCenter, AlignLeft, Copy, FilePlus2, FileText, ImagePlus, List, Lock, LockOpen, MoreHorizontal, Pin, Plus, RefreshCw, Smile, Sparkles, Star, Table2, Trash2, Type, X } from 'lucide-react';
import { writeClipboardText } from '../common/clipboard';
import { registerWorkspaceCommand } from '../../store';
import { workspaceRequest as request } from './api';
import { workspaceApi } from './api';
import type { BlockPage, PageBlock, WorkspaceDatabase } from './domain';
import { makeBlock } from './domain';
import { headingList, moveBlockBefore, walkBlocks } from './blockTreeModel';
import { BlockTree } from './BlockTree';
import type { BlockFocusRequest } from './BlockTree';
import type { BlockFocusTarget, BlockTextSelection } from './RichBlockInput';
import { PageBadge, PageBreadcrumbs, PageOutline, SubpageIndex, pageMetrics, usePageRelations } from './PageNavigation';
import type { PageNavigationProps } from './PageNavigation';
import { DeferredHeadingsContext } from './BlockEmbeds';
import type { BlockContext } from './BlockEmbeds';
import { IconButton, MenuRow, Modal, Popover, t } from './ui';
import { useDurableDraft } from './useDurableDraft';
import { retryEntityWrites } from './persistence';
import { consumePageLocation, useNavigationHandoff } from './navigation';
import { assertWorkspaceGeneration, workspaceGeneration } from './lifecycle';

// Shell preferences publish --ax-ui-scale for all desktop zoom commands.
function subscribeToUiScale(notify: () => void) {
  const observer = new MutationObserver(notify);
  observer.observe(document.documentElement, { attributes: true, attributeFilter: ['style'] });
  return () => observer.disconnect();
}
function readUiScale() {
  const value = Number.parseFloat(document.documentElement.style.getPropertyValue('--ax-ui-scale'));
  return Number.isFinite(value) ? value : 1;
}

const covers = ['paper', 'ocean', 'sage', 'dusk', 'sunset', 'sand', 'rose', 'aurora', 'midnight', 'graphite'];
function coverImage(value: string | null | undefined, attachmentsRoot: string | null): CSSProperties | undefined {
  if (!value) return undefined;
  const managedPrefix = 'Attachments/Covers/';
  if (value.startsWith(managedPrefix)) {
    const leaf = value.slice(managedPrefix.length);
    if (!attachmentsRoot || !leaf || leaf.startsWith('.') || leaf === '..' || leaf.includes('/') || leaf.includes('\\') || leaf.includes('\0') || leaf.includes(':')) return undefined;
    const sep = attachmentsRoot.includes('\\') ? '\\' : '/';
    const base = attachmentsRoot.replace(/[\\/]+$/, '');
    const full = `${base}${sep}Covers${sep}${leaf}`;
    return { backgroundImage: `url("${convertFileSrc(full).replaceAll('"', '%22')}")` };
  }
  if (/^#[\da-f]{6}$/i.test(value)) return { backgroundImage: `linear-gradient(135deg, ${value}59, ${value}24)` };
  return undefined;
}
export function BlockPageEditor({ page, pages, databases, navigation, onOpenPage, onOpenNote, onOpenMap, onSaved, onCatalogChange, onDelete, onDuplicate, onConvert, onApplyTemplate, onEmbedDatabase, onNotice, onError }: {
  page: BlockPage; navigation: PageNavigationProps; pages: BlockPage[]; databases: WorkspaceDatabase[]; onOpenPage: (id: string) => void; onOpenNote?: (id: string) => void;
  onOpenMap: (id: string) => void; onSaved: (page: BlockPage) => void; onCatalogChange: () => void;
  onDelete: () => void; onDuplicate: () => void; onConvert: () => void; onError: (error: unknown) => void;
  onApplyTemplate: () => void; onEmbedDatabase: () => void; onNotice: (message: string) => void;
}) {
  const saver = async (value: BlockPage) => { const saved = await workspaceApi.savePage(value); onSaved(saved); return saved; };
  const { draft, change, status, flush } = useDurableDraft(page, saver, onError);
  const [focused, setFocused] = useState<string | null>(null), [focusTarget, setFocusTarget] = useState<BlockFocusTarget | undefined>(undefined), [outlinePinned, setOutlinePinned] = useState(false);
  const focusSeq = useRef(0);
  const focusedRef = useRef<string | null>(null);
  focusedRef.current = focused;
  const activeSelectionRef = useRef<{ blockId: string; from: number; to: number } | null>(null);
  const focusBlock = (id: string | null, target?: BlockFocusRequest) => {
    setFocused(id);
    if (id !== null && target !== undefined) {
      const seq = ++focusSeq.current;
      setFocusTarget(typeof target === 'string' ? { blockId: id, edge: target, seq } : { blockId: id, from: target.from, to: target.to, seq });
    } else {
      setFocusTarget(undefined);
    }
  };
  type HistoryEntry = { blocks: PageBlock[]; focused: string | null; selection?: BlockTextSelection };
  const blockHistory = useRef<{ undo: HistoryEntry[]; redo: HistoryEntry[]; sig: string; time: number }>({ undo: [], redo: [], sig: '', time: 0 });
  useEffect(() => { blockHistory.current = { undo: [], redo: [], sig: '', time: 0 }; activeSelectionRef.current = null; }, [page.id]);
  const [descriptionVisible, setDescriptionVisible] = useState(!!page.properties._description);
  const [propertyOpen, setPropertyOpen] = useState(false), [propertyName, setPropertyName] = useState('');
  const [deleteOpen, setDeleteOpen] = useState(false);
  const uiScale = useSyncExternalStore(subscribeToUiScale, readUiScale, () => 1);
  const [pageScale, setPageScale] = useState<number | null>(null);
  // A manual page adjustment lasts until the shell scale changes or the page closes.
  useLayoutEffect(() => { setPageScale(null); }, [uiScale]);
  const zoom = Math.min(1.4, Math.max(.8, pageScale ?? uiScale));
  const titleRef = useRef<HTMLTextAreaElement>(null), articleRef = useRef<HTMLElement>(null), owner = useRef(workspaceGeneration());
  const retry = async () => { assertWorkspaceGeneration(owner.current); await retryEntityWrites(); assertWorkspaceGeneration(owner.current); await flush(); };
  const [revealBlockId, setRevealBlockId] = useState<string | undefined>(undefined);
  const location = useNavigationHandoff().page;
  useEffect(() => {
    if (!location || location.pageId !== draft.id) return;
    if (!walkBlocks(draft.blocks).some(block => block.id === location.blockId)) {
      onError(t('找不到此页面块。', 'This page block could not be found.')); consumePageLocation(location); return;
    }
    setRevealBlockId(location.blockId); focusBlock(location.blockId, 'start');
    const reveal = () => {
      const element = articleRef.current?.querySelector<HTMLElement>('[data-block-id="' + CSS.escape(location.blockId) + '"]');
      if (!element) return;
      element.scrollIntoView({ block: 'center', behavior: window.matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' });
      element.classList.add('is-anchor-target'); setTimeout(() => element.classList.remove('is-anchor-target'), 1800);
      consumePageLocation(location);
    };
    const frame = requestAnimationFrame(reveal), observer = new MutationObserver(reveal);
    if (articleRef.current) observer.observe(articleRef.current, { subtree: true, childList: true });
    return () => { cancelAnimationFrame(frame); observer.disconnect(); };
  }, [location, draft.id, draft.blocks, onError]);
  const deferredBlocks = useDeferredValue(draft.blocks);
  const allDeferredHeadings = useMemo(() => headingList(deferredBlocks), [deferredBlocks]);
  const headings = useMemo(() => allDeferredHeadings.filter(heading => heading.title.trim()), [allDeferredHeadings]);
  const [activeHeading, setActiveHeading] = useState<string | null>(null);
  const metrics = useMemo(() => pageMetrics(deferredBlocks), [deferredBlocks]);
  const [attachmentsRoot, setAttachmentsRoot] = useState<string | null>(null);
  const [resolvedLegacyCover, setResolvedLegacyCover] = useState<{ key: string; managedRef: string } | null>(null);
  const migratedCovers = useRef(new Set<string>());
  useEffect(() => {
    const resetRoot = () => {
      setAttachmentsRoot(null);
      setResolvedLegacyCover(null);
      migratedCovers.current.clear();
    };
    window.addEventListener('aexus:store-replaced', resetRoot);
    return () => window.removeEventListener('aexus:store-replaced', resetRoot);
  }, []);
  const effectiveCover = draft.coverStyle && resolvedLegacyCover?.key === `${draft.id}\0${draft.coverStyle}`
    ? resolvedLegacyCover.managedRef
    : draft.coverStyle;
  useEffect(() => {
    if (attachmentsRoot || !('__TAURI_INTERNALS__' in window) || !effectiveCover?.startsWith('Attachments/Covers/')) return;
    let active = true;
    const currentOwner = owner.current;
    void request<{ attachmentsPath?: unknown }>('status', {}).then(status => {
      if (active && currentOwner === owner.current && typeof status.attachmentsPath === 'string' && status.attachmentsPath) {
        setAttachmentsRoot(status.attachmentsPath);
      }
    }).catch(() => undefined);
    return () => { active = false; };
  }, [effectiveCover, draft.id, attachmentsRoot]);
  const { children, ancestors } = usePageRelations(draft, navigation.catalog);
  const readOnly = draft.properties.isLocked === '1';
  const readOnlyRef = useRef(readOnly); readOnlyRef.current = readOnly;
  const changeRef = useRef(change); changeRef.current = change;
  useEffect(() => {
    const rawCover = draft.coverStyle;
    if (!('__TAURI_INTERNALS__' in window) || !rawCover || rawCover.startsWith('Attachments/Covers/') || !/^(?:file:\/\/|\/|[a-z]:[\\/])/i.test(rawCover)) return;
    const key = `${draft.id}\0${rawCover}`;
    if (migratedCovers.current.has(key)) return;
    migratedCovers.current.add(key);
    let active = true;
    let settled = false;
    const currentOwner = owner.current;
    const generation = workspaceGeneration();
    void invoke<string | null>('migrate_legacy_page_cover', { pageId: draft.id }).then(managedRef => {
      settled = true;
      if (!active || currentOwner !== owner.current || generation !== workspaceGeneration()) return;
      if (typeof managedRef === 'string' && managedRef) {
        setResolvedLegacyCover({ key, managedRef });
        if (!readOnlyRef.current) {
          changeRef.current(value => value.coverStyle === rawCover ? { ...value, coverStyle: managedRef } : value);
        }
      }
    }).catch(() => { settled = true; });
    return () => { active = false; if (!settled) migratedCovers.current.delete(key); };
  }, [draft.coverStyle, draft.id]);
  useEffect(() => {
    const rawCover = draft.coverStyle;
    if (readOnly || !rawCover || rawCover.startsWith('Attachments/Covers/')) return;
    if (resolvedLegacyCover?.key === `${draft.id}\0${rawCover}`) {
      change(value => value.coverStyle === rawCover ? { ...value, coverStyle: resolvedLegacyCover.managedRef } : value);
    }
  }, [readOnly, draft.coverStyle, draft.id, resolvedLegacyCover, change]);
  const jump = (id: string) => {
    setActiveHeading(id);
    document.getElementById('ax-block-' + id)?.scrollIntoView({ block: 'center', behavior: window.matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' });
  };
  useLayoutEffect(() => {
    const title = titleRef.current;
    if (!title) return;
    const fit = () => { title.style.height = 'auto'; title.style.height = title.scrollHeight + 'px'; };
    fit();
    let width = title.clientWidth;
    const observer = new ResizeObserver(() => {
      if (title.clientWidth && width !== title.clientWidth) { width = title.clientWidth; fit(); }
    });
    observer.observe(title);
    return () => observer.disconnect();
  }, [draft.title, zoom, draft.properties._smallText, draft.properties._fontStyle]);
  const centered = draft.properties.layoutAlign === 'centered' && !draft.isFullWidth;
  const small = draft.properties._smallText === 'true', font = draft.properties._fontStyle ?? 'default';
  const updateProperties = (patch: Record<string, string | undefined>) => change(value => {
    const properties = { ...value.properties };
    for (const [key, value] of Object.entries(patch)) { if (value === undefined) delete properties[key]; else properties[key] = value; }
    return { ...value, properties };
  });
  const structureSig = (items: PageBlock[]): string => items.map(item =>
    `${item.id}:${item.type}:${item.indentLevel}:${item.isChecked ? 1 : 0}:${item.codeLanguage ?? ''}[${structureSig(item.children)}](${item.columns.map(col => structureSig(col.blocks)).join(',')})`
  ).join('|');
  const currentSelectionFor = (blockId: string | null): BlockTextSelection | undefined => {
    const active = activeSelectionRef.current;
    return blockId && active?.blockId === blockId ? { from: active.from, to: active.to } : undefined;
  };
  const setBlocks = (blocks: PageBlock[], beforeSelection?: BlockTextSelection, beforeBlockId?: string, textOnly = false) => {
    if (readOnly) return;
    const entryBlockId = beforeBlockId ?? focusedRef.current;
    const entrySelection = beforeSelection ?? currentSelectionFor(entryBlockId);
    change(value => {
      if (value.properties.isLocked === '1') return value;
      const journal = blockHistory.current, now = Date.now();
      if (textOnly) {
        const groupKey = 'text:' + (entryBlockId ?? '');
        if (journal.sig !== groupKey || now - journal.time > 700) {
          journal.undo.push({ blocks: value.blocks, focused: entryBlockId, selection: entrySelection });
          if (journal.undo.length > 60) journal.undo.shift();
        }
        journal.redo = [];
        journal.sig = groupKey;
        journal.time = now;
        return { ...value, blocks };
      }
      const prevSig = structureSig(value.blocks), nextSig = structureSig(blocks);
      const isTextOnly = prevSig === nextSig;
      if (!isTextOnly || journal.sig !== nextSig || now - journal.time > 700) {
        journal.undo.push({ blocks: value.blocks, focused: entryBlockId, selection: entrySelection });
        if (journal.undo.length > 60) journal.undo.shift();
      }
      journal.redo = [];
      journal.sig = isTextOnly ? nextSig : '';
      journal.time = now;
      return { ...value, blocks };
    });
  };
  const stepBlockHistory = (direction: 'undo' | 'redo'): boolean => {
    if (readOnly) return false;
    const journal = blockHistory.current;
    const source = direction === 'undo' ? journal.undo : journal.redo;
    const target = direction === 'undo' ? journal.redo : journal.undo;
    const entry = source.pop();
    if (!entry) return false;
    const currentFocused = focusedRef.current;
    const currentSelection = currentSelectionFor(currentFocused);
    change(value => {
      target.push({ blocks: value.blocks, focused: currentFocused, selection: currentSelection });
      journal.sig = '';
      return { ...value, blocks: entry.blocks };
    });
    focusBlock(entry.focused, entry.selection ?? 'end');
    return true;
  };
  const stepHistoryRef = useRef(stepBlockHistory);
  stepHistoryRef.current = stepBlockHistory;
  useEffect(() => {
    const isPageBodyFocused = () => {
      const active = document.activeElement;
      if (!(active instanceof HTMLElement) || !articleRef.current?.contains(active)) return false;
      if (active instanceof HTMLTextAreaElement && active.closest('.ax-code-block')) return true;
      return !(active instanceof HTMLInputElement || active instanceof HTMLTextAreaElement);
    };
    const offUndo = registerWorkspaceCommand('edit.undo', () => stepHistoryRef.current('undo'), { priority: 40, when: isPageBodyFocused });
    const offRedo = registerWorkspaceCommand('edit.redo', () => stepHistoryRef.current('redo'), { priority: 40, when: isPageBodyFocused });
    return () => { offUndo(); offRedo(); };
  }, []);
  const context: BlockContext = { pageId: draft.id, pages, databases, allBlocks: draft.blocks, revealBlockId, onOpenPage, onOpenNote, onOpenMap, onError, onCatalogChange };
  const imageStyle = coverImage(effectiveCover, attachmentsRoot);
  const coverKey = draft.coverStyle?.replace(/^blue$/, 'ocean').replace(/^green$/, 'sage').replace(/^purple$/, 'dusk').replace(/^orange$/, 'sunset')
    .replace(/^(amber|yellow)$/, 'sand').replace(/^pink$/, 'rose').replace(/^teal$/, 'aurora').replace(/^gray$/, 'graphite') || 'paper';
  const hasIcon = !!draft.icon && !['doc', 'doc.text', 'doc.richtext', 'note.text'].includes(draft.icon);
  const propertyEntries = Object.entries(draft.properties).filter(([key]) => !key.startsWith('_') && key !== 'layoutAlign' && key !== 'isLocked');
  const markdown = async () => {
    await flush(); assertWorkspaceGeneration(owner.current);
    return (await request<{ content: string }>('pages.export', { id: draft.id })).content;
  };
  const exportMarkdown = async () => {
    const content = await markdown();
    const name = (draft.title || 'Untitled').replace(/[\\/:*?"<>|]/g, '_') + '.md';
    if ('__TAURI_INTERNALS__' in window) {
      const path = await save({ defaultPath: name, filters: [{ name: 'Markdown', extensions: ['md'] }] });
      assertWorkspaceGeneration(owner.current);
      if (path) await writeTextFile(path, content);
    } else {
      const url = URL.createObjectURL(new Blob([content], { type: 'text/markdown;charset=utf-8' }));
      const anchor = document.createElement('a'); anchor.href = url; anchor.download = name; anchor.click(); URL.revokeObjectURL(url);
    }
  };
  const copyMarkdown = async () => {
    await writeClipboardText(await markdown());
    onNotice(t('已复制 Markdown 到剪贴板', 'Copied Markdown to clipboard'));
  };
  const linkedNoteId = draft.linkedNoteId;
  const chooseImage = async () => {
    if (!('__TAURI_INTERNALS__' in window)) return;
    const managedRef = await invoke<string | null>('pick_page_cover');
    assertWorkspaceGeneration(owner.current);
    if (typeof managedRef === 'string' && managedRef && !readOnly) change(value => ({ ...value, coverStyle: managedRef }));
  };
  const coverPicker = <Popover label={<><ImagePlus size={13} />{draft.coverStyle ? t('更换封面', 'Change Cover') : t('添加封面', 'Add Cover')}</>} title={t('页面封面', 'Page Cover')} width={300}>
    <div className="ax-cover-picker">{covers.map(key => <button key={key} className="ax-cover-preset" data-cover={key}
      onClick={() => change(value => ({ ...value, coverStyle: key }))}>{key[0].toUpperCase() + key.slice(1)}</button>)}
      <button className="ax-text-button" onClick={() => void chooseImage().catch(onError)}><ImagePlus size={13} />{t('选择图片…', 'Choose Image…')}</button>
      {draft.coverStyle && <button className="ax-text-button is-danger" onClick={() => change(value => ({ ...value, coverStyle: null }))}>{t('移除封面', 'Remove Cover')}</button>}</div>
  </Popover>;
  const iconPicker = <Popover label={hasIcon ? <PageBadge icon={draft.icon} size={draft.coverStyle ? 68 : 56} /> : <><Smile size={13} />{t('添加图标', 'Add Icon')}</>}
    className={hasIcon ? 'ax-page-hero-icon' : ''} title={t('页面图标', 'Page Icon')} width={250}>
    <div className="ax-control-popover"><input value={draft.icon} aria-label={t('页面图标', 'Page icon')} placeholder={t('输入图标或表情', 'Enter an icon or emoji')}
      onChange={event => change(value => ({ ...value, icon: event.target.value }))} />
      <div className="ax-icon-presets">{['📄', '📚', '📝', '🎯', '💡', '🗂️', '🌱', '🚀', '⭐', '📐', '🔬', '🎨'].map(icon => <button key={icon} onClick={() => change(value => ({ ...value, icon }))}>{icon}</button>)}</div>
      <button className="ax-text-button" onClick={() => change(value => ({ ...value, icon: '' }))}>{t('移除图标', 'Remove Icon')}</button></div>
  </Popover>;
  return <article ref={articleRef} className={`ax-block-page ${readOnly ? 'is-read-only' : ''} ${centered ? 'is-centered' : 'is-full-width'} ${small ? 'is-small-text' : ''} ${outlinePinned && headings.length ? 'outline-pinned' : ''} font-${font}`}
    style={{ '--page-zoom': zoom } as CSSProperties}
    onKeyDownCapture={event => {
      if (readOnly || event.nativeEvent.isComposing || event.keyCode === 229) return;
      if ((event.metaKey || event.ctrlKey) && !event.altKey && event.key.toLowerCase() === 'z') {
        const target = event.target as HTMLElement | null;
        if (target?.classList.contains('ax-page-title') || target?.classList.contains('ax-page-description')) return;
        if (stepBlockHistory(event.shiftKey ? 'redo' : 'undo')) {
          event.preventDefault();
          event.stopPropagation();
        }
      }
    }}>
    <header className="ax-page-actionbar">
      <PageBreadcrumbs page={draft} ancestors={ancestors} onNavigate={navigation.onNavigate} onOpenNote={navigation.onOpenNote} onError={onError} />
      <div className="ax-page-actions">
      {status === 'error' && <button className="ax-text-button is-danger" onClick={() => void retry().catch(onError)}>{t('保存失败，重试', 'Save failed. Retry')}</button>}
      {metrics.words > 0 && <span className="ax-page-count">{metrics.words} {t('词', metrics.words === 1 ? 'word' : 'words')}</span>}
      <IconButton icon={readOnly ? Lock : LockOpen} active={readOnly}
        label={readOnly ? t('解锁页面以编辑', 'Unlock page to edit') : t('锁定页面（防止误改）', 'Lock page (read-only)')}
        onClick={() => { setFocused(null); updateProperties({ isLocked: readOnly ? '0' : '1' }); void flush().catch(onError); }} />
      <IconButton icon={Star} active={draft.isFavorite} label={draft.isFavorite ? t('取消收藏', 'Remove from Favorites') : t('收藏此页面', 'Add to Favorites')}
        onClick={() => change(value => ({ ...value, isFavorite: !value.isFavorite }))} />
      <Popover label={<MoreHorizontal size={16} />} title={t('页面选项', 'Page Options')} align="end" width={260}>{close => <>
        <div className="ax-control-popover"><div className="ax-font-options">{[['default', t('默认', 'Default')], ['serif', t('衬线', 'Serif')], ['mono', t('等宽', 'Mono')]].map(([value, label]) =>
          <button key={value} className={font === value ? 'is-selected' : ''} onClick={() => updateProperties({ _fontStyle: value === 'default' ? undefined : value })}><Type size={18} />{label}</button>)}</div>
          <label className="ax-check-line"><input type="checkbox" checked={small} onChange={event => updateProperties({ _smallText: event.target.checked ? 'true' : undefined })} />{t('小字号', 'Small text')}</label>
          <label className="ax-check-line"><input type="checkbox" checked={draft.isFullWidth} onChange={event => change(value => ({ ...value, isFullWidth: event.target.checked }))} />{t('全宽页面', 'Full width')}</label>
          <label className="ax-control-line">{t('缩放', 'Zoom')}<input type="range" min=".8" max="1.4" step=".05" value={zoom} onChange={event => setPageScale(Number(event.target.value))} /><span>{Math.round(zoom * 100)}%</span></label></div>
        <MenuRow icon={centered ? AlignLeft : AlignCenter} onClick={() => { updateProperties({ layoutAlign: centered ? 'full' : 'centered' }); change(value => ({ ...value, isFullWidth: false })); close(); }}>{centered ? t('左对齐', 'Align Left') : t('居中排版', 'Center Layout')}</MenuRow>
        <MenuRow icon={Pin} selected={outlinePinned} disabled={!headings.length} onClick={() => { setOutlinePinned(value => !value); close(); }}>{t('固定展开大纲', 'Pin Outline Open')}</MenuRow>
        {linkedNoteId && onOpenNote && <MenuRow icon={FileText} onClick={() => { void flush().then(() => onOpenNote(linkedNoteId)).catch(onError); close(); }}>{t('打开关联笔记', 'Open Linked Note')}</MenuRow>}
        <MenuRow icon={RefreshCw} onClick={() => { void flush().then(onConvert).catch(onError); close(); }}>{linkedNoteId
          ? t('重新同步内容至关联笔记', 'Re-sync Content to Linked Note') : t('转为传统笔记', 'Convert to Note')}</MenuRow>
        <MenuRow icon={Sparkles} disabled={readOnly} onClick={() => { onApplyTemplate(); close(); }}>{t('从模板库套用…', 'Apply Template…')}</MenuRow>
        <div className="ax-menu-divider" />
        <MenuRow icon={FileText} onClick={() => { void exportMarkdown().catch(onError); close(); }}>{t('导出 Markdown', 'Export Markdown')}</MenuRow>
        <MenuRow icon={Copy} onClick={() => { void copyMarkdown().catch(onError); close(); }}>{t('复制 Markdown 到剪贴板', 'Copy Markdown to Clipboard')}</MenuRow>
        <div className="ax-menu-divider" />
        <MenuRow icon={Table2} disabled={readOnly} onClick={() => { onEmbedDatabase(); close(); }}>{t('嵌入新建 6 视图数据库', 'Embed New 6-View Database')}</MenuRow>
        <MenuRow icon={FilePlus2} disabled={readOnly || navigation.creating} onClick={() => { navigation.onCreateChild(); close(); }}>{t('新建子页面', 'New Subpage')}</MenuRow>
        <MenuRow icon={Copy} onClick={() => { void flush().then(onDuplicate).catch(onError); close(); }}>{t('复制页面及子页', 'Duplicate with Subpages')}</MenuRow>
        <MenuRow icon={Star} selected={draft.isTemplate} onClick={() => { change(value => ({ ...value, isTemplate: !value.isTemplate })); close(); }}>{t('保存为模板', 'Save as Template')}</MenuRow>
        <div className="ax-menu-divider" /><MenuRow icon={Trash2} danger onClick={() => { setDeleteOpen(true); close(); }}>{t('删除页面', 'Delete Page')}</MenuRow>
      </>}</Popover>
      </div>
    </header>
    <div className="ax-page-scroll">
      {draft.coverStyle && <div className="ax-page-cover" data-cover={coverKey} style={imageStyle}>{!readOnly && <div>{coverPicker}</div>}</div>}
      <div className={`ax-page-document ${draft.coverStyle ? 'has-cover' : ''} ${hasIcon ? 'has-icon' : ''}`}>
        <header className="ax-page-hero">{hasIcon && (readOnly ? <div className="ax-page-hero-icon"><PageBadge icon={draft.icon} size={draft.coverStyle ? 68 : 56} /></div> : iconPicker)}
          {!readOnly && <div className="ax-page-hover-actions">{!hasIcon && iconPicker}{!draft.coverStyle && coverPicker}
          <Popover className="ax-add-page-property" title={t('页面属性', 'Page Properties')} label={<><Plus size={11} />{t('添加属性', 'Add Property')}</>} width={260}>
            {close => <form className="ax-control-popover" onSubmit={event => { event.preventDefault(); const name = propertyName.trim(); if (!name || name.startsWith('_') || name === 'isLocked' || name === 'layoutAlign') return;
              updateProperties({ [name]: draft.properties[name] ?? '' }); setPropertyName(''); setPropertyOpen(true); close(); }}>
              <input value={propertyName} placeholder={t('属性名称', 'Property name')} aria-label={t('属性名称', 'Property name')} onChange={event => setPropertyName(event.target.value)} />
              <button className="ax-primary-button">{t('添加', 'Add')}</button></form>}
          </Popover>
            {!descriptionVisible && <button onClick={() => setDescriptionVisible(true)}><List size={13} />{t('添加说明', 'Add Description')}</button>}</div>}
          <textarea readOnly={readOnly} ref={titleRef} className="ax-page-title" onFocus={() => focusBlock(null)} rows={1} value={draft.title} aria-label={t('页面标题', 'Page title')} placeholder={t('新页面', 'New Page')}
            onChange={event => { const raw = event.target.value; const next = (event.nativeEvent as InputEvent)?.isComposing ? raw : raw.replace(/\n/g, ''); change(value => ({ ...value, title: next })); event.currentTarget.style.height = 'auto'; event.currentTarget.style.height = event.currentTarget.scrollHeight + 'px'; }}
            onKeyDown={event => { if (readOnly || event.nativeEvent.isComposing || event.key !== 'Enter') return; event.preventDefault();
              const first = draft.blocks[0] ?? makeBlock(); if (!draft.blocks.length) setBlocks([first]); focusBlock(first.id, 'start'); }} />
          {descriptionVisible && <textarea className="ax-page-description" readOnly={readOnly} rows={1} value={draft.properties._description ?? ''} placeholder={t('添加页面说明…', 'Add a description…')}
            aria-label={t('页面说明', 'Page description')} onChange={event => updateProperties({ _description: event.target.value })} />}
          {(propertyEntries.length > 0 || propertyOpen) && <div className="ax-page-properties">{propertyEntries.map(([key, value]) => <div key={key}><span>{key}</span>
            <input readOnly={readOnly} value={value} placeholder={t('空', 'Empty')} aria-label={key} onChange={event => updateProperties({ [key]: event.target.value })} />
            {!readOnly && <IconButton icon={X} label={t('移除属性', 'Remove property')} onClick={() => updateProperties({ [key]: undefined })} />}</div>)}</div>}
          <SubpageIndex entries={children} readOnly={readOnly} onCreateChild={navigation.onCreateChild}
            creating={navigation.creating} onNavigate={navigation.onNavigate} onOpenNote={navigation.onOpenNote} />
        </header>
        <DeferredHeadingsContext.Provider value={allDeferredHeadings}>
        <BlockTree readOnly={readOnly} blocks={draft.blocks} onChange={setBlocks} context={context} focusedId={focused} focusTarget={focusTarget}
          onSelectionChange={(blockId, sel) => { activeSelectionRef.current = { blockId, ...sel }; }}
          onFocus={(id, target) => { focusBlock(id, target); if (headings.some(heading => heading.id === id)) setActiveHeading(id); }}
          onMove={(id, targetId) => setBlocks(moveBlockBefore(draft.blocks, id, targetId))} />
        </DeferredHeadingsContext.Provider>
        {!readOnly && <div className="ax-page-bottom-insert" aria-hidden="true" onMouseDown={event => {
          event.preventDefault();
          const last = draft.blocks[draft.blocks.length - 1];
          if (last && last.type === 'paragraph' && !last.text.trim()) {
            focusBlock(last.id, 'end');
            articleRef.current?.querySelector<HTMLElement>(`[data-block-input="${CSS.escape(last.id)}"]`)?.focus();
            return;
          }
          const block = makeBlock();
          setBlocks([...draft.blocks, block]);
          focusBlock(block.id, 'start');
        }} />}
        <footer className="ax-page-stats"><span>{metrics.blocks} {t('个块', 'blocks')}</span><span>{new Date(draft.updatedAt * 1000).toLocaleString()}</span></footer>
      </div>
    </div>
    <PageOutline headings={headings} activeId={activeHeading} metrics={metrics} hasCover={!!draft.coverStyle}
      pinned={outlinePinned} onPin={() => setOutlinePinned(value => !value)} onJump={jump} />
    {deleteOpen && <Modal title={t('删除页面？', 'Delete Page?')} onClose={() => setDeleteOpen(false)} footer={<>
      <button className="ax-secondary-button" onClick={() => setDeleteOpen(false)}>{t('取消', 'Cancel')}</button>
      <button className="ax-danger-button" onClick={() => { void flush().then(() => { setDeleteOpen(false); onDelete(); }).catch(onError); }}>{t('移到废纸篓', 'Move to Trash')}</button></>}>
      <p>{draft.title || t('无标题', 'Untitled')}</p></Modal>}
  </article>;
}
