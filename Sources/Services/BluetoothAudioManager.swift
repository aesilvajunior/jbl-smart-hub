import AVFoundation
import Combine
import Foundation

enum AudioRouteProfile: String {
    case idle = "Inativo"
    case a2dpHighQuality = "A2DP (Alta Qualidade)"
    case hfpVoiceMic = "HFP (Microfone JBL)"
    case builtinFallback = "iPhone (Sem Bluetooth)"
}

@MainActor
final class BluetoothAudioManager: ObservableObject {
    @Published private(set) var connectedDeviceName: String = "Nenhum alto-falante Bluetooth"
    @Published private(set) var isBluetoothConnected: Bool = false
    @Published private(set) var isJBLDetected: Bool = false
    @Published private(set) var activeProfile: AudioRouteProfile = .idle
    @Published private(set) var activeInputName: String = "Microfone do iPhone"

    private let session = AVAudioSession.sharedInstance()
    private var routeObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var silentPlayer: AVAudioPlayer?

    var onInterruptionEnded: (() -> Void)?

    init() {
        setupObservers()
        refreshRouteState()
    }

    deinit {
        if let routeObserver {
            NotificationCenter.default.removeObserver(routeObserver)
        }
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
        }
    }

    private func setupObservers() {
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshRouteState()
            }
        }

        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let info = notification.userInfo,
                  let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeValue) else {
                return
            }
            if type == .ended {
                Task { @MainActor in
                    self?.refreshRouteState()
                    self?.onInterruptionEnded?()
                }
            }
        }
    }

    /// Alterna para modo de escuta (HFP quando o microfone da JBL estiver habilitado).
    func configureForListening(preferBluetoothMic: Bool) {
        do {
            var options: AVAudioSession.CategoryOptions = [.allowBluetoothA2DP, .defaultToSpeaker, .mixWithOthers]
            if preferBluetoothMic {
                options.insert(.allowBluetooth)
            }
            try session.setCategory(.playAndRecord, mode: .measurement, options: options)
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            if preferBluetoothMic,
               let btInput = session.availableInputs?.first(where: { $0.portType == .bluetoothHFP }) {
                try? session.setPreferredInput(btInput)
            } else if !preferBluetoothMic,
                      let builtInMic = session.availableInputs?.first(where: { $0.portType == .builtInMic }) {
                try? session.setPreferredInput(builtInMic)
            }

            refreshRouteState()
        } catch {
            print("[BluetoothAudioManager] Erro ao configurar modo de escuta: \(error)")
        }
    }

    /// Alterna para modo A2DP (alta qualidade) para fala TTS, música e alarmes na JBL Go 2.
    func configureForHighQualityPlayback() {
        do {
            try session.setCategory(
                .playback,
                mode: .spokenAudio,
                options: [.allowBluetoothA2DP, .duckOthers]
            )
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            refreshRouteState()
        } catch {
            print("[BluetoothAudioManager] Erro ao configurar modo A2DP: \(error)")
        }
    }

    /// Mantém uma trilha silenciosa em loop para que o iOS não suspenda o hub
    /// e continue entregando eventos do botão Play/Pause da JBL Go 2 em segundo plano.
    func setBackgroundKeepAlive(enabled: Bool) {
        if !enabled {
            silentPlayer?.stop()
            silentPlayer = nil
            return
        }

        if silentPlayer?.isPlaying == true { return }
        guard let wavData = Self.makeSilentWAVData(durationSeconds: 1.0) else { return }

        do {
            let player = try AVAudioPlayer(data: wavData)
            player.numberOfLoops = -1
            player.volume = 0.0
            player.prepareToPlay()
            player.play()
            self.silentPlayer = player
        } catch {
            print("[BluetoothAudioManager] Falha ao iniciar keep-alive silencioso: \(error)")
        }
    }

    func refreshRouteState() {
        let outputs = session.currentRoute.outputs
        let inputs = session.currentRoute.inputs

        if let btOut = outputs.first(where: {
            $0.portType == .bluetoothA2DP || $0.portType == .bluetoothHFP || $0.portType == .bluetoothLE
        }) {
            isBluetoothConnected = true
            connectedDeviceName = btOut.portName
            isJBLDetected = btOut.portName.localizedCaseInsensitiveContains("jbl")
            activeProfile = (btOut.portType == .bluetoothHFP) ? .hfpVoiceMic : .a2dpHighQuality
        } else {
            isBluetoothConnected = false
            isJBLDetected = false
            connectedDeviceName = outputs.first?.portName ?? "Alto-falante do iPhone"
            activeProfile = .builtinFallback
        }

        if let input = inputs.first {
            activeInputName = input.portName
        } else {
            activeInputName = "Microfone do iPhone"
        }
    }

    private static func makeSilentWAVData(durationSeconds: Double, sampleRate: Int = 8000) -> Data? {
        let numSamples = Int(Double(sampleRate) * durationSeconds)
        let dataSize = numSamples * 2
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
        appendUInt16(1) // PCM
        appendUInt16(1) // Mono
        appendUInt32(UInt32(sampleRate))
        appendUInt32(UInt32(sampleRate * 2))
        appendUInt16(2)
        appendUInt16(16)
        data.append(contentsOf: "data".utf8)
        appendUInt32(UInt32(dataSize))
        data.append(Data(count: dataSize))
        return data
    }
}
