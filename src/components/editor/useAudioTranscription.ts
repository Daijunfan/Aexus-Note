import { useCallback, useEffect, useRef, useState } from "react";
import { listenNativeSpeechUpdates, NativeSpeechError, startNativeSpeech } from "../../api/speech";
import type { SpeechTarget, SpeechUpdate } from "../../api/speech";
import { registerWorkspaceFlush, withWorkspaceWriteBarrier } from "../../store";
import { editorText } from "./localization";

export type TranscriptionPhase = "idle" | "saving" | "decoding" | "uploading" | "recognizing";
interface Options {
  target: SpeechTarget;
  transcript: string;
  readOnly: boolean;
  onTranscript: (text: string) => void;
  onError: (message: string) => void;
}
interface Job {
  generation: number;
  target: SpeechTarget;
  abort: AbortController;
  phase: TranscriptionPhase;
  expectedTranscript: string;
  jobId?: string;
  lastSeq: number;
  release?: () => void;
  cancel: () => void;
}
const owners = new Map<string, Job>();
const ownerKey = (target: SpeechTarget): string => target.noteId.toLowerCase() + ":" + target.segmentId.toLowerCase();
export function sameSpeechTarget(left: SpeechTarget, right: SpeechTarget): boolean {
  return left.noteId.toLowerCase() === right.noteId.toLowerCase()
    && left.segmentId.toLowerCase() === right.segmentId.toLowerCase()
    && left.attachmentId.toLowerCase() === right.attachmentId.toLowerCase();
}
function speechMessage(error: unknown): string {
  if (!(error instanceof NativeSpeechError)) return error instanceof Error ? error.message : String(error);
  switch (error.code) {
    case "notAuthorized": case "permissionDenied": case "restricted":
      return editorText("语音识别权限不可用，请在系统隐私设置中检查语音识别权限。", "Speech permission is unavailable. Check Speech Recognition in system privacy settings.");
    case "noEngine": return editorText("系统没有可用的语音识别引擎，原录音已保留。", "No speech recognition engine is available. The recording is preserved.");
    case "unsupportedLocale": return editorText("系统尚不支持当前语言的语音识别，原录音已保留。", "Speech recognition is unavailable for the current language. The recording is preserved.");
    case "decoderUnavailable": return editorText("当前环境无法解码这段录音进行转写，原录音已保留。", "This environment cannot decode the recording for transcription. The recording is preserved.");
    case "sourceUnavailable":
      return editorText("此格式需要先载入录音数据才能转写。请在载入完成后重试，原录音已保留。", "This format needs the recording data for transcription. Retry once it loads. The recording is preserved.");
    case "targetUnavailable": case "invalidTarget":
      return editorText("此录音当前无法转写。请确认笔记及录音已保存，并且笔记仍可编辑。", "This recording is not available for transcription. Confirm that the note and recording are saved and the note is still editable.");
    default: return editorText("语音转写不可用：", "Transcription unavailable: ") + error.message;
  }
}

