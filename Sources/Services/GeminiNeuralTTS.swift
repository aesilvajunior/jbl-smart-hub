import AVFoundation
import Foundation

/// Sintetiza voz neural humana via Gemini 2.5 Flash TTS (24 kHz PCM -> WAV) e toca em A2DP HD na JBL Go 2.
@MainActor
final class GeminiNeuralTTS: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var isSpeaking: Bool = false
    @Published private(set) var outputLevel: Float = 0.0

    private var player: AVAudioPlayer?
    private var meterTimer: Timer?
    private var onFinished: (() -> Void)?

    func speak(text: String, apiKey: String, voiceName: String = "Aoede", completion: (() -> Void)? = nil) {
        stop()
        let clean = text
            .replacingOccurrences(of: "*", with: "")
            .replacingOccurrences(of: "#", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !clean.isEmpty, !apiKey.isEmpty else {
            completion?()
            return
        }

        self.onFinished = completion
        isSpeaking = true

        Task {
            do {
                let wavData = try await fetchGeminiTTSWav(text: clean, apiKey: apiKey, voiceName: voiceName)
                playWavData(wavData)
            } catch {
                print("[GeminiNeuralTTS] Erro TTS: \(error.localizedDescription)")
                finishPlayback()
            }
        }
    }

    func stop() {
        meterTimer?.invalidate()
        meterTimer = nil
        player?.stop()
        player = nil
        isSpeaking = false
        outputLevel = 0.0
        onFinished = nil
    }

    private func fetchGeminiTTSWav(text: String, apiKey: String, voiceName: String) async throws -> Data {
        guard let encodedKey = apiKey.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash-preview-tts:generateContent?key=\(encodedKey)") else {
            throw URLError(.badURL)
        }

        let body: [String: Any] = [
            "contents": [
                [
                    "parts": [
                        ["text": "Fale em português do Brasil de forma natural, calorosa, fluida e humana: \(text)"]
                    ]
                ]
            ],
            "generationConfig": [
                "temperature": 1.0,
                "responseModalities": ["AUDIO"],
                "speechConfig": [
                    "voiceConfig": [
                        "prebuiltVoiceConfig": ["voiceName": voiceName]
                    ]
                ]
            ]
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 18
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let inline = parts.first?["inlineData"] as? [String: Any],
              let b64 = inline["data"] as? String,
              let pcm = Data(base64Encoded: b64) else {
            throw NSError(domain: "GeminiNeuralTTS", code: -1, userInfo: [NSLocalizedDescriptionKey: "Resposta TTS inválida"])
        }

        return Self.wrapPCMAsWAV(pcm: pcm, sampleRate: 24000)
    }

    private func playWavData(_ wav: Data) {
        do {
            let audioPlayer = try AVAudioPlayer(data: wav)
            audioPlayer.delegate = self
            audioPlayer.isMeteringEnabled = true
            audioPlayer.volume = 1.0
            audioPlayer.prepareToPlay()
            audioPlayer.play()
            self.player = audioPlayer

            meterTimer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, let p = self.player, p.isPlaying else { return }
                    p.updateMeters()
                    let db = p.averagePower(forChannel: 0)
                    let norm = max(0.0, min(1.0, (db + 45.0) / 40.0))
                    self.outputLevel = norm
                }
            }
        } catch {
            print("[GeminiNeuralTTS] Falha ao tocar WAV: \(error)")
            finishPlayback()
        }
    }

    private func finishPlayback() {
        meterTimer?.invalidate()
        meterTimer = nil
        player = nil
        isSpeaking = false
        outputLevel = 0.0
        let cb = onFinished
        onFinished = nil
        cb?()
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.finishPlayback()
        }
    }

    private static func wrapPCMAsWAV(pcm: Data, sampleRate: UInt32) -> Data {
        let dataSize = UInt32(pcm.count)
        var wav = Data()
        func u32(_ v: UInt32) { var le = v.littleEndian; wav.append(Data(bytes: &le, count: 4)) }
        func u16(_ v: UInt16) { var le = v.littleEndian; wav.append(Data(bytes: &le, count: 2)) }

        wav.append(contentsOf: "RIFF".utf8)
        u32(36 + dataSize)
        wav.append(contentsOf: "WAVE".utf8)
        wav.append(contentsOf: "fmt ".utf8)
        u32(16)
        u16(1) // PCM
        u16(1) // Mono
        u32(sampleRate)
        u32(sampleRate * 2)
        u16(2)
        u16(16)
        wav.append(contentsOf: "data".utf8)
        u32(dataSize)
        wav.append(pcm)
        return wav
    }
}
