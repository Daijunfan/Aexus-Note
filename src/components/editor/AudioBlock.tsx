import { useEffect, useRef, useState } from "react";
import { Check, FileText, LoaderCircle, Mic, Square, X } from "lucide-react";
import { Dialog } from "../common/Dialog";
import { number, text } from "./model";
import { registerWorkspaceFlush } from "../../store";
import { useLanguage } from "../common/useLanguage";
import { editorText } from "./localization";
import { sameSpeechTarget, useAudioTranscription } from "./useAudioTranscription";
import type { AudioTranscriptionRequest } from "./useAudioRequests";
import type { AttachmentReference, JsonRecord, NoteEditorProps } from "./types";
import "./audio.css";

interface Props {
  noteId: string;
  data: JsonRecord;
  source: AttachmentReference | null;
  sourceLoading?: boolean;
  sourceError?: string;
  readOnly: boolean;
  onChange: (patch: JsonRecord, streaming?: boolean) => void;
  onCreateAttachment?: NoteEditorProps["onCreateAttachment"];
  onError: (message: string) => void;
  autoRequest?: AudioTranscriptionRequest;
  onAutoTranscribe: (segmentId: string, attachmentId: string, file: File) => void;
  onAutoConsumed: (segmentId: string, requestId: string) => void;
}

