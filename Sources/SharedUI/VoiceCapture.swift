import AVFoundation
import Foundation
import Speech

/// Voice quick-add: on-device speech recognition (when the device/locale
/// supports it) feeding the same NL parser as typing. Permission is asked
/// in-context (the mic button itself); denial or an unavailable recognizer
/// degrades to a plain-language unavailable state — typing always works.
@MainActor
public final class VoiceCapture: ObservableObject {
    @Published public private(set) var isRecording = false
    @Published public private(set) var statusText: String?
    @Published public private(set) var onDevice = false

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en_US"))
    private let engine = AVAudioEngine()
    private var recognitionTask: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var onPartial: ((String) -> Void)?

    public init() {
        refreshAvailability()
    }

    public func refreshAvailability() {
        if let recognizer {
            onDevice = recognizer.supportsOnDeviceRecognition
        }
    }

    public var isAvailable: Bool { recognizer?.isAvailable ?? false }

    /// Starts or stops listening. `onPartial` receives live transcript text.
    public func toggle(onPartial: @escaping (String) -> Void) async {
        if isRecording {
            stop()
            return
        }
        guard let recognizer, recognizer.isAvailable else {
            statusText = "Voice isn't available for this language on this device. Type instead."
            return
        }
        guard await requestPermissions() else {
            statusText = "Microphone/speech permission was denied. Enable it in system Settings, or type instead."
            return
        }
        statusText = nil
        self.onPartial = onPartial
        start(recognizer: recognizer)
    }

    public func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        request?.endAudio()
        recognitionTask?.cancel()
        request = nil
        recognitionTask = nil
        isRecording = false
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    private func requestPermissions() async -> Bool {
        // Speech authorization.
        let speechStatus = SFSpeechRecognizer.authorizationStatus()
        if speechStatus == .notDetermined {
            let granted = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status == .authorized)
                }
            }
            if !granted { return false }
        } else if speechStatus != .authorized {
            return false
        }
        // Microphone authorization (platform spelling differs slightly).
        #if os(iOS)
        let micGranted = await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
        return micGranted
        #else
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            return await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    continuation.resume(returning: granted)
                }
            }
        }
        return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        #endif
    }

    private func start(recognizer: SFSpeechRecognizer) {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
        try? session.setActive(true, options: .notifyOthersOnDeactivation)
        #endif
        let newRequest = SFSpeechAudioBufferRecognitionRequest()
        newRequest.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            newRequest.requiresOnDeviceRecognition = true
        }
        self.request = newRequest

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            self?.request?.append(buffer)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            statusText = "Couldn't start the microphone. Type instead."
            isRecording = false
            return
        }
        isRecording = true
        recognitionTask = recognizer.recognitionTask(with: newRequest) { [weak self] result, error in
            guard let self else { return }
            if let result {
                let text = result.bestTranscription.formattedString
                Task { @MainActor in self.onPartial?(text) }
            }
            if error != nil || (result?.isFinal ?? false) {
                Task { @MainActor in if self.isRecording { self.stop() } }
            }
        }
    }
}
