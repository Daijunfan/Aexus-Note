import { useCallback, useEffect, useRef, useState } from 'react';
import type { KeyboardEvent } from 'react';
import { createPortal } from 'react-dom';
import { ChevronDown, Plus, Trash2, X } from 'lucide-react';
import { request } from '../../api';
import type { SidebarFolder, SidebarSmartFolder } from './model';
import { anchorAt, SidebarMenu, useSidebarLabels } from './ui';
import type { MenuAnchor, SidebarMenuItem } from './ui';

type Rule = Record<string, unknown>;
const ruleNames = ['tag', 'createdWithinDays', 'editedWithinDays', 'checklist', 'hasAttachments', 'inFolder', 'isPinned', 'isLocked', 'isQuickNote', 'hasLinks', 'textContains'] as const;
type RuleName = typeof ruleNames[number];
const booleanRules = new Set<string>(['isPinned', 'isLocked', 'isQuickNote', 'hasLinks']);
function makeRule(name: string, value: unknown): Rule { return { [name]: { _0: value } }; }
function ruleValue(rule: Rule): unknown {
  const payload = Object.values(rule)[0];
  return payload !== null && typeof payload === 'object' && '_0' in payload ? (payload as { _0: unknown })._0 : undefined;
}
function initialValue(name: RuleName): unknown {
  if (booleanRules.has(name)) return true;
  if (name === 'createdWithinDays' || name === 'editedWithinDays') return 7;
  if (name === 'checklist') return 'any';
  if (name === 'hasAttachments') return null;
  return '';
}
interface Props {
  folder?: SidebarSmartFolder;
  initialTag?: string;
  onClose: () => void;
  onSave: (value: { id?: string; name: string; matchMode: 'all' | 'any'; rules: Rule[] }) => Promise<void>;
}
export function SmartFolderEditor({ folder, initialTag, onClose, onSave }: Props) {
  const l = useSidebarLabels();
  const [name, setName] = useState(folder?.name ?? '');
  const [matchMode, setMatchMode] = useState<'all' | 'any'>(folder?.matchMode ?? 'all');
  const [rules, setRules] = useState<Rule[]>(folder?.rules ?? (initialTag ? [makeRule('tag', initialTag)] : [makeRule('tag', '')]));
  const [folders, setFolders] = useState<SidebarFolder[]>([]);
  const [menu, setMenu] = useState<{ anchor: MenuAnchor; items: SidebarMenuItem[]; width?: number } | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const formRef = useRef<HTMLFormElement>(null);
  const nameRef = useRef<HTMLInputElement>(null);
  const closeMenu = useCallback(() => setMenu(null), []);
  const labels: Record<RuleName, string> = {
    tag: l('标签', 'Tag'), createdWithinDays: l('创建于最近', 'Created within days'), editedWithinDays: l('编辑于最近', 'Edited within days'),
    checklist: l('核对清单', 'Checklist'), hasAttachments: l('包含附件', 'Has Attachments'), inFolder: l('位于文件夹', 'In Folder'),
    isPinned: l('已置顶', 'Pinned'), isLocked: l('已锁定', 'Locked'), isQuickNote: l('快速笔记', 'Quick Note'), hasLinks: l('包含链接', 'Has Links'), textContains: l('正文包含', 'Text Contains'),
  };
  useEffect(() => {
    let active = true;
    const before = document.activeElement instanceof HTMLElement ? document.activeElement : null;
    nameRef.current?.focus();
    void request<SidebarFolder[]>('folder.list').then(value => { if (active) setFolders(value); }).catch(reason => { if (active) setError(reason instanceof Error ? reason.message : String(reason)); });
    return () => { active = false; if (before?.isConnected) before.focus({ preventScroll: true }); };
  }, []);
  const update = (index: number, rule: Rule) => setRules(previous => previous.map((value, current) => current === index ? rule : value));
  const keyboard = (event: KeyboardEvent<HTMLFormElement>) => {
    if (event.nativeEvent.isComposing || event.keyCode === 229) {
      if (event.key === 'Enter') event.preventDefault();
      return;
    }
    if (event.key === 'Escape' && !busy && !menu) { event.preventDefault(); onClose(); }
    if (event.key !== 'Tab') return;
    const controls = Array.from(formRef.current?.querySelectorAll<HTMLElement>('input:not(:disabled), button:not(:disabled)') ?? []);
    if (!controls.length) return;
    const first = controls[0], last = controls[controls.length - 1];
    const inside = document.activeElement instanceof HTMLElement && controls.includes(document.activeElement);
    if (!inside) { event.preventDefault(); (event.shiftKey ? last : first)?.focus(); }
    else if (event.shiftKey && document.activeElement === first) { event.preventDefault(); last?.focus(); }
    else if (!event.shiftKey && document.activeElement === last) { event.preventDefault(); first?.focus(); }
  };
  const invalid = !name.trim() || rules.length === 0 || rules.some(rule => {
    const kind = Object.keys(rule)[0];
    const value = ruleValue(rule);
    if (kind === 'createdWithinDays' || kind === 'editedWithinDays') return typeof value !== 'number' || !Number.isFinite(value) || value < 1 || !Number.isInteger(value);
    return ['tag', 'inFolder', 'textContains'].includes(kind) && (typeof value !== 'string' || !value.trim());
  });
  const title = folder ? l('编辑智能文件夹', 'Edit Smart Folder') : l('新建智能文件夹', 'New Smart Folder');
  return createPortal(<div className="ax-sidebar-dialog-backdrop">
    <form ref={formRef} className="ax-sidebar-dialog ax-smart-folder-dialog" role="dialog" aria-modal="true" data-workspace-focus="dialog" aria-label={title} onKeyDown={keyboard}
      onSubmit={event => { event.preventDefault(); if (busy || invalid) return; setBusy(true); setError(null);
        void onSave({ id: folder?.id, name: name.trim(), matchMode, rules }).then(onClose).catch(reason => { setError(reason instanceof Error ? reason.message : String(reason)); setBusy(false); }); }}>
      <header><h2>{title}</h2><button type="button" className="ax-sidebar-icon-button" aria-label={l('关闭', 'Close')} disabled={busy} onClick={onClose}><X size={15} /></button></header>
      <label className="ax-smart-name">{l('名称', 'Name')}<input ref={nameRef} value={name} onChange={event => setName(event.currentTarget.value)} placeholder={l('智能文件夹名称', 'Smart Folder Name')} disabled={busy} /></label>
      <div className="ax-smart-match"><span>{l('匹配以下', 'Match')}</span><div role="group" aria-label={l('匹配规则', 'Match rules')}><button type="button" disabled={busy} className={matchMode === 'all' ? 'is-active' : ''} onClick={() => setMatchMode('all')}>{l('全部条件', 'All Rules')}</button><button type="button" disabled={busy} className={matchMode === 'any' ? 'is-active' : ''} onClick={() => setMatchMode('any')}>{l('任一条件', 'Any Rule')}</button></div></div>
      <div className="ax-smart-rules">{rules.map((rule, index) => {
        const kind = Object.keys(rule)[0];
        const value = ruleValue(rule);
        const setValue = (next: unknown) => update(index, makeRule(kind, next));
        let options: { label: string; value: unknown }[] | null = null;
        if (booleanRules.has(kind)) options = [{ label: l('是', 'Yes'), value: true }, { label: l('否', 'No'), value: false }];
        else if (kind === 'checklist') options = [{ label: l('包含清单', 'Any Checklist'), value: 'any' }, { label: l('有未完成项', 'Has Unchecked'), value: 'hasUnchecked' }, { label: l('全部完成', 'All Checked'), value: 'allChecked' }];
        else if (kind === 'hasAttachments') options = [{ label: l('任何附件', 'Any Attachment'), value: null }, { label: l('图像', 'Images'), value: 'image' }, { label: 'PDF', value: 'pdf' }, { label: l('录音', 'Audio'), value: 'audio' }, { label: l('手绘', 'Sketches'), value: 'sketch' }, { label: l('文件', 'Files'), value: 'file' }];
        else if (kind === 'inFolder') options = folders.map(item => ({ label: item.name, value: item.id }));
        return <div className="ax-smart-rule" key={index}>
          <button type="button" className="ax-smart-select" disabled={busy} onClick={event => { const el = event.currentTarget; setMenu({ anchor: anchorAt(el), width: Math.max(200, Math.round(el.getBoundingClientRect().width)), items: ruleNames.map(key => ({ label: labels[key], selected: kind === key, onSelect: () => update(index, makeRule(key, initialValue(key))) })) }); }}>{labels[kind as RuleName] ?? kind}<ChevronDown size={12} /></button>
          {options ? <button type="button" className="ax-smart-select ax-smart-value" disabled={busy || options.length === 0} onClick={event => { const el = event.currentTarget; setMenu({ anchor: anchorAt(el), width: Math.max(220, Math.round(el.getBoundingClientRect().width)), items: options!.map(option => ({ label: option.label, selected: value === option.value, onSelect: () => setValue(option.value) })) }); }}>{options.length === 0 ? l('暂无文件夹', 'No folders') : (options.find(option => option.value === value)?.label ?? l('选择…', 'Choose…'))}<ChevronDown size={12} /></button>
            : <input type={kind === 'createdWithinDays' || kind === 'editedWithinDays' ? 'number' : 'text'} min={1} step={1} aria-label={labels[kind as RuleName] ?? kind} value={typeof value === 'string' || typeof value === 'number' ? value : ''} disabled={busy}
              onChange={event => {
                const raw = event.currentTarget.value;
                if (kind === 'createdWithinDays' || kind === 'editedWithinDays') {
                  if (raw === '') setValue('');
                  else if (Number.isFinite(Number(raw))) setValue(Math.max(1, Math.trunc(Number(raw))));
                } else {
                  setValue(raw);
                }
              }}
              onBlur={() => {
                if ((kind === 'createdWithinDays' || kind === 'editedWithinDays') && (value === '' || !Number.isFinite(Number(value)) || Number(value) < 1)) {
                  setValue(7);
                }
              }} />}
          <button type="button" className="ax-sidebar-icon-button" disabled={busy} aria-label={l('删除条件', 'Delete Rule')} onClick={() => setRules(previous => previous.filter((_, current) => current !== index))}><Trash2 size={14} /></button>
        </div>;
      })}</div>
      <button type="button" className="ax-smart-add" disabled={busy} onClick={() => setRules(previous => [...previous, makeRule('tag', '')])}><Plus size={13} />{l('添加条件', 'Add Rule')}</button>
      {error && <p className="ax-sidebar-error" role="alert">{error}</p>}
      <footer><button type="button" disabled={busy} onClick={onClose}>{l('取消', 'Cancel')}</button><button type="submit" className="is-primary" disabled={busy || invalid}>{l('保存', 'Save')}</button></footer>
    </form>
    {menu && <SidebarMenu anchor={menu.anchor} items={menu.items} width={menu.width} onClose={closeMenu} />}
  </div>, document.body);
}
