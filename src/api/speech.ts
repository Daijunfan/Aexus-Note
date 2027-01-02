import { invoke, isTauri } from '@tauri-apps/api/core';
import type { UnlistenFn } from '@tauri-apps/api/event';
import { getCurrentWebviewWindow } from '@tauri-apps/api/webviewWindow';
import {
  NativeSpeechError, checkSpeechAbort, decodeSpeechAudio,
  speechChunkBase64, speechPcmChunk, speechWavHeader,
} from './audio-normalization';

export { NativeSpeechError, SPEECH_SOURCE_MAX_BYTES } from './audio-normalization';

export interface SpeechTarget {
  /** Actual owning note ID, including detached Pad or Map notes. The host
   * derives the owner type and parent from the saved attachment. */
  noteId: string;
  segmentId: string;
  attachmentId: string;
}

export interface NativeSpeechCapabilities {
  /** Opaque workspace epoch, validated again after frontend decoding. */
  sessionGeneration: string;
  backend: 'appleSpeech' | 'sapi' | 'unavailable';
  supported: boolean;
  available: boolean;
  authorization: 'authorized' | 'notDetermined' | 'denied' | 'restricted' | 'notRequired' | 'unavailable';
  canRequestAuthorization: boolean;
  availability: 'available' | 'authorizationRequired' | 'notAuthorized' | 'noEngine' | 'unsupportedLocale' | 'unavailable' | 'misconfigured';
  locale: string | null;
  /** Installed/supported locales; an individual engine may still fail to load. */
  locales: string[];
  onDeviceAvailable: boolean | null;
  /** No promise that systemDefault or a third-party engine operates offline. */
  networkPolicy: 'systemDefault' | 'engineDefault' | 'unavailable';
  /** Original containers eligible for an ID-only request on this host. */
  savedFileFormats: string[];
  /** The format and limits below apply to normalized PCM uploads. */
  inputFormat: 'wavPcm16Mono16000';
  maxDurationSeconds: number;
  maxAudioBytes: number;
  chunkBytes: number;
  maxConcurrentJobs: number;
  uploadIdleSeconds: number;
}

export interface SpeechUpdate {
  jobId: string;
  target: SpeechTarget;
  seq: number;
  phase: 'partial' | 'final' | 'cancelled' | 'error';
  text?: string;
  code?: string;
  message?: string;
}

export interface SpeechStartOptions {
  locale?: string;
  signal?: AbortSignal;
  /** Called before recognition starts, so even the first event can be matched. */
  onJob: (jobId: string) => void;
  onProgress?: (stage: 'decoding' | 'uploading' | 'recognizing', fraction: number) => void;
}

function nativeError(error: unknown): NativeSpeechError {
  if (error instanceof NativeSpeechError) return error;
  if (error instanceof DOMException && error.name === 'AbortError') {
    return new NativeSpeechError('cancelled', 'The transcription was cancelled.');
  }
  if (typeof error === 'object' && error !== null && 'message' in error) {
    const code = 'code' in error && typeof error.code === 'string' ? error.code : 'recognitionFailed';
    return new NativeSpeechError(code, String(error.message));
  }
  return new NativeSpeechError('recognitionFailed', typeof error === 'string' ? error : 'Speech recognition failed.');
}

async function speechInvoke<T>(command: string, args?: Record<string, unknown>): Promise<T> {
  if (!isTauri()) throw new NativeSpeechError('unavailable', 'Saved-file transcription requires the desktop application.');
  try { return await invoke<T>(command, args); }
  catch (error) { throw nativeError(error); }
}

const pendingCapabilities = new Map<string, Promise<NativeSpeechCapabilities>>();

/** Read-only OS probe. This never prompts for Speech or microphone permission. */
export async function getNativeSpeechCapabilities(locale?: string): Promise<NativeSpeechCapabilities> {
  if (!isTauri()) {
    return {
      sessionGeneration: '', backend: 'unavailable', supported: false, available: false, authorization: 'unavailable',
      canRequestAuthorization: false, availability: 'unavailable', locale: null, locales: [],
      onDeviceAvailable: null, networkPolicy: 'unavailable', savedFileFormats: [], inputFormat: 'wavPcm16Mono16000',
      maxDurationSeconds: 900, maxAudioBytes: 28_800_044, chunkBytes: 65_536,
      maxConcurrentJobs: 4, uploadIdleSeconds: 300,
    };
  }
  const key = locale?.replaceAll('_', '-').toLowerCase() ?? '';
  const pending = pendingCapabilities.get(key)
    ?? speechInvoke<NativeSpeechCapabilities>('native_speech_capabilities', { locale });
  pendingCapabilities.set(key, pending);
  try { return await pending; }
  finally { if (pendingCapabilities.get(key) === pending) pendingCapabilities.delete(key); }
}

/** Subscribe before starting. The caller guards generation, target, sequence and manual edits. */
export async function listenNativeSpeechUpdates(onUpdate: (update: SpeechUpdate) => void): Promise<UnlistenFn> {
  if (!isTauri()) return () => undefined;
  return getCurrentWebviewWindow().listen<SpeechUpdate>('aexus://speech-update', event => onUpdate(event.payload));
}

export async function cancelNativeSpeech(jobId: string): Promise<void> {
  return speechInvoke<void>('speech_cancel', { jobId });
}

interface SpeechUpload { jobId: string; chunkBytes: number }