export function AudioBlock({ noteId, data, source, sourceLoading, sourceError, readOnly, onChange, onCreateAttachment, onError, autoRequest, onAutoTranscribe, onAutoConsumed }: Props) {
  const t = useLanguage();
  const segmentId = text(data.id), attachmentId = text(data.attachmentId);
  const recorder = useRef<MediaRecorder | null>(null);
  const stream = useRef<MediaStream | null>(null);
  const cancelled = useRef(false), starting = useRef(false), recordingGeneration = useRef(0);
  const [recording, setRecording] = useState(false);
  const [saving, setSaving] = useState(false);
  const [confirmRerecord, setConfirmRerecord] = useState(false);
  const [seconds, setSeconds] = useState(0);
  const [unsaved, setUnsaved] = useState<{ file: File; duration: number } | null>(null);
  const [autoTranscribe, setAutoTranscribe] = useState(() => !!autoRequest);
  const autoEnabled = useRef(autoTranscribe); autoEnabled.current = autoTranscribe;
  const consumedRequest = useRef("");
  const activity = useRef({ recording, saving, unsaved }); activity.current = { recording, saving, unsaved };
  const latest = useRef({ noteId, segmentId, attachmentId, readOnly, onChange, onError, onCreateAttachment, onAutoTranscribe });
  latest.current = { noteId, segmentId, attachmentId, readOnly, onChange, onError, onCreateAttachment, onAutoTranscribe };
  const transcription = useAudioTranscription({
    target: { noteId, segmentId, attachmentId }, transcript: text(data.transcript), readOnly,
    onTranscript: value => latest.current.onChange({ transcript: value }), onError,
  });
  useEffect(() => registerWorkspaceFlush(() => {
    if (starting.current || activity.current.recording) throw new Error(editorText("请先停止录音，再切换或关闭笔记。", "Stop the recording before switching or closing the note."));
    if (activity.current.saving) throw new Error(editorText("录音正在保存，请稍后重试。", "The recording is saving. Please try again shortly."));
    if (activity.current.unsaved) throw new Error(editorText("录音保存失败，录音已暂存，请重试保存后继续。", "The recording is buffered after a save failure. Retry saving before continuing."));
  }), []);
  const saveRecording = async (file: File, duration: number) => {
    const pending = { file, duration }, owner = { ...latest.current }, token = recordingGeneration.current;
    setUnsaved(pending); setSaving(true);
    activity.current = { ...activity.current, unsaved: pending, saving: true };
    try {
      const save = owner.onCreateAttachment;
      if (!save) throw new Error(editorText("附件保存服务不可用。", "Attachment saving is unavailable."));
      const attachment = await save(file);
      if (cancelled.current || token !== recordingGeneration.current || latest.current.readOnly
        || latest.current.noteId !== owner.noteId || latest.current.segmentId !== owner.segmentId) return;
      if (!attachment.id) throw new Error(editorText("录音保存响应缺少附件 ID。", "The recording save response has no attachment ID."));
      if (latest.current.attachmentId !== owner.attachmentId) throw new Error(editorText("这段录音已在另一视图更改。新录音已暂存，可重试保存。", "This recording changed in another view. The new recording is buffered and can be saved again."));
      transcription.cancel();
      latest.current.onChange({ attachmentId: attachment.id, duration, transcript: "" });
      if (autoEnabled.current) latest.current.onAutoTranscribe(owner.segmentId, attachment.id, file);
      setUnsaved(null); activity.current.unsaved = null;
    } catch (error) {
      if (!cancelled.current && token === recordingGeneration.current) latest.current.onError(error instanceof Error ? error.message : editorText("录音保存失败，请重试。", "The recording could not be saved. Please retry."));
    } finally {
      if (!cancelled.current && token === recordingGeneration.current) {
        activity.current.saving = false;
        setSaving(false);
      }
    }
  };
  useEffect(() => {
    cancelled.current = readOnly;
    if (readOnly) {
      activity.current = { recording: false, saving: false, unsaved: null };
      setRecording(false); setSaving(false); setUnsaved(null);
    }
    return () => {
      cancelled.current = true; recordingGeneration.current += 1;
      if (recorder.current?.state !== "inactive") recorder.current?.stop();
      stream.current?.getTracks().forEach(track => track.stop());
      recorder.current = null; stream.current = null; starting.current = false;
    };
  }, [readOnly]);
  useEffect(() => {
    if (!recording) return;
    const timer = window.setInterval(() => setSeconds(value => value + 1), 1000);
    return () => window.clearInterval(timer);
  }, [recording]);
  useEffect(() => {
    if (!autoRequest || consumedRequest.current === autoRequest.id) return;
    consumedRequest.current = autoRequest.id;
    onAutoConsumed(autoRequest.target.segmentId, autoRequest.id);
    if (!readOnly && sameSpeechTarget(autoRequest.target, { noteId, segmentId, attachmentId })) {
      setAutoTranscribe(true);
      void transcription.start(autoRequest.source);
    }
    return () => { if (consumedRequest.current === autoRequest.id) consumedRequest.current = ""; };
  }, [autoRequest, noteId, segmentId, attachmentId, readOnly, onAutoConsumed, transcription.start]);
  const begin = async () => {
    if (readOnly || !onCreateAttachment || activity.current.recording || activity.current.saving || starting.current) return;
    transcription.cancel();
    if (!navigator.mediaDevices?.getUserMedia || typeof MediaRecorder === "undefined") {
      onError(editorText("当前环境不支持录音。", "Audio recording is unavailable in this environment.")); return;
    }
    const token = ++recordingGeneration.current;
    starting.current = true;
    try {
      const media = await navigator.mediaDevices.getUserMedia({ audio: true });
      if (cancelled.current || token !== recordingGeneration.current || latest.current.readOnly) { media.getTracks().forEach(track => track.stop()); return; }
      stream.current = media;
      const mime = ["audio/mp4", "audio/webm;codecs=opus", "audio/webm", "audio/ogg;codecs=opus"].find(type => MediaRecorder.isTypeSupported(type));
      const instance = new MediaRecorder(media, mime ? { mimeType: mime } : undefined);
      const chunks: BlobPart[] = [];
      const started = Date.now();
      instance.ondataavailable = event => { if (event.data.size) chunks.push(event.data); };
      instance.onerror = () => {
        if (cancelled.current || token !== recordingGeneration.current) return;
        // MediaRecorder can issue dataavailable and stop after an error. Never replace saved audio with that result.
        recordingGeneration.current += 1;
        recorder.current = null; stream.current = null;
        media.getTracks().forEach(track => track.stop()); setRecording(false); activity.current.recording = false;
        latest.current.onError(editorText("录音过程中发生错误。", "An error occurred while recording."));
      };
      instance.onstop = () => {
        media.getTracks().forEach(track => track.stop());
        if (cancelled.current || token !== recordingGeneration.current || latest.current.readOnly) return;
        recorder.current = null; stream.current = null;
        setRecording(false); activity.current.recording = false;
        if (!chunks.length) {
          latest.current.onError(editorText("未收到录音数据，请重新录制。", "No audio was captured. Please record again."));
          return;
        }
        const type = instance.mimeType || mime || "audio/webm";
        const extension = type.includes("mp4") ? "m4a" : type.includes("ogg") ? "ogg" : "webm";
        const file = new File(chunks, "Recording-" + new Date(started).toISOString().replace(/[:.]/g, "-") + "." + extension, { type });
        const duration = (Date.now() - started) / 1000;
        void saveRecording(file, duration);
      };
      instance.start(1000);
      recorder.current = instance; setSeconds(0); setRecording(true); activity.current.recording = true;
    } catch (error) {
      if (token !== recordingGeneration.current || cancelled.current) return;
      stream.current?.getTracks().forEach(track => track.stop()); stream.current = null;
      latest.current.onError(error instanceof Error ? error.message : editorText("无法访问麦克风。", "Unable to access the microphone."));
    } finally { if (token === recordingGeneration.current) starting.current = false; }
  };
  const duration = recording ? seconds : number(data.duration);
  const timestamp = String(Math.floor(duration / 60)).padStart(2, "0") + ":" + String(Math.floor(duration % 60)).padStart(2, "0");
  const canTranscribe = !readOnly && !!noteId && !!segmentId && !!attachmentId && !recording && !saving && !unsaved;
  const transcribeSaved = () => {
    if (!canTranscribe || starting.current || activity.current.recording || activity.current.saving || activity.current.unsaved) return;
    // The host reads saved audio by the three durable IDs. Playback bytes
    // are only a fallback for formats the native recognizer cannot decode.
    const playback = source?.id === attachmentId ? source.url || null : null;
    void transcription.start(playback);
  };
  const progressLabel = transcription.phase === "saving" ? t("正在保存笔记…", "Saving note…")
    : transcription.phase === "decoding" ? t("正在准备录音…", "Preparing recording…")
      : transcription.phase === "uploading" ? t("正在准备转写…", "Preparing transcription…") : t("正在转写音频…", "Transcribing audio…");
  return <div className="ax-editor-audio-block" data-audio-busy={recording || saving || !!unsaved}>
    <div className="ax-editor-media-heading"><Mic size={17} /><strong>{t("语音备忘录", "Audio Recording")}</strong><time>{timestamp}</time>
      {!readOnly && (recording
        ? <button type="button" className="is-recording" onClick={() => recorder.current?.stop()}><Square size={12} />{t("停止并保存录音", "Stop and Save Recording")}</button>
        : unsaved ? <button type="button" disabled={saving} onClick={() => void saveRecording(unsaved.file, unsaved.duration)}>{saving ? t("正在保存…", "Saving…") : t("重试保存录音", "Retry Saving Recording")}</button>
          : <button type="button" disabled={!onCreateAttachment || saving} title={!onCreateAttachment ? t("附件保存服务不可用", "Attachment saving is unavailable") : undefined}
            onClick={() => { if (attachmentId) setConfirmRerecord(true); else void begin(); }}><Mic size={13} />{saving ? t("正在保存…", "Saving…") : attachmentId ? t("重新录制", "Re-Record") : t("开始语音录制", "Start Voice Recording")}</button>)}
    </div>
    {source?.url && <audio controls preload="metadata" src={source.url} aria-label={source.name || t("语音备忘录", "Audio Recording")} />}
    {!source && attachmentId && <p className="ax-editor-muted">{sourceLoading ? t("正在载入录音…", "Loading recording…") : sourceError || t("录音文件不可用", "Audio Recording Unavailable")}</p>}
    {!readOnly && <div className="ax-editor-audio-controls">
      <button type="button" aria-pressed={autoTranscribe} disabled={recording || saving} title={t("录音结束后自动转为文字", "Automatically transcribe recording when finished")}
        onClick={() => { const enabled = !autoEnabled.current; autoEnabled.current = enabled; setAutoTranscribe(enabled); if (!enabled) { transcription.cancel(); if (autoRequest) onAutoConsumed(segmentId, autoRequest.id); } }}>
        {autoTranscribe ? <Check size={12} /> : <FileText size={12} />}{t("自动转写", "Auto-Transcribe")}
      </button>
      {transcription.busy ? <button type="button" onClick={transcription.cancel}><X size={12} />{t("取消转写", "Cancel Transcription")}</button>
        : attachmentId && <button type="button" disabled={!canTranscribe} onClick={transcribeSaved}><FileText size={12} />{t("语音转文字", "Transcribe")}</button>}
      {transcription.busy && <span className="ax-editor-transcription-progress" role="status"><LoaderCircle size={12} />{progressLabel}{transcription.phase === "uploading" && <progress max={1} value={transcription.progress} aria-label={progressLabel} />}</span>}
    </div>}
    {transcription.error && <p className="ax-editor-transcription-error" role="alert">{transcription.error}</p>}
    <textarea className="ax-editor-transcript" value={text(data.transcript)} readOnly={readOnly}
      aria-label={t("语音转写", "Transcript")} placeholder={t("添加转写或录音备注…", "Add a transcript or recording notes…")} rows={2}
      onCompositionStart={transcription.cancel} onChange={event => { transcription.cancel(); onChange({ transcript: event.target.value }, true); }} />
    {confirmRerecord && <Dialog title={t("重新录制并覆盖当前录音？", "Re-record and replace existing audio?")} onClose={() => setConfirmRerecord(false)}
      footer={<>
        <button type="button" data-autofocus onClick={() => setConfirmRerecord(false)}>{t("取消", "Cancel")}</button>
        <button type="button" className="is-danger" onClick={() => { setConfirmRerecord(false); void begin(); }}>{t("覆盖并重录", "Replace & Record")}</button>
      </>}>
      <p>{t("开始新录音后，保存的新录音将替换当前音频文件与转写内容。", "Saving a new recording will replace the current audio file and transcript.")}</p>
    </Dialog>}
  </div>;
}
