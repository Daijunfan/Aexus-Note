import { useCallback, useEffect, useState } from "react";
import type { SpeechTarget } from "../../api/speech";
import { readSegment } from "./model";

export interface AudioTranscriptionRequest {
  id: string;
  target: SpeechTarget;
  source: File;
}

/** A saved draft may move to a new React block; the one-shot request stays with its editor session. */
export function useAudioRequests(noteId: string, segments: readonly unknown[], draftSegment: unknown) {
  const [requests, setRequests] = useState<ReadonlyMap<string, AudioTranscriptionRequest>>(new Map());
  const enqueue = useCallback((segmentId: string, attachmentId: string, source: File) => {
    if (!segmentId || !attachmentId) return;
    const request: AudioTranscriptionRequest = { id: crypto.randomUUID(), target: { noteId, segmentId, attachmentId }, source };
    setRequests(previous => new Map(previous).set(segmentId, request));
  }, [noteId]);
  const consume = useCallback((segmentId: string, requestId: string) => {
    setRequests(previous => {
      if (previous.get(segmentId)?.id !== requestId) return previous;
      const next = new Map(previous); next.delete(segmentId); return next;
    });
  }, []);
  useEffect(() => {
    const owners = new Set([...segments, ...(draftSegment ? [draftSegment] : [])].map(value => readSegment(value))
      .filter(segment => segment.kind === "audio").map(segment => segment.id));
    setRequests(previous => {
      const next = new Map([...previous].filter(([id]) => owners.has(id)));
      return next.size === previous.size ? previous : next;
    });
  }, [segments, draftSegment]);
  return { requests, enqueue, consume };
}
