import AVFoundation
import Foundation

enum AmbientSoundType: String, CaseIterable {
    case chuva = "chuva"
    case lareira = "lareira"
    case ruidoBranco = "ruido_branco"
    case oceano = "oceano"
    case relaxante = "relaxante"

    var displayLabel: String {
        switch self {
        case .chuva: return "chuva"
        case .lareira: return "lareira"
        case .ruidoBranco: return "ruído branco"
        case .oceano: return "oceano"
        case .relaxante: return "ambiente"
        }
    }

    static func resolve(_ input: String) -> AmbientSoundType {
        let norm = input
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
        if norm.contains("lareira") || norm.contains("fogo") { return .lareira }
        if norm.contains("oceano") || norm.contains("mar") || norm.contains("onda") { return .oceano }
        if norm.contains("branco") || norm.contains("ruido") || norm.contains("ventilador") { return .ruidoBranco }
        if norm.contains("relax") || norm.contains("lofi") || norm.contains("lo-fi") || norm.contains("ambiente") { return .relaxante }
        return .chuva
    }
}

/// Sintetiza sons ambientes em tempo real usando AVAudioEngine (sem arquivos MP3, loop infinito e sleep timer).
@MainActor
final class AmbientSoundEngine: ObservableObject {
    @Published private(set) var currentSound: AmbientSoundType? = nil
    @Published private(set) var sleepEndDate: Date? = nil
    @Published private(set) var tick: Int = 0

    private let engine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private var sleepTimer: Timer?
    private var isDucked = false

    var formattedPillText: String? {
        guard let sound = currentSound else { return nil }
        if let end = sleepEndDate {
            let rem = max(0, Int(ceil(end.timeIntervalSinceNow)))
            let mins = rem / 60
            let secs = rem % 60
            return String(format: "%@ · %02d:%02d", sound.displayLabel, mins, secs)
        }
        return sound.displayLabel
    }

    func play(soundName: String, durationMinutes: Int = 0) -> AmbientSoundType {
        let sound = AmbientSoundType.resolve(soundName)
        stop()

        let sampleRate: Double = 44100.0
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else {
            return sound
        }

        // Estado do sintetizador capturado no closure de áudio (thread-safe)
        var lastOut: Float = 0
        var phase: Double = 0
        var lfoPhase: Double = 0

        let node = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard let ptr = abl[0].mData?.assumingMemoryBound(to: Float.self) else { return noErr }

            for i in 0..<Int(frameCount) {
                let white = Float.random(in: -1...1)
                let sample: Float
                switch sound {
                case .chuva:
                    lastOut = 0.82 * lastOut + 0.18 * white
                    sample = lastOut * 0.35
                case .lareira:
                    lastOut = (lastOut + 0.03 * white) / 1.03
                    let crackle: Float = (Float.random(in: 0...1) > 0.9994) ? Float.random(in: -0.4...0.4) : 0
                    sample = lastOut * 0.8 + crackle
                case .oceano:
                    lastOut = (lastOut + 0.025 * white) / 1.025
                    lfoPhase += 2.0 * .pi * 0.11 / sampleRate
                    let swell = Float(0.55 + 0.40 * sin(lfoPhase))
                    sample = lastOut * swell * 0.9
                case .relaxante:
                    phase += 1.0 / sampleRate
                    let s1 = sin(2.0 * .pi * 174.61 * phase)
                    let s2 = sin(2.0 * .pi * 220.0 * phase)
                    let s3 = sin(2.0 * .pi * 261.63 * phase)
                    let s4 = sin(2.0 * .pi * 329.63 * phase)
                    sample = Float((s1 + s2 + s3 + s4) * 0.06)
                case .ruidoBranco:
                    lastOut = 0.65 * lastOut + 0.35 * white
                    sample = lastOut * 0.28
                }
                ptr[i] = max(-0.9, min(0.9, sample))
            }
            return noErr
        }

        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = isDucked ? 0.12 : 0.45
        sourceNode = node

        do {
            try engine.start()
            currentSound = sound
            if durationMinutes > 0 {
                sleepEndDate = Date().addingTimeInterval(TimeInterval(durationMinutes * 60))
                startSleepTicker()
            } else {
                sleepEndDate = nil
            }
        } catch {
            print("[AmbientSoundEngine] Erro ao iniciar áudio ambiente: \(error)")
            stop()
        }
        return sound
    }

    func setDucked(_ duck: Bool) {
        isDucked = duck
        engine.mainMixerNode.outputVolume = duck ? 0.10 : 0.45
    }

    func stop() {
        sleepTimer?.invalidate()
        sleepTimer = nil
        if engine.isRunning {
            engine.stop()
        }
        if let node = sourceNode {
            engine.detach(node)
            sourceNode = nil
        }
        currentSound = nil
        sleepEndDate = nil
    }

    private func startSleepTicker() {
        sleepTimer?.invalidate()
        sleepTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.tick &+= 1
                if let end = self.sleepEndDate, Date() >= end {
                    self.stop()
                }
            }
        }
    }
}
