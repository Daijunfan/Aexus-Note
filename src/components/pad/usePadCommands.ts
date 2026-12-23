import { useEffect, useRef } from 'react';
import { isTauri } from '@tauri-apps/api/core';
import { printNote } from '../../api/note-output';
import { isTextEditingTarget, registerWorkspaceCommand, useWorkspaceStore, withWorkspaceWriteBarrier } from '../../store';
import { flushWorkspaceChanges } from '../../store/transitions';
import { isFatalPadError, type PadController } from './PadController';
import { isPrivateNote } from './types';

const engineCommands: Readonly<Record<string, string>> = {
  'edit.undo': 'undo', 'edit.redo': 'redo', 'edit.selectAll': 'selectAll', 'edit.find': 'find',
  'format.bold': 'bold', 'format.italic': 'italic', 'format.underline': 'underline',
  'format.insertLink': 'editLink',
  'view.zoomIn': 'zoomIn', 'view.zoomOut': 'zoomOut', 'view.actualSize': 'resetZoom',
};

export function usePadCommands(controller: PadController, active: boolean, onCreate: () => void, onToggleSplit: () => Promise<boolean>): void {
  const callbacksRef = useRef({ onCreate, onToggleSplit });
  callbacksRef.current = { onCreate, onToggleSplit };

  useEffect(() => {
    const ownsFrame = (id?: string) => {
      const state = useWorkspaceStore.getState();
      const snap = controller.getSnapshot();
      if (!active || !controller.options.isActive || state.section !== 'pad' || state.isComposing
        || snap.diagram?.padKind === 'code' || !snap.engineReady || !snap.visualReady || snap.loading || isFatalPadError(snap)) return false;
      const focused = document.activeElement;
      // The history buttons preserve focus, including focus in the library tree.
      if (id === 'edit.undo' || id === 'edit.redo') {
        return state.focusContext !== 'editor' && !isTextEditingTarget(focused)
          && !document.querySelector('[aria-modal="true"]');
      }
      return focused instanceof HTMLIFrameElement && focused.classList.contains('pad-drawio-frame')
        || state.focusContext === 'canvas' && !isTextEditingTarget(focused);
    };
    const releases = Object.entries(engineCommands).map(([id, command]) =>
      registerWorkspaceCommand(id, async () => (await controller.run('performCommand', [command])) !== false, { priority: 80, when: () => ownsFrame(id) }));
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
    releases.push(registerWorkspaceCommand('file.new', () => { callbacksRef.current.onCreate(); return true; }, {
      priority: 70, when: () => active && useWorkspaceStore.getState().section === 'pad' && !useWorkspaceStore.getState().isComposing,
    }));
    releases.push(registerWorkspaceCommand('view.inspector', () => callbacksRef.current.onToggleSplit(), {
      priority: 70, when: () => active && useWorkspaceStore.getState().section === 'pad'
        && controller.getSnapshot().diagram?.padKind !== 'code'
        && !document.querySelector('[role="dialog"][aria-modal="true"]:not(.ax-search-dialog, .ax-shortcut-dialog)'),
    }));
    releases.push(registerWorkspaceCommand('file.print', async () => {
      const snapshot = controller.getSnapshot();
      const inSplit = Boolean(document.activeElement?.closest('.pad-split-pane'));
      const inFloating = Boolean(document.activeElement?.closest('.pad-floating-note-window'));
      const targetId = inSplit ? snapshot.noteId : inFloating ? snapshot.floatingNote?.noteId ?? null : null;
      const targetDetached = inSplit ? snapshot.noteDetached : targetId ? controller.notes.isDetached(targetId) : false;
      const note = targetId ? controller.notes.get(targetId) : undefined;
      if ((inSplit || inFloating) && note && !targetDetached
        && !note.isDeleted && !isPrivateNote(note)) {
        await withWorkspaceWriteBarrier(() => printNote(note.id));
        return true;
      }
      return (await controller.run('performCommand', ['exportPdf'])) !== false;
    }, { priority: 70, when: () => isTauri() && active && useWorkspaceStore.getState().section === 'pad'
      && controller.getSnapshot().diagram?.padKind !== 'code'
      && controller.getSnapshot().visualReady && !document.querySelector('[role="dialog"][aria-modal="true"]') }));
    return () => releases.forEach((release) => release());
  }, [controller, active]);
}
