//! Streaming speech conversion. The decoder owns one packet. The converter
//! mixes its planes in place and never retains an entire source or output.

use std::{
    f64::consts::PI,
    fs::{File, OpenOptions},
    io::{BufWriter, Seek, Write},
    path::Path,
};

use symphonia::core::{
    audio::{AudioBuffer, AudioBufferRef, Signal, SignalSpec},
    conv::IntoSample,
    sample::Sample,
};

use super::super::{contracts::{SpeechError, SAMPLE_RATE}, job::Worker};

const TAPS: usize = 64;
const HALF: usize = TAPS / 2;
const PHASES: usize = 256;
const OUTPUT_RATE: u64 = SAMPLE_RATE as u64;

/// Normalized Blackman-windowed sinc kernels. Downsampling removes content
/// above the output Nyquist frequency. Fractional phases avoid clock drift
/// when converting 44.1 kHz, even across thousands of packet boundaries.
fn kernels(rate: u32) -> Vec<[f32; TAPS]> {
    let cutoff = 0.90 * (f64::from(SAMPLE_RATE) / f64::from(rate)).min(1.0);
    (0..PHASES).map(|phase| {
        let mut weights = [0.0_f32; TAPS];
        let mut sum = 0.0;
        for (tap, weight) in weights.iter_mut().enumerate() {
            let x = tap as f64 - (HALF - 1) as f64 - phase as f64 / PHASES as f64;
            let angle = PI * x;
            let window = angle / HALF as f64;
            let taper = 0.42 + 0.5 * window.cos() + 0.08 * (2.0 * window).cos();
            let sinc = if x == 0.0 { cutoff } else { (angle * cutoff).sin() / angle };
            *weight = (taper * sinc) as f32;
            sum += *weight;
        }
        for weight in &mut weights { *weight /= sum; }
        weights
    }).collect()
}

struct Resampler {
    rate: u32,
    phases: Vec<[f32; TAPS]>,
    // Mirror the ring so that each convolution reads one contiguous slice.
    ring: [f32; TAPS * 2],
    received: u64,
    next_tick: u64,
}

impl Resampler {
    fn new(rate: u32) -> Self {
        Self { rate, phases: kernels(rate), ring: [0.0; TAPS * 2], received: 0, next_tick: 0 }
    }

    fn push(&mut self, sample: f32, output: &mut Wave, worker: &Worker) -> Result<(), SpeechError> {
        let index = (self.received % TAPS as u64) as usize;
        self.ring[index] = sample;
        self.ring[index + TAPS] = sample;
        self.received += 1;
        let samples = &self.ring[index + 1..index + 1 + TAPS];
        while self.next_tick / OUTPUT_RATE + (HALF as u64) < self.received {
            let phase = (self.next_tick % OUTPUT_RATE) * PHASES as u64 / OUTPUT_RATE;
            let value = samples.iter().zip(&self.phases[phase as usize])
                .map(|(sample, weight)| sample * weight).sum::<f32>();
            output.write(value, worker)?;
            self.next_tick += u64::from(self.rate);
        }
        Ok(())
    }
}

/// RIFF stores the chunk length minus its first eight bytes in a u32. The WAV
/// header consumes 36 bytes of that range. Never wrap or finalize a partial file.
struct Wave {
    writer: BufWriter<File>,
    data_bytes: u32,
}

impl Wave {
    fn new(path: &Path) -> Result<Self, SpeechError> {
        let file = OpenOptions::new().write(true).create_new(true).open(path).map_err(SpeechError::io)?;
        let mut writer = BufWriter::with_capacity(64 * 1024, file);
        writer.write_all(&[0; 44]).map_err(SpeechError::io)?;
        Ok(Self { writer, data_bytes: 0 })
    }

    fn write(&mut self, value: f32, worker: &Worker) -> Result<(), SpeechError> {
        if self.data_bytes.is_multiple_of(8192) && worker.job.is_cancelled() {
            return Err(SpeechError::cancelled());
        }
        if !value.is_finite() {
            return Err(SpeechError::new("invalidAudio", "The decoded audio contains non-finite samples."));
        }
        if self.data_bytes > u32::MAX - 38 {
            return Err(SpeechError::new("audioTooLong", "This recording exceeds the RIFF WAV size supported by SAPI."));
        }
        let sample = (value.clamp(-1.0, 1.0) * if value < 0.0 { 32768.0 } else { 32767.0 }).round() as i16;
        self.writer.write_all(&sample.to_le_bytes()).map_err(SpeechError::io)?;
        self.data_bytes += 2;
        Ok(())
    }

