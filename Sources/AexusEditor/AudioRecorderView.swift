import SwiftUI
import AppKit
import AVFoundation
import Speech
import UniformTypeIdentifiers
import AexusCore

// MARK: - Audio Formatting & Signal Helpers

/// Resolved UI display state for an inline `AudioRecorderView` block.
public enum AudioBlockDisplayState: Equatable, Sendable {
    case recording
    case playback
    case readyToRecord
    case missingAudio
}

/// Pure formatting and waveform math helpers for `AudioRecorderView`.
public enum AudioFormatting {
    /// Supported playback rate presets in cycle order.
    public static let playbackRates: [Float] = [1.0, 1.5, 2.0]

    /// Determines which UI state `AudioRecorderView` should render.
    /// Newly inserted audio blocks carry a placeholder `UUID` with `duration == 0` and no file on disk yet;
    /// those resolve to `.readyToRecord`, reserving `.missingAudio` strictly for recordings with `duration > 0`
    /// whose file cannot be located on disk.
    public static func resolveDisplayState(
        isRecording: Bool,
        attachmentId: UUID?,
        duration: TimeInterval,
        hasResolvedFile: Bool
    ) -> AudioBlockDisplayState {
        if isRecording {
            return .recording
        }
        if hasResolvedFile {
            return .playback
        }
        if attachmentId == nil || !(duration.isFinite && duration > 0) {
            return .readyToRecord
        }
        return .missingAudio
    }

    /// Formats a duration in seconds into `mm:ss` (or `h:mm:ss` for >= 1 hour).
    public static func formatDuration(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, !seconds.isNaN, seconds > 0 else {
            return "00:00"
        }
        let total = Int(seconds.rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    /// Maps an `AVAudioRecorder` average power decibel value (`-160...0`) to a normalized bar height (`0.08...1.0`).
    public static func normalizedMeterLevel(decibels: Float) -> Float {
        guard decibels.isFinite, !decibels.isNaN else { return 0.08 }
        let floorDb: Float = -55.0
        let clamped = max(floorDb, min(0.0, decibels))
        let linear = (clamped - floorDb) / abs(floorDb)
        return max(0.08, min(1.0, pow(linear, 1.35)))
    }

    /// Returns the next playback rate preset (`1x` -> `1.5x` -> `2x` -> `1x`).
    public static func nextPlaybackRate(after current: Float) -> Float {
        if current < 1.25 {
            return 1.5
        } else if current < 1.75 {
            return 2.0
        } else {
            return 1.0
        }
    }

    /// Formats a playback speed multiplier as `"1x"`, `"1.5x"`, or `"2x"`.
    public static func formatPlaybackRate(_ rate: Float) -> String {
        if abs(rate - 1.5) < 0.05 {
            return "1.5x"
        }
        let rounded = Int(rate.rounded())
        return "\(max(1, rounded))x"
    }

    /// Resamples or pads a waveform array to `targetCount` normalized bars (`0.08...1.0`).
    public static func resampleWaveform(_ samples: [Float], targetCount: Int) -> [Float] {
        guard targetCount > 0 else { return [] }
        guard !samples.isEmpty else {
            return Array(repeating: 0.14, count: targetCount)
        }
        if samples.count == targetCount {
            return samples.map { max(0.08, min(1.0, $0)) }
        }
        if samples.count < targetCount {
            var result = Array(repeating: Float(0.1), count: targetCount - samples.count)
            result.append(contentsOf: samples.map { max(0.08, min(1.0, $0)) })
            return result
        }
        let step = Double(samples.count) / Double(targetCount)
        return (0..<targetCount).map { idx in
            let start = Int(Double(idx) * step)
            let end = max(start + 1, min(samples.count, Int(Double(idx + 1) * step)))
            let slice = samples[start..<end]
            let peak = slice.max() ?? 0.1
            return max(0.08, min(1.0, peak))
        }
    }

    /// Generates a subtle deterministic placeholder waveform seeded by an attachment UUID.
    public static func placeholderWaveform(seed: UUID, barCount: Int = 36) -> [Float] {
        guard barCount > 0 else { return [] }
        let bytes = withUnsafeBytes(of: seed.uuid) { Array($0) }
        return (0..<barCount).map { i in
            let b = bytes[i % bytes.count]
            let phase = sin(Double(i) * 0.45 + Double(b) * 0.1)
            let raw = 0.25 + 0.55 * abs(phase) * (0.4 + Double(b) / 425.0)
            return Float(max(0.12, min(0.95, raw)))
        }
    }
}

// MARK: - Timer Wrapper (Clean Deinit Invalidation)

private final class SafeRepeatingTimer {
    private var timer: Timer?

    func start(interval: TimeInterval, block: @escaping () -> Void) {
        invalidate()
        let scheduled = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in
            block()
        }
        RunLoop.main.add(scheduled, forMode: .common)
        timer = scheduled
    }

    func invalidate() {
        timer?.invalidate()
        timer = nil
    }

    deinit {
        invalidate()
    }
}

// MARK: - Audio Engine Controller

@MainActor
private final class AudioBlockController: NSObject, ObservableObject {
    @Published var isRecording = false
    @Published var isRecordingPaused = false
    @Published var recordingElapsed: TimeInterval = 0
    @Published var liveSamples: [Float] = []

