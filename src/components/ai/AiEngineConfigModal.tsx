import { useState } from 'react';
import { Check, Plus, RefreshCw, Terminal, Trash2 } from 'lucide-react';
import { Dialog } from '../common/Dialog';
import { useLanguage } from '../common/useLanguage';
import { message } from '../common/models';
import type { AiEngineConfigurePayload, AiEngineInfo } from './aiTypes';

interface Props {
  engines: AiEngineInfo[];
  onConfigure: (payload: AiEngineConfigurePayload) => Promise<AiEngineInfo[]>;
  onRefresh: () => Promise<void>;
  onClose: () => void;
}

interface DraftRow {
  customCommand: string;
  extraArgsText: string;
}

function parseExtraArgs(raw: string): string[] {
  const result: string[] = [];
  let current = '';
  let quote: '"' | "'" | null = null;
  let escaping = false;
  for (const ch of raw.trim()) {
    if (escaping) {
      current += ch;
      escaping = false;
      continue;
    }
    if (ch === '\\' && quote !== "'") {
      escaping = true;
      continue;
    }
    if (quote) {
      if (ch === quote) quote = null;
      else current += ch;
      continue;
    }
    if (ch === '"' || ch === "'") {
      quote = ch;
      continue;
    }
    if (/\s/.test(ch)) {
      if (current) {
        result.push(current);
        current = '';
      }
      continue;
    }
    current += ch;
  }
  if (escaping) current += '\\';
  if (current) result.push(current);
  return result;
}