    fn finish(mut self) -> Result<f64, SpeechError> {
        if self.data_bytes == 0 {
            return Err(SpeechError::new("invalidAudio", "The saved recording has no decodable samples."));
        }
        let mut header = [0_u8; 44];
        header[..4].copy_from_slice(b"RIFF");
        header[4..8].copy_from_slice(&(self.data_bytes + 36).to_le_bytes());
        header[8..16].copy_from_slice(b"WAVEfmt ");
        header[16..20].copy_from_slice(&16_u32.to_le_bytes());
        header[20..22].copy_from_slice(&1_u16.to_le_bytes());
        header[22..24].copy_from_slice(&1_u16.to_le_bytes());
        header[24..28].copy_from_slice(&SAMPLE_RATE.to_le_bytes());
        header[28..32].copy_from_slice(&(SAMPLE_RATE * 2).to_le_bytes());
        header[32..34].copy_from_slice(&2_u16.to_le_bytes());
        header[34..36].copy_from_slice(&16_u16.to_le_bytes());
        header[36..40].copy_from_slice(b"data");
        header[40..].copy_from_slice(&self.data_bytes.to_le_bytes());
        self.writer.rewind().map_err(SpeechError::io)?;
        self.writer.write_all(&header).map_err(SpeechError::io)?;
        self.writer.flush().map_err(SpeechError::io)?;
        let length = self.writer.get_ref().metadata().map_err(SpeechError::io)?.len();
        if length != u64::from(self.data_bytes) + 44 {
            return Err(SpeechError::new("stagingFailed", "The normalized WAV was not written completely."));
        }
        Ok(f64::from(self.data_bytes) / f64::from(SAMPLE_RATE * 2))
    }
}

pub(super) struct Converter {
    spec: SignalSpec,
    filter: Option<Resampler>,
    output: Wave,
}

impl Converter {
    pub(super) fn new(spec: SignalSpec, path: &Path) -> Result<Self, SpeechError> {
        if spec.rate == 0 || spec.channels.count() == 0 {
            return Err(SpeechError::new("invalidAudio", "The decoded stream has no valid audio format."));
        }
        let filter = (spec.rate != SAMPLE_RATE).then(|| Resampler::new(spec.rate));
        Ok(Self { spec, filter, output: Wave::new(path)? })
    }

    pub(super) fn packet(&mut self, decoded: AudioBufferRef<'_>, worker: &Worker) -> Result<(), SpeechError> {
        if *decoded.spec() != self.spec {
            return Err(SpeechError::new("invalidAudio", "The recording changed sample rate or channel layout midstream."));
        }
        if decoded.frames() == 0 { return Ok(()); }
        match decoded {
            AudioBufferRef::U8(buf) => self.mix(buf.as_ref(), worker),
            AudioBufferRef::U16(buf) => self.mix(buf.as_ref(), worker),
            AudioBufferRef::U24(buf) => self.mix(buf.as_ref(), worker),
            AudioBufferRef::U32(buf) => self.mix(buf.as_ref(), worker),
            AudioBufferRef::S8(buf) => self.mix(buf.as_ref(), worker),
            AudioBufferRef::S16(buf) => self.mix(buf.as_ref(), worker),
            AudioBufferRef::S24(buf) => self.mix(buf.as_ref(), worker),
            AudioBufferRef::S32(buf) => self.mix(buf.as_ref(), worker),
            AudioBufferRef::F32(buf) => self.mix(buf.as_ref(), worker),
            AudioBufferRef::F64(buf) => self.mix(buf.as_ref(), worker),
        }
    }

    fn mix<S: Sample + IntoSample<f32>>(&mut self, buffer: &AudioBuffer<S>, worker: &Worker) -> Result<(), SpeechError> {
        let planes = buffer.planes();
        let channels = planes.planes();
        for frame in 0..buffer.frames() {
            if frame.is_multiple_of(4096) && worker.job.is_cancelled() {
                return Err(SpeechError::cancelled());
            }
            let sample = channels.iter().map(|channel| -> f32 { channel[frame].into_sample() }).sum::<f32>()
                / channels.len() as f32;
            match &mut self.filter {
                Some(filter) => filter.push(sample, &mut self.output, worker)?,
                None => self.output.write(sample, worker)?,
            }
        }
        Ok(())
    }

    pub(super) fn finish(mut self, worker: &Worker) -> Result<f64, SpeechError> {
        // Complete the right half of the last window without extending the recording.
        if let Some(filter) = &mut self.filter {
            for _ in 0..HALF { filter.push(0.0, &mut self.output, worker)?; }
        }
        self.output.finish()
    }
}
