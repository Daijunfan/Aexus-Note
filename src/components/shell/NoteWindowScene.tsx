import { useEffect, useState } from 'react';
import { initializeDesktopIntegration } from '../../api';
import { message } from '../common/models';
import { ErrorState, LoadingState } from '../common/ResourceState';
import { resolveSceneNoteId } from '../common/sceneNoteId';
import { DetachedNoteWindow } from './DetachedNoteWindow';
import { QuickNoteWindow } from './QuickNoteWindow';

export function NoteWindowScene({ sceneId, quick }: { sceneId: string; quick: boolean }) {
  const [noteId, setNoteId] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [attempt, setAttempt] = useState(0);
  useEffect(() => {
    let live = true;
    let release: (() => void) | undefined;
    let hydrated = false;
    let generation = 0;
    const load = () => {
      const current = ++generation;
      setError(null);
      void resolveSceneNoteId(sceneId).then((id) => {
        if (!live || generation !== current) return;
        hydrated = true;
        setNoteId(id);
      }).catch((failure: unknown) => {
        if (live && generation === current) setError(message(failure));
      });
    };
    // Keep the native close/replace bridge active even while the scene has no editor.
    // Once mounted, the editor owns replacement and any queued quick-note handoffs.
    const replace = () => { if (release && !hydrated) load(); };
    window.addEventListener('aexus:store-replaced', replace);
    void initializeDesktopIntegration().then((dispose) => {
      if (!live) { dispose(); return; }
      release = dispose;
      load();
    }).catch((failure: unknown) => { if (live) setError(message(failure)); });
    return () => { live = false; release?.(); window.removeEventListener('aexus:store-replaced', replace); };
  }, [sceneId, attempt]);

  if (error) return <ErrorState error={error} onRetry={() => { setError(null); setAttempt((n) => n + 1); }} />;
  if (!noteId) return <LoadingState />;
  return quick ? <QuickNoteWindow noteId={noteId} /> : <DetachedNoteWindow noteId={noteId} />;
}