export function AiEngineConfigModal({ engines, onConfigure, onRefresh, onClose }: Props) {
  const t = useLanguage();
  const [drafts, setDrafts] = useState<Record<string, DraftRow>>(() => {
    const initial: Record<string, DraftRow> = {};
    for (const engine of engines) {
      initial[engine.id] = {
        customCommand: engine.customCommand ?? '',
        extraArgsText: (engine.extraArgs ?? []).join(' '),
      };
    }
    return initial;
  });
  const [newId, setNewId] = useState('');
  const [newName, setNewName] = useState('');
  const [newCommand, setNewCommand] = useState('');
  const [newArgs, setNewArgs] = useState('');
  const [savingId, setSavingId] = useState<string | null>(null);
  const [savedId, setSavedId] = useState<string | null>(null);
  const [refreshing, setRefreshing] = useState(false);
  const [error, setError] = useState('');

  const getDraft = (engine: AiEngineInfo): DraftRow => (
    drafts[engine.id] ?? {
      customCommand: engine.customCommand ?? '',
      extraArgsText: (engine.extraArgs ?? []).join(' '),
    }
  );

  const updateDraft = (id: string, patch: Partial<DraftRow>, engine: AiEngineInfo) => {
    setDrafts(prev => ({
      ...prev,
      [id]: { ...getDraft(engine), ...patch },
    }));
  };

  const handleSaveEngine = async (engine: AiEngineInfo) => {
    const row = getDraft(engine);
    setSavingId(engine.id);
    setError('');
    try {
      await onConfigure({
        id: engine.id,
        name: engine.name,
        customCommand: row.customCommand.trim() || null,
        extraArgs: parseExtraArgs(row.extraArgsText),
      });
      setSavedId(engine.id);
      window.setTimeout(() => setSavedId(curr => (curr === engine.id ? null : curr)), 1600);
    } catch (failure) {
      setError(message(failure));
    } finally {
      setSavingId(null);
    }
  };

  const handleDeleteCustom = async (engine: AiEngineInfo) => {
    if (engine.builtIn) return;
    setSavingId(engine.id);
    setError('');
    try {
      await onConfigure({ id: engine.id, delete: true });
    } catch (failure) {
      setError(message(failure));
    } finally {
      setSavingId(null);
    }
  };

  const handleAddCustom = async () => {
    const cleanName = newName.trim();
    const cleanCmd = newCommand.trim();
    const cleanId = (newId.trim() || cleanName.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, ''));
    if (!cleanId || !cleanName || !cleanCmd) {
      setError(t('请填写引擎名称与可执行命令路径', 'Please provide an engine name and command/binary path'));
      return;
    }
    setSavingId('__new__');
    setError('');
    try {
      const updated = await onConfigure({
        id: cleanId,
        name: cleanName,
        customCommand: cleanCmd,
        extraArgs: parseExtraArgs(newArgs),
      });
      const added = updated.find(e => e.id === cleanId);
      if (added) {
        setDrafts(prev => ({
          ...prev,
          [cleanId]: {
            customCommand: added.customCommand ?? cleanCmd,
            extraArgsText: (added.extraArgs ?? []).join(' '),
          },
        }));
      }
      setNewId('');
      setNewName('');
      setNewCommand('');
      setNewArgs('');
    } catch (failure) {
      setError(message(failure));
    } finally {
      setSavingId(null);
    }
  };

  const handleRefresh = async () => {
    setRefreshing(true);
    setError('');
    try {
      await onRefresh();
    } catch (failure) {
      setError(message(failure));
    } finally {
      setRefreshing(false);
    }
  };

  return (
    <Dialog
      title={t('配置本地 AI CLI 引擎', 'Configure Local AI CLI Engines')}
      onClose={onClose}
      className="ax-ai-modal ax-ai-engine-modal"
      footer={
        <>
          <button type="button" className="ax-button" disabled={refreshing} onClick={() => void handleRefresh()}>
            <RefreshCw size={12.5} className={refreshing ? 'ax-spin' : undefined} />
            <span>{t('重新检测本机 CLI', 'Re-detect CLIs')}</span>
          </button>
          <button type="button" className="ax-button ax-primary" onClick={onClose}>
            {t('完成', 'Done')}
          </button>
        </>
      }
    >
      <div className="ax-ai-engine-modal-body">
        <p className="ax-ai-engine-intro">
          {t(
            'Aexus-Note 自动探测本机已安装的 CLI 引擎（Codex、Claude Code、Antigravity、DeepSeek Harness、Pi、Cline、Kilo Code 等）。可覆盖二进制路径、附加参数，或添加自定义引擎。',
            'Aexus-Note auto-detects locally installed CLI engines (Codex, Claude Code, Antigravity, DeepSeek Harness, Pi, Cline, Kilo Code, etc.). Override binary paths, pass extra args, or register custom CLI engines.',
          )}
        </p>

        {error && <p className="ax-inline-error" role="alert">{error}</p>}

        <div className="ax-ai-engine-list">
          {engines.map(engine => {
            const row = getDraft(engine);
            const busy = savingId === engine.id;
            const justSaved = savedId === engine.id;
            return (
              <div key={engine.id} className="ax-ai-engine-card">
                <div className="ax-ai-engine-card-head">
                  <div className="ax-ai-engine-card-title">
                    <span className={`ax-ai-dot ${engine.available ? 'is-online' : 'is-offline'}`} />
                    <strong>{engine.name}</strong>
                    <code>{engine.command}</code>
                    {!engine.builtIn && <span className="ax-ai-custom-badge">{t('自定义', 'Custom')}</span>}
                  </div>
                  <span className={`ax-ai-status-pill ${engine.available ? 'is-online' : 'is-offline'}`}>
                    {engine.available
                      ? (engine.resolvedPath || t('已检测到', 'Detected'))
                      : t('未检测到 · 可手动配置路径', 'Not found · set path below')}
                  </span>
                </div>
                <p className="ax-ai-engine-desc">{engine.description}</p>
                <div className="ax-ai-engine-inputs">
                  <input
                    className="ax-field"
                    value={row.customCommand}
                    placeholder={t(`覆盖路径 (默认 ${engine.command})`, `Override binary path (default ${engine.command})`)}
                    onChange={(event) => updateDraft(engine.id, { customCommand: event.target.value }, engine)}
                  />
                  <input
                    className="ax-field"
                    value={row.extraArgsText}
                    placeholder={t('附加参数 (空格分隔，如 --model o3)', 'Extra args (space-separated, e.g. --model o3)')}
                    onChange={(event) => updateDraft(engine.id, { extraArgsText: event.target.value }, engine)}
                  />
                  <button
                    type="button"
                    className="ax-button"
                    disabled={busy}
                    onClick={() => void handleSaveEngine(engine)}
                  >
                    {justSaved ? <Check size={12.5} /> : null}
                    <span>{justSaved ? t('已保存', 'Saved') : t('保存', 'Save')}</span>
                  </button>
                  {!engine.builtIn && (
                    <button
                      type="button"
                      className="ax-icon-button ax-destructive"
                      disabled={busy}
                      aria-label={t('删除自定义引擎', 'Delete custom engine')}
                      onClick={() => void handleDeleteCustom(engine)}
                    >
                      <Trash2 size={13.5} />
                    </button>
                  )}
                </div>
              </div>
            );
          })}
        </div>

        <div className="ax-ai-engine-add">
          <div className="ax-ai-engine-add-head">
            <Terminal size={14} />
            <strong>{t('添加自定义 CLI 引擎', 'Add Custom CLI Engine')}</strong>
          </div>
          <div className="ax-ai-engine-add-grid">
            <input
              className="ax-field"
              value={newName}
              placeholder={t('显示名称 (如 Aider / Gemini CLI)', 'Display name (e.g. Aider / Gemini CLI)')}
              onChange={(event) => setNewName(event.target.value)}
            />
            <input
              className="ax-field"
              value={newId}
              placeholder={t('引擎 ID (可选，如 aider)', 'Engine ID (optional, e.g. aider)')}
              onChange={(event) => setNewId(event.target.value)}
            />
            <input
              className="ax-field"
              value={newCommand}
              placeholder={t('可执行命令或绝对路径 (如 /opt/homebrew/bin/aider)', 'Command or absolute binary path')}
              onChange={(event) => setNewCommand(event.target.value)}
            />
            <input
              className="ax-field"
              value={newArgs}
              placeholder={t('附加参数 (可选)', 'Extra CLI args (optional)')}
              onChange={(event) => setNewArgs(event.target.value)}
            />
          </div>
          <div className="ax-ai-engine-add-actions">
            <button
              type="button"
              className="ax-button ax-primary"
              disabled={savingId === '__new__'}
              onClick={() => void handleAddCustom()}
            >
              <Plus size={13} />
              <span>{t('添加到引擎列表', 'Add Engine')}</span>
            </button>
          </div>
        </div>
      </div>
    </Dialog>
  );
}