async function prepareSpeech(
  target: SpeechTarget, source: Blob | string | null, options: SpeechStartOptions,
  capability: NativeSpeechCapabilities,
): Promise<{ upload: SpeechUpload; audio: AudioBuffer | null }> {
  const args = { target, locale: options.locale, sessionGeneration: capability.sessionGeneration };
  if (capability.savedFileFormats?.length) {
    try {
      // The host opens the saved attachment by ID and inspects its container.
      // No caller-provided bytes or location participate in this route.
      const upload = await speechInvoke<SpeechUpload>('speech_begin_upload', args);
      return { upload, audio: null };
    } catch (error) {
      if (!(error instanceof NativeSpeechError) || error.code !== 'savedFileUnsupported') throw error;
      checkSpeechAbort(options.signal);
    }
  }
  if (!source) throw new NativeSpeechError('sourceUnavailable', 'The saved recording bytes are required for PCM conversion.');
  options.onProgress?.('decoding', 0);
  const audio = await decodeSpeechAudio(source, capability.maxDurationSeconds, options.signal);
  checkSpeechAbort(options.signal);
  const totalBytes = audio.length * 2 + 44;
  if (totalBytes > capability.maxAudioBytes) {
    throw new NativeSpeechError('audioTooLong', 'The normalized recording exceeds the transcription limit.');
  }
  const upload = await speechInvoke<SpeechUpload>('speech_begin_upload', { ...args, totalBytes });
  return { upload, audio };
}

/**
 * Flush the audio segment before calling. Apple Speech and SAPI can use the
 * saved file with source=null. Supply the original Blob or resolved data/blob
 * URL for unsupported codecs such as Opus that need the WebView PCM fallback.
 * A terminal event may precede return.
 */
export async function startNativeSpeech(
  target: SpeechTarget, source: Blob | string | null, options: SpeechStartOptions,
): Promise<string> {
  const savedTarget = { ...target };
  let jobId: string | undefined;
  let unlisten: UnlistenFn | undefined;
  let terminal = false;
  let idleTimeout: ReturnType<typeof setTimeout> | undefined;
  const earlyTerminalJobs = new Set<string>();
  const cleanup = () => {
    if (idleTimeout !== undefined) {
      clearTimeout(idleTimeout);
      idleTimeout = undefined;
    }
    options.signal?.removeEventListener('abort', onAbort);
    unlisten?.();
    unlisten = undefined;
  };
  const onAbort = () => {
    terminal = true;
    cleanup();
    if (jobId) void cancelNativeSpeech(jobId).catch(() => undefined);
  };
  try {
    checkSpeechAbort(options.signal);
    const capability = await getNativeSpeechCapabilities(options.locale);
    checkSpeechAbort(options.signal);
    if (!capability.supported || (!capability.available && !capability.canRequestAuthorization)) {
      throw new NativeSpeechError(capability.availability, 'Speech recognition is unavailable for the selected language or permission state.');
    }
    // Subscribe BEFORE speech_begin_upload so an early terminal event can never be missed or leak the listener.
    options.signal?.addEventListener('abort', onAbort, { once: true });
    unlisten = await listenNativeSpeechUpdates(update => {
      if (update.phase === 'partial') return;
      if (jobId) {
        if (update.jobId === jobId) {
          terminal = true;
          cleanup();
        }
      } else {
        earlyTerminalJobs.add(update.jobId);
      }
    });
    const maxLifetimeMs = Math.max(60_000, (capability.maxDurationSeconds + capability.uploadIdleSeconds + 60) * 1000);
    idleTimeout = setTimeout(() => { cleanup(); }, maxLifetimeMs);
    checkSpeechAbort(options.signal);
    const { upload, audio } = await prepareSpeech(savedTarget, source, options, capability);
    jobId = upload.jobId;
    options.onJob(jobId);
    if (earlyTerminalJobs.has(jobId)) {
      terminal = true;
      cleanup();
    }
    checkSpeechAbort(options.signal);
    if (audio) {
      const totalBytes = audio.length * 2 + 44;
      const chunkBytes = Math.min(upload.chunkBytes, 65_536);
      if (!Number.isSafeInteger(chunkBytes) || chunkBytes < 44) {
        throw new NativeSpeechError('invalidChunk', 'The native audio upload size is invalid.');
      }
      let offset = 0;
      const append = async (bytes: Uint8Array) => {
        checkSpeechAbort(options.signal);
        if (terminal) throw new NativeSpeechError('cancelled', 'The transcription task ended during upload.');
        const result = await speechInvoke<{ acceptedBytes: number }>('speech_append_audio', {
          jobId, offset, dataBase64: speechChunkBase64(bytes),
        });
        offset += bytes.byteLength;
        if (result.acceptedBytes !== offset) throw new NativeSpeechError('invalidChunk', 'The audio upload acknowledgment did not match.');
        options.onProgress?.('uploading', offset / totalBytes);
      };
      await append(speechWavHeader(audio.length));
      const framesPerChunk = Math.floor(chunkBytes / 2);
      for (let frame = 0; frame < audio.length; frame += framesPerChunk) {
        await append(speechPcmChunk(audio, frame, Math.min(framesPerChunk, audio.length - frame)));
        // Let abort/navigation handlers run between bounded conversion chunks.
        await new Promise<void>(resolve => { setTimeout(resolve, 0); });
      }
    } else {
      options.onProgress?.('uploading', 0);
    }
    checkSpeechAbort(options.signal);
    if (terminal) throw new NativeSpeechError('cancelled', 'The transcription task ended before recognition.');
    await speechInvoke<void>('speech_start', { jobId });
    checkSpeechAbort(options.signal);
    if (!terminal) options.onProgress?.('recognizing', 1);
    return jobId;
  } catch (error) {
    cleanup();
    if (jobId) await cancelNativeSpeech(jobId).catch(() => undefined);
    throw nativeError(error);
  }
}
