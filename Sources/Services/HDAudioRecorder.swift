import AVFoundation
import Foundation

/// Grava áudio nativo em M4A (AAC) com medidor de volume em tempo real e detecção automática de silêncio (VAD),
/// encerrando o microfone antes da resposta para a JBL Go 2 voltar para qualidade máxima A2DP HD.
@MainActor
final class HDAudioRecorder: ObservableObject {
    @Published private(set) var isRecording: Bool = false
    @Published private(set) var level: Float = 0.0

    private var recorder: AVAudioRecorder?
    private var meterTimer: Timer?
    private var fileURL: URL?
    private var speechDetected = false
    private var lastSoundAt = Date()
    private var startedAt = Date()

    var onFinished: ((Data, String) -> Void)?

    func startRecording() {
        stopRecording(deliver: false)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("may_turn_\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 24000,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
        ]

        do {
            let rec = try AVAudioRecorder(url: url, settings: settings)
            rec.isMeteringEnabled = true
            rec.record()
            self.recorder = rec
            self.fileURL = url
            self.isRecording = true
            self.speechDetected = false
            self.startedAt = Date()
            self.lastSoundAt = Date()

            meterTimer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.tickMeter()
                }
            }
        } catch {
            print("[HDAudioRecorder] Erro ao gravar: \(error)")
            isRecording = false
        }
    }

    func stopRecording(deliver: Bool = true) {
        meterTimer?.invalidate()
        meterTimer = nil

        let wasRecording = isRecording
        isRecording = false
        level = 0.0

        recorder?.stop()
        recorder = nil

        guard deliver, wasRecording, let url = fileURL else {
            if let url = fileURL { try? FileManager.default.removeItem(at: url) }
            fileURL = nil
            return
        }

        let data = (try? Data(contentsOf: url)) ?? Data()
        try? FileManager.default.removeItem(at: url)
        fileURL = nil

        if data.count > 1200 {
            onFinished?(data, "audio/mp4")
        } else {
            onFinished?(Data(), "audio/mp4")
        }
    }

    private func tickMeter() {
        guard let rec = recorder, rec.isRecording else { return }
        rec.updateMeters()
        let db = rec.averagePower(forChannel: 0)
        let norm = max(0.0, min(1.0, (db + 48.0) / 40.0))
        level = norm

        let now = Date()
        if db > -34.0 {
            speechDetected = true
            lastSoundAt = now
        } else if speechDetected && now.timeIntervalSince(lastSoundAt) > 1.55 && now.timeIntervalSince(startedAt) > 1.1 {
            stopRecording(deliver: true)
            return
        }

        if now.timeIntervalSince(startedAt) > 14.0 {
            stopRecording(deliver: true)
        }
    }
}
