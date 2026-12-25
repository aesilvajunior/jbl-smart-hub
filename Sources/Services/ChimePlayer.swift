import AVFoundation
import Foundation

/// Sintetiza sinais sonoros (earcons) em memória para tocar diretamente na JBL Go 2
/// quando a assistente acorda, finaliza a captura ou dispara um timer/alarme.
@MainActor
final class ChimePlayer {
    enum Tone {
        case wakeUp
        case commandAccepted
        case error
        case timerAlarm
    }

    private var player: AVAudioPlayer?

    func play(_ tone: Tone) {
        let notes: [(freq: Double, duration: Double)]
        switch tone {
        case .wakeUp:
            notes = [(587.33, 0.09), (880.0, 0.14)] // D5 -> A5 (estilo assistente)
        case .commandAccepted:
            notes = [(880.0, 0.08), (659.25, 0.11)] // A5 -> E5
        case .error:
            notes = [(329.63, 0.12), (246.94, 0.16)] // E4 -> B3
        case .timerAlarm:
            notes = [
                (880.0, 0.14), (0, 0.07),
                (880.0, 0.14), (0, 0.07),
                (1174.66, 0.25), (0, 0.15),
                (880.0, 0.14), (0, 0.07),
                (1174.66, 0.30)
            ]
        }

        guard let wav = Self.synthesizeWAV(notes: notes) else { return }
        do {
            let audioPlayer = try AVAudioPlayer(data: wav)
            audioPlayer.volume = (tone == .timerAlarm) ? 1.0 : 0.7
            audioPlayer.prepareToPlay()
            audioPlayer.play()
            self.player = audioPlayer
        } catch {
            print("[ChimePlayer] Erro ao tocar sinal sonoro: \(error)")
        }
    }

    func stop() {
        player?.stop()
        player = nil
    }

    private static func synthesizeWAV(notes: [(freq: Double, duration: Double)], sampleRate: Int = 22050) -> Data? {
        var samples: [Int16] = []
        for note in notes {
            let count = Int(Double(sampleRate) * note.duration)
            for i in 0..<count {
                if note.freq <= 0 {
                    samples.append(0)
                } else {
                    let t = Double(i) / Double(sampleRate)
                    let progress = Double(i) / Double(max(count, 1))
                    // Envelope suave para evitar cliques no alto-falante da JBL
                    let envelope = sin(progress * .pi)
                    let value = sin(2.0 * .pi * note.freq * t) * envelope * 0.45
                    samples.append(Int16(max(-1.0, min(1.0, value)) * Double(Int16.max)))
                }
            }
        }

        let dataSize = samples.count * 2
        var data = Data()
        func appendUInt32(_ value: UInt32) {
            var le = value.littleEndian
            data.append(Data(bytes: &le, count: 4))
        }
        func appendUInt16(_ value: UInt16) {
            var le = value.littleEndian
            data.append(Data(bytes: &le, count: 2))
        }

        data.append(contentsOf: "RIFF".utf8)
        appendUInt32(UInt32(36 + dataSize))
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        appendUInt32(16)
        appendUInt16(1)
        appendUInt16(1)
        appendUInt32(UInt32(sampleRate))
        appendUInt32(UInt32(sampleRate * 2))
        appendUInt16(2)
        appendUInt16(16)
        data.append(contentsOf: "data".utf8)
        appendUInt32(UInt32(dataSize))

        samples.withUnsafeBytes { rawBuffer in
            data.append(contentsOf: rawBuffer)
        }
        return data
    }
}