    @Published var isPlaying = false
    @Published var currentTime: TimeInterval = 0
    @Published var loadedDuration: TimeInterval = 0
    @Published var playbackRate: Float = 1.0
    @Published var staticWaveform: [Float] = []

    @Published var isTranscribing = false
    @Published var errorMessage: String?
    @Published var permissionDenied = false

    private var recorder: AVAudioRecorder?
    private var tempRecordingURL: URL?
    private var player: AVAudioPlayer?
    private var loadedFileURL: URL?
    private var recognitionTask: SFSpeechRecognitionTask?

    private let meterTimer = SafeRepeatingTimer()
    private let playbackTimer = SafeRepeatingTimer()

    func startRecording() {
        errorMessage = nil
        permissionDenied = false
        stopPlayback()

        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        switch status {
        case .authorized:
            beginAVAudioRecorder()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                Task { @MainActor in
                    guard let self else { return }
                    if granted {
                        self.beginAVAudioRecorder()
                    } else {
                        self.permissionDenied = true
                        self.errorMessage = "Microphone access was denied. Enable it in System Settings → Privacy & Security → Microphone."
                    }
                }
            }
        case .denied, .restricted:
            permissionDenied = true
            errorMessage = "Microphone access is disabled. Enable it in System Settings → Privacy & Security → Microphone."
        @unknown default:
            errorMessage = "Unable to verify microphone permission."
        }
    }

    private func beginAVAudioRecorder() {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("aexus-recording-\(UUID().uuidString).m4a")

        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44_100.0,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]

