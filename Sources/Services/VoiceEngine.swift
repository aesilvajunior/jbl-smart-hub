import AVFoundation
import Foundation
import Speech

enum ListeningMode: Equatable {
    case stopped
    case wakeWord
    case activeCommand
}

@MainActor
final class VoiceEngine: ObservableObject {
    @Published private(set) var mode: ListeningMode = .stopped
    @Published private(set) var liveTranscript: String = ""
    @Published private(set) var audioLevel: Float = 0.0
    @Published private(set) var permissionError: String? = nil

    private let audioEngine = AVAudioEngine()
    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?

    private var silenceTimer: Timer?
    private var rollingRestartTimer: Timer?
    private var isTapInstalled = false

    private var wakeWords: [String] = []
    private var capturedCommandBuffer: String = ""
    private var wakeWordTriggeredInCurrentTask = false

    var onWakeWordDetected: (() -> Void)?
    var onCommandCaptured: ((String) -> Void)?

    func requestPermissions() async -> Bool {
        let micGranted = await AVAudioApplication.requestRecordPermission()
        if !micGranted {
            permissionError = "Permissão de microfone negada. Ative em Ajustes > JBL Smart Hub."
            return false
        }

        let speechStatus: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }

        guard speechStatus == .authorized else {
            permissionError = "Permissão de Reconhecimento de Fala negada. Ative em Ajustes > Privacidade."
            return false
        }

        permissionError = nil
        return true
    }

    func startWakeWordListening(localeIdentifier: String, wakeWords: [String]) {
        self.wakeWords = wakeWords.map { Self.normalize($0) }.filter { !$0.isEmpty }
        stopInternal()
        mode = .wakeWord
        liveTranscript = ""
        wakeWordTriggeredInCurrentTask = false
        startRecognitionSession(localeIdentifier: localeIdentifier, isCommandMode: false)
    }

    func startCommandListening(localeIdentifier: String, initialText: String = "") {
        stopInternal()
        mode = .activeCommand
        liveTranscript = initialText
        capturedCommandBuffer = initialText
        startRecognitionSession(localeIdentifier: localeIdentifier, isCommandMode: true)
        scheduleSilenceTimeout(seconds: initialText.isEmpty ? 5.5 : 2.0)
    }

    func stop() {
        stopInternal()
        mode = .stopped
        audioLevel = 0.0
    }

    private func stopInternal() {
        silenceTimer?.invalidate()
        silenceTimer = nil
        rollingRestartTimer?.invalidate()
        rollingRestartTimer = nil

        recognitionTask?.cancel()
        recognitionTask = nil

        recognitionRequest?.endAudio()
        recognitionRequest = nil

        if audioEngine.isRunning {
            audioEngine.stop()
        }
        if isTapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            isTapInstalled = false
        }
    }

    private func startRecognitionSession(localeIdentifier: String, isCommandMode: Bool) {
        let locale = Locale(identifier: localeIdentifier)
        let recognizer = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(locale: Locale(identifier: "pt-BR"))
        guard let recognizer, recognizer.isAvailable else {
            permissionError = "Reconhecimento de voz indisponível no momento."
            mode = .stopped
            return
        }
        self.speechRecognizer = recognizer

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        if #available(iOS 16.0, *) {
            request.addsPunctuation = isCommandMode
        }
        self.recognitionRequest = request

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else {
            permissionError = "Formato de entrada de áudio indisponível. Verifique a conexão Bluetooth."
            mode = .stopped
            return
        }

        if isTapInstalled {
            inputNode.removeTap(onBus: 0)
            isTapInstalled = false
        }

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            request.append(buffer)
            let level = VoiceEngine.calculateRMS(buffer: buffer)
            Task { @MainActor [weak self] in
                self?.audioLevel = level
            }
        }
        isTapInstalled = true

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            permissionError = "Falha ao iniciar o microfone: \(error.localizedDescription)"
            stop()
            return
        }

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self else { return }

                if let result {
                    let transcript = result.bestTranscription.formattedString
                    self.handleTranscriptUpdate(transcript, isFinal: result.isFinal)
                }

                if error != nil {
                    if self.mode == .wakeWord && !self.wakeWordTriggeredInCurrentTask {
                        // Reinicia silenciosamente o ciclo de escuta da palavra de ativação
                        self.restartWakeWordSoon(localeIdentifier: localeIdentifier)
                    } else if self.mode == .activeCommand {
                        self.finishCommandCapture()
                    }
                }
            }
        }

        // Apple limita tarefas de SFSpeechRecognizer a ~60s; renovamos aos 45s em modo wake word.
        if !isCommandMode {
            rollingRestartTimer = Timer.scheduledTimer(withTimeInterval: 45.0, repeats: false) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.mode == .wakeWord else { return }
                    self.startWakeWordListening(localeIdentifier: localeIdentifier, wakeWords: self.wakeWords)
                }
            }
        }
    }

    private func handleTranscriptUpdate(_ transcript: String, isFinal: Bool) {
        if mode == .wakeWord {
            let normalized = Self.normalize(transcript)
            for wake in wakeWords {
                if let range = normalized.range(of: wake) {
                    wakeWordTriggeredInCurrentTask = true
                    let remainder = String(normalized[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    onWakeWordDetected?()
                    if !remainder.isEmpty {
                        // O usuário já falou o comando logo após a wake word
                        capturedCommandBuffer = remainder
                        liveTranscript = remainder
                    }
                    return
                }
            }
        } else if mode == .activeCommand {
            let cleaned = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty {
                capturedCommandBuffer = cleaned
                liveTranscript = cleaned
                scheduleSilenceTimeout(seconds: 1.8)
            }
            if isFinal {
                finishCommandCapture()
            }
        }
    }

    private func scheduleSilenceTimeout(seconds: TimeInterval) {
        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.finishCommandCapture()
            }
        }
    }

    private func finishCommandCapture() {
        guard mode == .activeCommand else { return }
        let finalCommand = capturedCommandBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        stop()
        onCommandCaptured?(finalCommand)
    }

    private func restartWakeWordSoon(localeIdentifier: String) {
        stopInternal()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.mode == .wakeWord else { return }
            self.startWakeWordListening(localeIdentifier: localeIdentifier, wakeWords: self.wakeWords)
        }
    }

    private static func normalize(_ text: String) -> String {
        text
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated private static func calculateRMS(buffer: AVAudioPCMBuffer) -> Float {
        guard let channelData = buffer.floatChannelData?[0] else { return 0 }
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<frameLength {
            let sample = channelData[i]
            sum += sample * sample
        }
        let rms = sqrt(sum / Float(frameLength))
        return min(max(rms * 8.0, 0.0), 1.0)
    }
}