/** One generation owns a saved audio target. Text always returns through the note's normal save owner. */
export function useAudioTranscription(options: Options) {
  const latest = useRef(options); latest.current = options;
  const mounted = useRef(false), generation = useRef(0);
  const active = useRef<Job | null>(null);
  const [state, setState] = useState<{ phase: TranscriptionPhase; progress: number; error: string }>({ phase: "idle", progress: 0, error: "" });
  const release = useCallback((job: Job) => {
    job.release?.(); job.release = undefined;
    if (owners.get(ownerKey(job.target)) === job) owners.delete(ownerKey(job.target));
    if (active.current === job) active.current = null;
  }, []);
  const cancel = useCallback(() => {
    generation.current += 1;
    const job = active.current;
    if (job) { release(job); job.abort.abort(); }
    if (mounted.current) setState(current => ({ ...current, phase: "idle", progress: 0 }));
  }, [release]);
  const valid = useCallback((job: Job): boolean => mounted.current && active.current === job
    && generation.current === job.generation && !job.abort.signal.aborted
    && !latest.current.readOnly && sameSpeechTarget(latest.current.target, job.target)
    && latest.current.transcript === job.expectedTranscript, []);
  const fail = useCallback((job: Job, error: unknown) => {
    if (active.current !== job) return;
    const message = speechMessage(error);
    release(job); job.abort.abort();
    if (mounted.current) {
      setState({ phase: "idle", progress: 0, error: message });
      latest.current.onError(message);
    }
  }, [release]);

  const start = useCallback(async (source: Blob | string | null): Promise<void> => {
    cancel();
    const current = latest.current;
    if (!mounted.current || current.readOnly) return;
    const target = { ...current.target };
    if (!target.noteId || !target.segmentId || !target.attachmentId) return;
    owners.get(ownerKey(target))?.cancel();
    const job: Job = {
      target, generation: ++generation.current, abort: new AbortController(),
      phase: "saving", expectedTranscript: current.transcript, lastSeq: -1, cancel,
    };
    active.current = job; owners.set(ownerKey(target), job);
    setState({ phase: "saving", progress: 0, error: "" });
    const receive = (update: SpeechUpdate) => {
      if (active.current !== job || update.jobId !== job.jobId || !sameSpeechTarget(update.target, job.target)) return;
      if (!valid(job)) { cancel(); return; }
      if (!Number.isSafeInteger(update.seq) || update.seq <= job.lastSeq) return;
      job.lastSeq = update.seq;
      if (update.phase === "cancelled") { cancel(); return; }
      if (update.phase === "error") {
        fail(job, new NativeSpeechError(update.code || "recognitionFailed", update.message || editorText("语音识别失败。", "Speech recognition failed.")));
        return;
      }
      if (update.phase !== "partial" && update.phase !== "final") return;
      if (typeof update.text === "string" && update.text.trim()) {
        job.expectedTranscript = update.text;
        // Keep consecutive native events aligned until React acknowledges this patch.
        latest.current = { ...latest.current, transcript: update.text };
        latest.current.onTranscript(update.text);
      } else if (update.phase === "final") {
        fail(job, new NativeSpeechError("noSpeech", editorText("未识别到语音，原录音和已有文字已保留。", "No speech was recognized. The recording and existing text are preserved.")));
        return;
      }
      if (update.phase === "final") {
        release(job);
        if (mounted.current) setState({ phase: "idle", progress: 1, error: "" });
      }
    };
    try {
      // The newly recorded segment must exist in the durable note before native target validation.
      await withWorkspaceWriteBarrier(() => undefined);
      if (!valid(job)) { if (active.current === job) cancel(); return; }
      job.phase = "decoding";
      setState({ phase: "decoding", progress: 0, error: "" });
      const unlisten = await listenNativeSpeechUpdates(receive);
      if (!valid(job)) { unlisten(); if (active.current === job) cancel(); return; }
      job.release = unlisten;
      await startNativeSpeech(target, source, {
        signal: job.abort.signal,
        onJob: jobId => { job.jobId = jobId; if (!valid(job)) job.abort.abort(); },
        onProgress: (phase, progress) => {
          if (!valid(job)) return;
          job.phase = phase;
          setState({ phase, progress: Math.max(0, Math.min(1, progress)), error: "" });
        },
      });
      // A final event may precede this promise. Only events end the active recognition state.
    } catch (error) {
      if (active.current !== job) return;
      if (job.abort.signal.aborted || (error instanceof NativeSpeechError && error.code === "cancelled")) cancel();
      else if (!valid(job)) cancel();
      else fail(job, error);
    }
  }, [cancel, fail, release, valid]);

  useEffect(() => {
    mounted.current = true;
    const replaced = () => cancel();
    window.addEventListener("aexus:store-replaced", replaced);
    const unregister = registerWorkspaceFlush(() => {
      // Our own preflight must reach the note save owner; later barriers retire recognition first.
      if (active.current && active.current.phase !== "saving") cancel();
    }, { priority: -200 });
    return () => {
      mounted.current = false; cancel(); unregister();
      window.removeEventListener("aexus:store-replaced", replaced);
    };
  }, [cancel]);
  useEffect(() => {
    const job = active.current;
    if (job && !valid(job)) cancel();
  }, [options.target.noteId, options.target.segmentId, options.target.attachmentId, options.readOnly, options.transcript, cancel, valid]);
  const cancelTarget = useCallback(() => {
    // A manual edit in the other visible copy must revoke this target before its text changes.
    const owner = owners.get(ownerKey(latest.current.target));
    if (owner && owner !== active.current) owner.cancel();
    cancel();
  }, [cancel]);
  return { ...state, busy: state.phase !== "idle", start, cancel: cancelTarget };
}