        do {
            let newRecorder = try AVAudioRecorder(url: tempURL, settings: settings)
            newRecorder.delegate = self
            newRecorder.isMeteringEnabled = true
            guard newRecorder.prepareToRecord(), newRecorder.record() else {
                errorMessage = "Could not start microphone recording. Check your audio input device."
                return
            }

            recorder = newRecorder
            tempRecordingURL = tempURL
            isRecording = true
            isRecordingPaused = false
            recordingElapsed = 0
            liveSamples = []

            meterTimer.start(interval: 0.06) { [weak self] in
                Task { @MainActor in
                    guard let self, let rec = self.recorder else { return }
                    if rec.isRecording {
                        rec.updateMeters()
                        let db = rec.averagePower(forChannel: 0)
                        let level = AudioFormatting.normalizedMeterLevel(decibels: db)
                        self.liveSamples.append(level)
                        if self.liveSamples.count > 120 {
                            self.liveSamples.removeFirst(self.liveSamples.count - 120)
                        }
                        self.recordingElapsed = rec.currentTime
                    }
                }
            }
        } catch {
            errorMessage = "Recording failed to start: \(error.localizedDescription)"
            cleanupTempFile()
        }
    }

    func togglePauseRecording() {
        guard let recorder, isRecording else { return }
        if isRecordingPaused {
            if recorder.record() {
                isRecordingPaused = false
            }
        } else {
            recorder.pause()
            isRecordingPaused = true
        }
    }

    func stopAndSaveRecording(
        noteId: UUID,
        attachmentStore: AttachmentStore
    ) -> (attachment: Attachment, duration: TimeInterval, fileURL: URL)? {
        guard let recorder, let tempURL = tempRecordingURL else { return nil }
        let recordedDuration = max(recordingElapsed, recorder.currentTime)
        recorder.stop()
        meterTimer.invalidate()

        self.recorder = nil
        self.isRecording = false
        self.isRecordingPaused = false

        defer { cleanupTempFile() }

        do {
            let data = try Data(contentsOf: tempURL)
            guard !data.isEmpty else {
                errorMessage = "Recording produced no audio data."
                return nil
            }

            var finalDuration = recordedDuration
            if let probePlayer = try? AVAudioPlayer(data: data), probePlayer.duration > 0 {
                finalDuration = probePlayer.duration
            }

            let filename = "Recording-\(Self.recordingFilenameFormatter.string(from: Date())).m4a"

            let saved = try attachmentStore.saveData(
                data,
                noteId: noteId,
                filename: filename,
                kind: .audio,
                mimeType: "audio/mp4",
                utTypeIdentifier: UTType.mpeg4Audio.identifier
            )
            let savedURL = attachmentStore.fileURL(for: saved)
            if !liveSamples.isEmpty {
                staticWaveform = AudioFormatting.resampleWaveform(liveSamples, targetCount: 36)
            } else {
                staticWaveform = AudioFormatting.placeholderWaveform(seed: saved.id)
            }
            loadedDuration = finalDuration
            currentTime = 0
            loadedFileURL = savedURL
            return (saved, finalDuration, savedURL)
        } catch {
            errorMessage = "Could not save audio recording: \(error.localizedDescription)"
            return nil
        }
    }

    private static let recordingFilenameFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()

    func cancelRecording() {
        recorder?.stop()
        meterTimer.invalidate()
        recorder = nil
        isRecording = false
        isRecordingPaused = false
        recordingElapsed = 0
        liveSamples = []
        cleanupTempFile()
    }

    func loadAudioIfNeeded(url: URL, seed: UUID, fallbackDuration: TimeInterval) {
        if loadedFileURL == url && player != nil {
            return
        }
        let isSameFile = (loadedFileURL == url)
        loadedFileURL = url
        if !isSameFile || staticWaveform.isEmpty {
            staticWaveform = AudioFormatting.placeholderWaveform(seed: seed)
        }
        do {
            let audioPlayer = try AVAudioPlayer(contentsOf: url)
            audioPlayer.delegate = self
            audioPlayer.enableRate = true
            audioPlayer.rate = playbackRate
            audioPlayer.prepareToPlay()
            player = audioPlayer
            loadedDuration = audioPlayer.duration > 0 ? audioPlayer.duration : fallbackDuration
            currentTime = 0
            errorMessage = nil
        } catch {
            player = nil
            loadedDuration = fallbackDuration
            errorMessage = "Audio file could not be loaded."
        }
    }

    func togglePlayback(url: URL, seed: UUID, fallbackDuration: TimeInterval) {
        errorMessage = nil
        if player == nil || loadedFileURL != url {
            loadAudioIfNeeded(url: url, seed: seed, fallbackDuration: fallbackDuration)
        }
        guard let player else { return }

        if isPlaying {
            player.pause()
            isPlaying = false
            playbackTimer.invalidate()
        } else {
            if player.currentTime >= max(0, player.duration - 0.05) {
                player.currentTime = 0
                currentTime = 0
            }
            player.enableRate = true
            player.rate = playbackRate
            if player.play() {
                isPlaying = true
                playbackTimer.start(interval: 0.05) { [weak self] in
                    Task { @MainActor in
                        guard let self, let activePlayer = self.player else { return }
                        self.currentTime = activePlayer.currentTime
                        if !activePlayer.isPlaying && self.isPlaying {
                            self.isPlaying = false
                            self.playbackTimer.invalidate()
                        }
                    }
                }
            } else {
                errorMessage = "Audio playback failed to start."
            }
        }
    }

    func seek(to time: TimeInterval) {
        let clamped = max(0, min(time, max(loadedDuration, 0)))
        currentTime = clamped
        player?.currentTime = clamped
    }

    func cyclePlaybackRate() {
        let next = AudioFormatting.nextPlaybackRate(after: playbackRate)
        playbackRate = next
        if let player {
            player.enableRate = true
            player.rate = next
        }
    }

    func reloadForAttachmentChange(url: URL?, seed: UUID?, fallbackDuration: TimeInterval) {
        if let url, loadedFileURL == url, player != nil {
            return
        }
        stopPlayback()
        if let url, let seed {
            loadAudioIfNeeded(url: url, seed: seed, fallbackDuration: fallbackDuration)
        }
    }

    func stopPlayback() {
        player?.stop()
        player = nil
        loadedFileURL = nil
        isPlaying = false
        currentTime = 0
        playbackTimer.invalidate()
    }

    func transcribe(fileURL: URL, onUpdate: @escaping (String) -> Void) {
        errorMessage = nil
        recognitionTask?.cancel()
        recognitionTask = nil

        let handleAuthorized: () -> Void = { [weak self] in
            guard let self else { return }
            guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else {
                self.isTranscribing = false
                self.errorMessage = "Speech recognition is not currently available for this locale."
                return
            }

            self.isTranscribing = true
            let request = SFSpeechURLRecognitionRequest(url: fileURL)
            request.shouldReportPartialResults = true

            self.recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
                Task { @MainActor in
                    guard let self else { return }
                    if let result {
                        let text = result.bestTranscription.formattedString
                        if !text.isEmpty {
                            onUpdate(text)
                        }
                        if result.isFinal {
                            self.isTranscribing = false
                            self.recognitionTask = nil
                        }
                    }
                    if let error {
                        self.isTranscribing = false
                        self.recognitionTask = nil
                        let nsError = error as NSError
                        if nsError.code != 216 && nsError.code != 301 {
                            self.errorMessage = "Transcription unavailable: \(error.localizedDescription)"
                        }
                    }
                }
            }
        }

        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            handleAuthorized()
        case .notDetermined:
            SFSpeechRecognizer.requestAuthorization { [weak self] status in
                Task { @MainActor in
                    guard let self else { return }
                    if status == .authorized {
                        handleAuthorized()
                    } else {
                        self.errorMessage = "Speech recognition permission was denied."
                    }
                }
            }
        case .denied, .restricted:
            errorMessage = "Speech recognition is disabled in System Settings → Privacy & Security → Speech Recognition."
        @unknown default:
            errorMessage = "Speech recognition is unavailable."
        }
    }

    func cancelTranscription() {
        recognitionTask?.cancel()
        recognitionTask = nil
        isTranscribing = false
    }

    func cleanup() {
        meterTimer.invalidate()
        playbackTimer.invalidate()
        recorder?.stop()
        recorder = nil
        isRecording = false
        isRecordingPaused = false
        player?.stop()
        player = nil
        isPlaying = false
        recognitionTask?.cancel()
        recognitionTask = nil
        isTranscribing = false
        cleanupTempFile()
    }

    private func cleanupTempFile() {
        if let url = tempRecordingURL {
            try? FileManager.default.removeItem(at: url)
            tempRecordingURL = nil
        }
    }
}

