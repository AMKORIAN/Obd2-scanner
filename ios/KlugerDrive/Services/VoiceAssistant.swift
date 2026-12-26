import AVFoundation
@preconcurrency import Speech
import SwiftUI

/// Push-to-talk listening. The words go to VoiceCommand; the app does the rest.
@MainActor @Observable final class VoiceAssistant {
    enum State: Equatable { case idle, listening, thinking, answered(String), failed(String) }
    private(set) var state = State.idle
    private(set) var heard = ""
    private(set) var level = 0.0
    @ObservationIgnored var onCommand: ((String) async -> String)?
    @ObservationIgnored var onSpeak: ((String) -> Void)?
    @ObservationIgnored private var engine = AVAudioEngine()
    @ObservationIgnored private var starting = false
    /// Called with true just before the microphone opens and false once it closes.
    @ObservationIgnored var onMicrophone: ((Bool) -> Void)?
    @ObservationIgnored private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-AU"))
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    @ObservationIgnored private var silence: Task<Void, Never>?
    @ObservationIgnored private var closing: Task<Void, Never>?

    var visible: Bool { state != .idle }

    func toggle() { if state == .listening { finish() } else { Task { await listen() } } }

    func listen() async {
        guard !starting, state != .listening else { return }
        starting = true
        defer { starting = false }
        closing?.cancel()
        let speech = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { @Sendable in c.resume(returning: $0) } }
        guard speech == .authorized, await AVAudioApplication.requestRecordPermission() else {
            show(.failed("Allow the microphone and speech recognition in iPhone Settings to use voice.")); return
        }
        guard let recognizer, recognizer.isAvailable else { show(.failed("Voice needs a mobile signal right now.")); return }
        cleanup()
        heard = ""
        onMicrophone?(true)
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
            try s.setActive(true, options: .notifyOthersOnDeactivation)
            let r = SFSpeechAudioBufferRecognitionRequest()
            r.shouldReportPartialResults = true
            r.contextualStrings = ["Kluger", "navigate to", "servo", "take me home"]
            request = r
            // A fresh engine picks up the microphone's current format; a reused one can hold a stale one and crash.
            engine = AVAudioEngine()
            let input = engine.inputNode, format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0 else { throw OBDError("No microphone") }
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable [weak self] b, _ in
                r.append(b)
                guard let d = b.floatChannelData?[0] else { return }
                var sum: Float = 0
                for i in 0..<Int(b.frameLength) { sum += d[i] * d[i] }
                let v = Double(min(1, (sum / Float(max(1, b.frameLength))).squareRoot() * 12))
                Task { @MainActor in self?.level = v }
            }
            engine.prepare()
            try engine.start()
            state = .listening
            task = recognizer.recognitionTask(with: r) { @Sendable [weak self] res, err in
                let text = res?.bestTranscription.formattedString, final = res?.isFinal ?? false
                Task { @MainActor in
                    guard let self, self.state == .listening else { return }
                    if let text { self.heard = text; self.waitForSilence(1.4) }
                    if final || err != nil { self.finish() }
                }
            }
            waitForSilence(5)
        } catch { cleanup(); onMicrophone?(false); show(.failed("The microphone isn't available.")) }
    }

    private func waitForSilence(_ s: Double) {
        silence?.cancel()
        silence = Task { [weak self] in try? await Task.sleep(for: .seconds(s)); if !Task.isCancelled { self?.finish() } }
    }

    private func finish() {
        guard state == .listening else { return }
        cleanup()
        run(heard)
    }

    func run(_ text: String) {
        guard !text.isEmpty else { show(.failed("I didn't catch that.")); return }
        heard = text; state = .thinking
        Task {
            let a = await onCommand?(text) ?? ""
            if a.isEmpty { dismiss() } else { onSpeak?(a); show(.answered(a)) }
        }
    }

    private func show(_ s: State) {
        state = s
        closing?.cancel()
        closing = Task { [weak self] in try? await Task.sleep(for: .seconds(5)); if !Task.isCancelled { self?.state = .idle } }
    }
    func dismiss() { cleanup(); state = .idle }

    private func cleanup() {
        silence?.cancel()
        // Touching the microphone when nothing was recording would interrupt the music.
        guard request != nil else { return }
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio(); request = nil
        task?.cancel(); task = nil
        level = 0
        onMicrophone?(false)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
