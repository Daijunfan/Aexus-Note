import { useEffect } from 'react';
import { isTauri } from '@tauri-apps/api/core';
import { printNote } from '../../api/note-output';
import { isTextEditingTarget, registerWorkspaceCommand, useWorkspaceStore, withWorkspaceWriteBarrier } from '../../store';
import { flushWorkspaceChanges } from '../../store/transitions';
import type { PadController } from './PadController';
import { isPrivateNote } from './types';

const engineCommands: Readonly<Record<string, string>> = {
  'edit.undo': 'undo', 'edit.redo': 'redo', 'edit.selectAll': 'selectAll', 'edit.find': 'find',
  'format.bold': 'bold', 'format.italic': 'italic', 'format.underline': 'underline',
  'format.insertLink': 'editLink',
  'view.zoomIn': 'zoomIn', 'view.zoomOut': 'zoomOut', 'view.actualSize': 'resetZoom',
};

export function usePadCommands(controller: PadController, active: boolean, onCreate: () => void, onToggleSplit: () => Promise<boolean>): void {
  useEffect(() => {
    const ownsFrame = () => {
      const state = useWorkspaceStore.getState();
      if (!active || !controller.options.isActive || state.section !== 'pad' || state.isComposing || !controller.getSnapshot().visualReady || controller.getSnapshot().loading || Boolean(controller.getSnapshot().error)) return false;
      const focused = document.activeElement;
      return focused instanceof HTMLIFrameElement && focused.classList.contains('pad-drawio-frame')
        || state.focusContext === 'canvas' && !isTextEditingTarget(focused);
    };
    const releases = Object.entries(engineCommands).map(([id, command]) =>
      registerWorkspaceCommand(id, async () => (await controller.run('performCommand', [command])) !== false, { priority: 80, when: ownsFrame }));
    releases.push(registerWorkspaceCommand('edit.link', async () =>
      (await controller.run('performCommand', ['editLink'])) !== false, {
      priority: 80, when: () => ownsFrame() && controller.getSnapshot().selection.selectionCount > 0,
    }));
    releases.push(registerWorkspaceCommand('file.delete', async () => {
      if (useWorkspaceStore.getState().focusContext !== 'canvas' || !controller.getSnapshot().selection.selectionCount) return false;
      return (await controller.run('performCommand', ['delete'])) !== false;
    }, { priority: 80, when: ownsFrame }));
    releases.push(registerWorkspaceCommand('file.save', async () => { await flushWorkspaceChanges(); return true; }, {
      priority: 80, when: () => active && useWorkspaceStore.getState().section === 'pad' && !useWorkspaceStore.getState().isComposing,
    }));
    releases.push(registerWorkspaceCommand('file.new', () => { onCreate(); return true; }, {
      priority: 70, when: () => active && useWorkspaceStore.getState().section === 'pad' && !useWorkspaceStore.getState().isComposing,
    }));
    releases.push(registerWorkspaceCommand('view.inspector', onToggleSplit, {
      priority: 70, when: () => active && useWorkspaceStore.getState().section === 'pad'
        && !document.querySelector('[role="dialog"][aria-modal="true"]:not(.ax-search-dialog, .ax-shortcut-dialog)'),
    }));
    releases.push(registerWorkspaceCommand('file.print', async () => {
      const snapshot = controller.getSnapshot();
      const note = snapshot.noteId ? controller.notes.get(snapshot.noteId) : undefined;
      if (document.activeElement?.closest('.pad-split-pane') && note && !snapshot.noteDetached
        && !note.isDeleted && !isPrivateNote(note)) {
        await withWorkspaceWriteBarrier(() => printNote(note.id));
        return true;
      }
      return (await controller.run('performCommand', ['exportPdf'])) !== false;
    }, { priority: 70, when: () => isTauri() && active && useWorkspaceStore.getState().section === 'pad'
      && controller.getSnapshot().visualReady && !document.querySelector('[role="dialog"][aria-modal="true"]') }));
    return () => releases.forEach((release) => release());
  }, [controller, active, onCreate, onToggleSplit]);
}