extension AudioBlockController: AVAudioRecorderDelegate {
    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        Task { @MainActor in
            self.errorMessage = error?.localizedDescription ?? "Audio encoding error occurred."
            self.cancelRecording()
        }
    }
}

extension AudioBlockController: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.isPlaying = false
            self.currentTime = 0
            self.playbackTimer.invalidate()
        }
    }
}

// MARK: - AudioRecorderView

/// Apple Notes-inspired inline voice recording, playback, and Speech transcription card.
public struct AudioRecorderView: View {
    public let noteId: UUID
    @Binding public var attachmentId: UUID?
    @Binding public var duration: TimeInterval
    @Binding public var transcript: String?
    public let attachmentStore: AttachmentStore
    public let isReadOnly: Bool
    public let onRecordingSaved: ((Attachment) -> Void)?
    public let onDeleteBlock: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var controller = AudioBlockController()

    @State private var autoTranscribeEnabled = false
    @State private var isTranscriptExpanded = false
    @State private var isScrubbing = false
    @State private var scrubPosition: TimeInterval = 0

    private let accentGold = Color(red: 0.898, green: 0.663, blue: 0.0)
    private let recordRed = Color(red: 1.0, green: 0.231, blue: 0.188)

    public init(
        noteId: UUID,
        attachmentId: Binding<UUID?>,
        duration: Binding<TimeInterval>,
        transcript: Binding<String?>,
        attachmentStore: AttachmentStore,
        isReadOnly: Bool = false,
        onRecordingSaved: ((Attachment) -> Void)? = nil,
        onDeleteBlock: (() -> Void)? = nil
    ) {
        self.noteId = noteId
        self._attachmentId = attachmentId
        self._duration = duration
        self._transcript = transcript
        self.attachmentStore = attachmentStore
        self.isReadOnly = isReadOnly
        self.onRecordingSaved = onRecordingSaved
        self.onDeleteBlock = onDeleteBlock
    }

