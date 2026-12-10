/** Offline decoding only: this module never opens a microphone or an output device. */
export const SPEECH_SOURCE_MAX_BYTES = 32 * 1024 * 1024;
const MAX_DECODED_SAMPLES = 32 * 1024 * 1024;
const SAMPLE_RATE = 16_000;
let activeDecodes = 0;

export class NativeSpeechError extends Error {
  readonly code: string;

  constructor(code: string, message: string) {
    super(message);
    this.name = 'NativeSpeechError';
    this.code = code;
  }
}

export function checkSpeechAbort(signal?: AbortSignal): void {
  if (signal?.aborted) throw new NativeSpeechError('cancelled', 'The transcription was cancelled.');
}

async function readSource(source: Blob | string, signal?: AbortSignal): Promise<Blob> {
  checkSpeechAbort(signal);
  if (typeof source !== 'string') {
    if (!source.size || source.size > SPEECH_SOURCE_MAX_BYTES) {
      throw new NativeSpeechError('audioTooLarge', 'The source recording must be between 1 byte and 32 MiB.');
    }
    return source;
  }
  // Editors resolve saved bytes by attachment ID. A path or remote URL supplied
  // to the helper must never become a transcription source.
  if (!source.startsWith('data:') && !source.startsWith('blob:')) {
    throw new NativeSpeechError('sourceUnavailable', 'Transcription requires the saved recording data.');
  }
  const response = await fetch(source, { signal });
  if (!response.ok) throw new NativeSpeechError('sourceUnavailable', 'The saved recording could not be read.');
  const declaredSize = Number(response.headers.get('Content-Length'));
  if (declaredSize > SPEECH_SOURCE_MAX_BYTES) {
    await response.body?.cancel();
    throw new NativeSpeechError('audioTooLarge', 'The source recording exceeds the 32 MiB decoding limit.');
  }
  const reader = response.body?.getReader();
  if (!reader) throw new NativeSpeechError('decoderUnavailable', 'Streaming access to the saved recording is unavailable.');
  const chunks: Uint8Array<ArrayBuffer>[] = [];
  let size = 0;
  try {
    for (;;) {
      checkSpeechAbort(signal);
      const next = await reader.read();
      if (next.done) break;
      size += next.value.byteLength;
      if (size > SPEECH_SOURCE_MAX_BYTES) {
        throw new NativeSpeechError('audioTooLarge', 'The source recording exceeds the 32 MiB decoding limit.');
      }
      chunks.push(new Uint8Array(next.value));
    }
  } finally {
    await reader.cancel().catch(() => undefined);
    reader.releaseLock();
  }
  checkSpeechAbort(signal);
  if (!size) throw new NativeSpeechError('invalidAudio', 'The saved recording is empty.');
  return new Blob(chunks, { type: response.headers.get('Content-Type') ?? 'application/octet-stream' });
}

export async function decodeSpeechAudio(
  source: Blob | string, maxDurationSeconds: number, signal?: AbortSignal,
): Promise<AudioBuffer> {
  if (activeDecodes >= 2) throw new NativeSpeechError('busy', 'Another recording is being prepared for transcription.');
  if (typeof OfflineAudioContext === 'undefined') {
    throw new NativeSpeechError('decoderUnavailable', 'Offline audio decoding is unavailable in this WebView.');
  }
  activeDecodes += 1;
  try {
    const blob = await readSource(source, signal);
    checkSpeechAbort(signal);
    const bytes = await blob.arrayBuffer();
    checkSpeechAbort(signal);
    // decodeAudioData resamples to the context sample rate. Nothing is connected
    // to an output destination and startRendering/play/getUserMedia are never used.
    let buffer: AudioBuffer;
    try {
      const context = new OfflineAudioContext(1, 1, SAMPLE_RATE);
      buffer = await context.decodeAudioData(bytes);
    } catch {
      checkSpeechAbort(signal);
      throw new NativeSpeechError('decoderUnavailable', 'This WebView cannot decode the saved recording format.');
    }
    // The browser cannot abort decodeAudioData internally. A cancelled result is
    // discarded before staging or any native recognition request.
    checkSpeechAbort(signal);
    if (!buffer.length || buffer.sampleRate !== SAMPLE_RATE || !Number.isFinite(buffer.duration)) {
      throw new NativeSpeechError('invalidAudio', 'The recording has invalid decoded audio.');
    }
    if (buffer.duration > maxDurationSeconds || buffer.length > maxDurationSeconds * SAMPLE_RATE) {
      throw new NativeSpeechError('audioTooLong', 'Transcription supports audio up to 15 minutes per task.');
    }
    if (buffer.numberOfChannels < 1 || buffer.numberOfChannels > 8
      || buffer.length * buffer.numberOfChannels > MAX_DECODED_SAMPLES) {
      throw new NativeSpeechError('audioTooLarge', 'The decoded recording exceeds the audio preparation memory limit.');
    }
    return buffer;
  } finally {
    activeDecodes -= 1;
  }
}

export function speechWavHeader(frames: number): Uint8Array<ArrayBuffer> {
  const bytes = new Uint8Array(44);
  const view = new DataView(bytes.buffer);
  for (const [offset, text] of [[0, 'RIFF'], [8, 'WAVE'], [12, 'fmt '], [36, 'data']] as const) {
    for (let index = 0; index < text.length; index += 1) bytes[offset + index] = text.charCodeAt(index);
  }
  view.setUint32(4, frames * 2 + 36, true);
  view.setUint32(16, 16, true);
  view.setUint16(20, 1, true);
  view.setUint16(22, 1, true);
  view.setUint32(24, SAMPLE_RATE, true);
  view.setUint32(28, SAMPLE_RATE * 2, true);
  view.setUint16(32, 2, true);
  view.setUint16(34, 16, true);
  view.setUint32(40, frames * 2, true);
  return bytes;
}

export function speechPcmChunk(buffer: AudioBuffer, firstFrame: number, frameCount: number): Uint8Array<ArrayBuffer> {
  const bytes = new Uint8Array(frameCount * 2);
  const view = new DataView(bytes.buffer);
  const channels = Array.from({ length: buffer.numberOfChannels }, (_, channel) => buffer.getChannelData(channel));
  for (let index = 0; index < frameCount; index += 1) {
    let sample = 0;
    for (const channel of channels) sample += channel[firstFrame + index] / channels.length;
    if (!Number.isFinite(sample)) throw new NativeSpeechError('invalidAudio', 'The recording contains invalid audio samples.');
    sample = Math.max(-1, Math.min(1, sample));
    view.setInt16(index * 2, Math.round(sample * (sample < 0 ? 32_768 : 32_767)), true);
  }
  return bytes;
}

export function speechChunkBase64(bytes: Uint8Array): string {
  // The caller bounds each chunk to 64 KiB; avoid an argument-spread stack limit.
  let binary = '';
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary);
}
