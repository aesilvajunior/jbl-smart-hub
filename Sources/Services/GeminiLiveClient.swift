import AVFoundation
import Foundation

/// Cliente WebSocket nativo para a Gemini Live API (áudio bidirecional em tempo real: 16 kHz PCM in / 24 kHz PCM out).
@MainActor
final class GeminiLiveClient: ObservableObject {
    @Published private(set) var isConnected: Bool = false
    @Published private(set) var isSpeaking: Bool = false
    @Published private(set) var audioLevel: Float = 0.0
    @Published private(set) var liveCaption: String = ""

    private var webSocketTask: URLSessionWebSocketTask?
    private let audioEngine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private var isEngineConfigured = false
    private var isTapInstalled = false
    private var setupComplete = false
    private var speakingResetWorkItem: DispatchWorkItem?

    var onToolCall: ((String, String, [String: Any]) async -> String)?
    var onDisconnected: ((String?) -> Void)?
    var onSpeakingChanged: ((Bool) -> Void)?

    private let outputFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 24000,
        channels: 1,
        interleaved: false
    )!

    func connect(
        apiKey: String,
        model: String,
        voiceName: String,
        systemInstruction: String,
        tools: [[String: Any]]
    ) {
        disconnect(notify: false)

        guard let encodedKey = apiKey.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent?key=\(encodedKey)") else {
            onDisconnected?("Chave de API inválida.")
            return
        }

        let task = URLSession.shared.webSocketTask(with: url)
        self.webSocketTask = task
        self.setupComplete = false
        self.liveCaption = ""
        task.resume()

        sendSetup(model: model, voiceName: voiceName, systemInstruction: systemInstruction, tools: tools)
        receiveLoop()
    }

    func sendText(_ text: String) {
        guard setupComplete, let task = webSocketTask else { return }
        let payload: [String: Any] = [
            "realtimeInput": ["text": text]
        ]
        sendJSON(payload, on: task)
    }

    func disconnect(notify: Bool = true) {
        speakingResetWorkItem?.cancel()
        speakingResetWorkItem = nil
        setupComplete = false

        if isTapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            isTapInstalled = false
        }
        if playerNode.isPlaying {
            playerNode.stop()
        }
        if audioEngine.isRunning {
            audioEngine.stop()
        }

        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil

        let wasSpeaking = isSpeaking
        isConnected = false
        isSpeaking = false
        audioLevel = 0.0
        if wasSpeaking { onSpeakingChanged?(false) }
        if notify { onDisconnected?(nil) }
    }

    // MARK: - WebSocket Protocol

    private func sendSetup(model: String, voiceName: String, systemInstruction: String, tools: [[String: Any]]) {
        guard let task = webSocketTask else { return }
        let setupPayload: [String: Any] = [
            "setup": [
                "model": "models/\(model)",
                "generationConfig": [
                    "responseModalities": ["AUDIO"],
                    "speechConfig": [
                        "voiceConfig": [
                            "prebuiltVoiceConfig": ["voiceName": voiceName]
                        ]
                    ]
                ],
                "outputAudioTranscription": [String: Any](),
                "systemInstruction": [
                    "parts": [["text": systemInstruction]]
                ],
                "tools": tools
            ]
        ]
        sendJSON(setupPayload, on: task)
    }

    private func sendJSON(_ object: [String: Any], on task: URLSessionWebSocketTask) {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let str = String(data: data, encoding: .utf8) else { return }
        task.send(.string(str)) { error in
            if let error {
                print("[GeminiLiveClient] Erro ao enviar JSON: \(error.localizedDescription)")
            }
        }
    }

    private func receiveLoop() {
        webSocketTask?.receive { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch result {
                case .success(let message):
                    switch message {
                    case .string(let text):
                        await self.handleServerText(text)
                    case .data(let data):
                        if let text = String(data: data, encoding: .utf8) {
                            await self.handleServerText(text)
                        }
                    @unknown default:
                        break
                    }
                    if self.webSocketTask != nil {
                        self.receiveLoop()
                    }
                case .failure(let error):
                    let msg = error.localizedDescription
                    self.disconnect(notify: false)
                    self.onDisconnected?(msg)
                }
            }
        }
    }

    private func handleServerText(_ text: String) async {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }

        if json["setupComplete"] != nil {
            setupComplete = true
            isConnected = true
            startAudioIO()
            return
        }

        if let serverContent = json["serverContent"] as? [String: Any] {
            if (serverContent["interrupted"] as? Bool) == true {
                playerNode.stop()
                liveCaption = ""
                if isSpeaking {
                    isSpeaking = false
                    onSpeakingChanged?(false)
                }
                return
            }

            if let outTrans = serverContent["outputTranscription"] as? [String: Any],
               let chunk = outTrans["text"] as? String {
                liveCaption += chunk
            }

            if let modelTurn = serverContent["modelTurn"] as? [String: Any],
               let parts = modelTurn["parts"] as? [[String: Any]] {
                for part in parts {
                    if let inline = part["inlineData"] as? [String: Any],
                       let mime = inline["mimeType"] as? String,
                       mime.hasPrefix("audio/pcm"),
                       let b64 = inline["data"] as? String,
                       let pcmData = Data(base64Encoded: b64) {
                        schedulePCM24kPlayback(pcmData)
                    }
                }
            }

            if (serverContent["turnComplete"] as? Bool) == true {
                liveCaption = ""
            }
        }

        if let toolCall = json["toolCall"] as? [String: Any],
           let calls = toolCall["functionCalls"] as? [[String: Any]] {
            var responses: [[String: Any]] = []
            for call in calls {
                let id = (call["id"] as? String) ?? UUID().uuidString
                let name = (call["name"] as? String) ?? ""
                let args = (call["args"] as? [String: Any]) ?? [:]
                let result = await (onToolCall?(id, name, args) ?? "ok")
                responses.append([
                    "id": id,
                    "name": name,
                    "response": ["result": result]
                ])
            }
            if let task = webSocketTask {
                sendJSON(["toolResponse": ["functionResponses": responses]], on: task)
            }
        }
    }

    // MARK: - Audio I/O (16 kHz PCM capture + 24 kHz PCM playback)

    private func startAudioIO() {
        if !isEngineConfigured {
            audioEngine.attach(playerNode)
            audioEngine.connect(playerNode, to: audioEngine.mainMixerNode, format: outputFormat)
            isEngineConfigured = true
        }

        let inputNode = audioEngine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0 else { return }

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: 16000,
            channels: 1,
            interleaved: true
        ), let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else { return }

        if isTapInstalled {
            inputNode.removeTap(onBus: 0)
            isTapInstalled = false
        }

        let wsTask = webSocketTask
        inputNode.installTap(onBus: 0, bufferSize: 2048, format: inputFormat) { [weak self] buffer, _ in
            let level = GeminiLiveClient.rms(of: buffer)
            Task { @MainActor [weak self] in
                guard let self, !self.isSpeaking else { return }
                self.audioLevel = level
            }

            let ratio = 16000.0 / inputFormat.sampleRate
            let outCapacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 16
            guard let outBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else { return }

            var error: NSError?
            var consumed = false
            converter.convert(to: outBuffer, error: &error) { _, outStatus in
                if consumed {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                consumed = true
                outStatus.pointee = .haveData
                return buffer
            }

            if error == nil, outBuffer.frameLength > 0, let int16Ptr = outBuffer.int16ChannelData?[0] {
                let byteCount = Int(outBuffer.frameLength) * 2
                let data = Data(bytes: int16Ptr, count: byteCount)
                let b64 = data.base64EncodedString()
                let payload: [String: Any] = [
                    "realtimeInput": [
                        "audio": [
                            "mimeType": "audio/pcm;rate=16000",
                            "data": b64
                        ]
                    ]
                ]
                if let jsonData = try? JSONSerialization.data(withJSONObject: payload),
                   let str = String(data: jsonData, encoding: .utf8) {
                    wsTask?.send(.string(str)) { _ in }
                }
            }
        }
        isTapInstalled = true

        audioEngine.prepare()
        do {
            try audioEngine.start()
            if !playerNode.isPlaying {
                playerNode.play()
            }
        } catch {
            print("[GeminiLiveClient] Falha ao iniciar AVAudioEngine: \(error)")
        }
    }

    private func schedulePCM24kPlayback(_ pcmData: Data) {
        let sampleCount = pcmData.count / 2
        guard sampleCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: AVAudioFrameCount(sampleCount)),
              let dst = buffer.floatChannelData?[0] else { return }

        buffer.frameLength = AVAudioFrameCount(sampleCount)
        var sumSq: Float = 0

        pcmData.withUnsafeBytes { raw in
            guard let samples = raw.bindMemory(to: Int16.self).baseAddress else { return }
            for i in 0..<sampleCount {
                let f = Float(samples[i]) / 32768.0
                dst[i] = f
                sumSq += f * f
            }
        }

        let rmsVal = min(1.0, sqrt(sumSq / Float(sampleCount)) * 5.5)
        audioLevel = rmsVal

        if !isSpeaking {
            isSpeaking = true
            onSpeakingChanged?(true)
        }

        if !playerNode.isPlaying {
            playerNode.play()
        }
        playerNode.scheduleBuffer(buffer)

        speakingResetWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isSpeaking = false
                self.audioLevel = 0.0
                self.onSpeakingChanged?(false)
            }
        }
        speakingResetWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: work)
    }

    nonisolated private static func rms(of buffer: AVAudioPCMBuffer) -> Float {
        guard let ch = buffer.floatChannelData?[0] else { return 0 }
        let len = Int(buffer.frameLength)
        guard len > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<len { sum += ch[i] * ch[i] }
        return min(1.0, sqrt(sum / Float(len)) * 6.5)
    }
}