    private var resolvedFile: ResolvedAttachmentFile? {
        guard let attachmentId else { return nil }
        return AttachmentStoreLocator.resolve(attachmentId: attachmentId, noteId: noteId, in: attachmentStore)
    }

    private var effectiveDuration: TimeInterval {
        max(controller.loadedDuration, duration)
    }

    private var cardBackground: Color {
        colorScheme == .dark
            ? Color(nsColor: .controlBackgroundColor)
            : Color(nsColor: .windowBackgroundColor)
    }

    private var borderColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.13) : Color.black.opacity(0.11)
    }

    public var body: some View {
        let currentFile = resolvedFile
        let displayState = AudioFormatting.resolveDisplayState(
            isRecording: controller.isRecording,
            attachmentId: attachmentId,
            duration: duration,
            hasResolvedFile: currentFile != nil
        )

        VStack(alignment: .leading, spacing: 10) {
            switch displayState {
            case .recording:
                recordingActiveView
            case .playback:
                if let currentFile {
                    playbackView(file: currentFile)
                } else {
                    readyToRecordView
                }
            case .readyToRecord:
                readyToRecordView
            case .missingAudio:
                missingAudioView
            }

            if let errorMessage = controller.errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.system(size: 12))
                    Text(errorMessage)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if controller.permissionDenied {
                        Button("Open Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }

            if shouldShowTranscriptSection {
                transcriptDrawer
            }
        }
        .padding(12)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(controller.isRecording ? recordRed.opacity(0.45) : borderColor, lineWidth: 1)
        )
        .padding(.vertical, 6)
        .onAppear {
            if let resolvedFile, let id = attachmentId {
                controller.loadAudioIfNeeded(url: resolvedFile.fileURL, seed: id, fallbackDuration: duration)
            }
            if let existing = transcript, !existing.isEmpty {
                isTranscriptExpanded = true
            }
        }
        .onChange(of: attachmentId) { _, newId in
            let resolved = newId.flatMap {
                AttachmentStoreLocator.resolve(attachmentId: $0, noteId: noteId, in: attachmentStore)
            }
            controller.reloadForAttachmentChange(
                url: resolved?.fileURL,
                seed: newId,
                fallbackDuration: duration
            )
        }
        .onDisappear {
            controller.cleanup()
        }
    }

    private var shouldShowTranscriptSection: Bool {
        controller.isTranscribing || (transcript?.isEmpty == false)
    }

    // MARK: - Idle / Ready to Record

    private var readyToRecordView: some View {
        HStack(spacing: 12) {
            Button {
                controller.startRecording()
            } label: {
                ZStack {
                    Circle()
                        .fill(recordRed.opacity(0.15))
                        .frame(width: 40, height: 40)
                    Circle()
                        .fill(recordRed)
                        .frame(width: 24, height: 24)
                    Image(systemName: "mic.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .buttonStyle(.plain)
            .disabled(isReadOnly)
            .help("Start Voice Recording")

            VStack(alignment: .leading, spacing: 2) {
                Text("Audio Recording")
                    .font(.system(size: 13.5, weight: .semibold))
                Text(isReadOnly ? "No recording captured" : "Click to record voice memo (.m4a)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if !isReadOnly {
                Toggle(isOn: $autoTranscribeEnabled) {
                    Label("Auto-Transcribe", systemImage: "waveform.badge.magnifyingglass")
                        .font(.system(size: 11.5))
                }
                .toggleStyle(.checkbox)
                .controlSize(.small)

                if let onDeleteBlock {
                    Button(role: .destructive, action: onDeleteBlock) {
                        Image(systemName: "trash")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Delete Audio Block")
                }
            }
        }
    }

    // MARK: - Live Recording View

    private var recordingActiveView: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Button {
                    finishRecording()
                } label: {
                    ZStack {
                        Circle()
                            .fill(recordRed.opacity(0.18))
                            .frame(width: 40, height: 40)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(recordRed)
                            .frame(width: 14, height: 14)
                    }
                }
                .buttonStyle(.plain)
                .help("Stop and Save Recording")

                Button {
                    controller.togglePauseRecording()
                } label: {
                    Image(systemName: controller.isRecordingPaused ? "record.circle" : "pause.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(accentGold)
                }
                .buttonStyle(.plain)
                .help(controller.isRecordingPaused ? "Resume Recording" : "Pause Recording")

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(controller.isRecordingPaused ? Color.orange : recordRed)
                            .frame(width: 7, height: 7)
                        Text(controller.isRecordingPaused ? "Paused" : "Recording…")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    Text(AudioFormatting.formatDuration(controller.recordingElapsed))
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("Cancel") {
                    controller.cancelRecording()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    finishRecording()
                } label: {
                    Text("Done")
                        .foregroundStyle(Color.black.opacity(0.88))
                }
                .buttonStyle(.borderedProminent)
                .tint(accentGold)
                .controlSize(.small)
            }

            let bars = AudioFormatting.resampleWaveform(controller.liveSamples, targetCount: 44)
            HStack(alignment: .center, spacing: 3) {
                ForEach(Array(bars.enumerated()), id: \.offset) { _, level in
                    Capsule()
                        .fill(controller.isRecordingPaused ? Color.secondary.opacity(0.4) : recordRed.opacity(0.85))
                        .frame(maxWidth: .infinity)
                        .frame(height: max(4, CGFloat(level) * 34))
                        .animation(.linear(duration: 0.06), value: level)
                }
            }
            .frame(height: 36)
            .padding(.horizontal, 6)
            .background(
                (colorScheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.04)),
                in: RoundedRectangle(cornerRadius: 8)
            )
        }
    }

    // MARK: - Playback View

    private func playbackView(file: ResolvedAttachmentFile) -> some View {
        let total = max(0.1, effectiveDuration)
        let displayedTime = isScrubbing ? scrubPosition : controller.currentTime
        let progress = max(0, min(1, displayedTime / total))
        let bars = controller.staticWaveform.isEmpty
            ? AudioFormatting.placeholderWaveform(seed: file.attachmentId)
            : controller.staticWaveform

        return VStack(spacing: 10) {
            HStack(spacing: 12) {
                Button {
                    controller.togglePlayback(url: file.fileURL, seed: file.attachmentId, fallbackDuration: duration)
                } label: {
                    ZStack {
                        Circle()
                            .fill(accentGold)
                            .frame(width: 38, height: 38)
                        Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Color.black.opacity(0.88))
                            .offset(x: controller.isPlaying ? 0 : 1)
                    }
                }
                .buttonStyle(.plain)
                .help(controller.isPlaying ? "Pause" : "Play")

                VStack(alignment: .leading, spacing: 2) {
                    Text(file.filename)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(AudioFormatting.formatDuration(displayedTime))
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.primary)
                        Text("/")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                        Text(AudioFormatting.formatDuration(effectiveDuration))
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Text("•")
                            .foregroundStyle(.tertiary)
                        Text(AttachmentStoreLocator.formatByteSize(file.byteSize))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                Button {
                    controller.cyclePlaybackRate()
                } label: {
                    Text(AudioFormatting.formatPlaybackRate(controller.playbackRate))
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(accentGold)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(accentGold.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Change playback speed")

                Button {
                    if controller.isTranscribing {
                        controller.cancelTranscription()
                    } else {
                        isTranscriptExpanded = true
                        controller.transcribe(fileURL: file.fileURL) { text in
                            transcript = text
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        if controller.isTranscribing {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "text.bubble")
                                .font(.system(size: 12))
                        }
                        Text(controller.isTranscribing ? "Listening…" : "Transcribe")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        (colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
                .help("Transcribe recording using Apple Speech")

                Menu {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([file.fileURL])
                    } label: {
                        Label("Reveal in Finder", systemImage: "folder")
                    }

                    if !isReadOnly {
                        Divider()
                        Button {
                            controller.stopPlayback()
                            controller.startRecording()
                        } label: {
                            Label("Re-Record", systemImage: "mic")
                        }

                        if let onDeleteBlock {
                            Divider()
                            Button(role: .destructive, action: onDeleteBlock) {
                                Label("Delete Recording", systemImage: "trash")
                            }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            VStack(spacing: 4) {
                GeometryReader { geo in
                    HStack(alignment: .center, spacing: 3) {
                        ForEach(Array(bars.enumerated()), id: \.offset) { idx, level in
                            let ratio = Double(idx) / Double(max(1, bars.count - 1))
                            Capsule()
                                .fill(ratio <= progress ? accentGold : Color.secondary.opacity(0.28))
                                .frame(maxWidth: .infinity)
                                .frame(height: max(4, CGFloat(level) * 26))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let pct = max(0, min(1, value.location.x / max(1, geo.size.width)))
                                isScrubbing = true
                                scrubPosition = pct * total
                            }
                            .onEnded { value in
                                let pct = max(0, min(1, value.location.x / max(1, geo.size.width)))
                                isScrubbing = false
                                controller.seek(to: pct * total)
                            }
                    )
                }
                .frame(height: 28)

                Slider(
                    value: Binding(
                        get: { isScrubbing ? scrubPosition : controller.currentTime },
                        set: { newValue in
                            scrubPosition = newValue
                            controller.seek(to: newValue)
                        }
                    ),
                    in: 0...total,
                    onEditingChanged: { editing in
                        isScrubbing = editing
                    }
                )
                .tint(accentGold)
                .controlSize(.mini)
            }
        }
    }

    // MARK: - Missing Audio Fallback

    private var missingAudioView: some View {
        HStack(spacing: 10) {
            Image(systemName: "waveform.slash")
                .font(.system(size: 18))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("Audio Recording Unavailable")
                    .font(.system(size: 13, weight: .semibold))
                Text("Duration: \(AudioFormatting.formatDuration(duration))")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !isReadOnly {
                Button("Record New") {
                    controller.startRecording()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if let onDeleteBlock {
                    Button(role: .destructive, action: onDeleteBlock) {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Collapsible Transcript

    private var transcriptDrawer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            DisclosureGroup(isExpanded: $isTranscriptExpanded) {
                VStack(alignment: .leading, spacing: 6) {
                    if let text = transcript, !text.isEmpty {
                        Text(text)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(
                                (colorScheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.035)),
                                in: RoundedRectangle(cornerRadius: 8)
                            )

                        HStack {
                            Spacer()
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(text, forType: .string)
                            } label: {
                                Label("Copy Transcript", systemImage: "doc.on.doc")
                                    .font(.system(size: 11))
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                        }
                    } else if controller.isTranscribing {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Transcribing audio…")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }
                .padding(.top, 4)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "text.alignleft")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(accentGold)
                    Text("Transcript")
                        .font(.system(size: 12, weight: .semibold))
                }
            }
        }
    }

    // MARK: - Helpers

    private func finishRecording() {
        guard let result = controller.stopAndSaveRecording(noteId: noteId, attachmentStore: attachmentStore) else {
            return
        }
        // Update SwiftUI bindings before invoking onRecordingSaved so host persistence/reloads flush the new state.
        attachmentId = result.attachment.id
        duration = result.duration
        transcript = nil
        controller.loadAudioIfNeeded(url: result.fileURL, seed: result.attachment.id, fallbackDuration: result.duration)
        onRecordingSaved?(result.attachment)

        if autoTranscribeEnabled {
            isTranscriptExpanded = true
            controller.transcribe(fileURL: result.fileURL) { text in
                transcript = text
            }
        }
    }
}
