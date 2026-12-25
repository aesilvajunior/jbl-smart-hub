import Combine
import Foundation
import UIKit

enum HubState: Equatable {
    case standby
    case listeningWakeWord
    case listeningCommand
    case thinking
    case speaking
}

@MainActor
final class SmartHubCoordinator: ObservableObject {
    @Published var state: HubState = .standby
    @Published var messages: [ChatMessage] = []
    @Published var statusBanner: String = "Toque em Ativar Hub para conectar sua JBL Go 2"
    @Published var isHubRunning: Bool = false

    var settings: AppSettings
    let audioManager: BluetoothAudioManager
    let remoteController: RemoteButtonController
    let voiceEngine: VoiceEngine
    let speechSynthesizer: SpeechSynthesizer
    let chimePlayer: ChimePlayer
    let timerManager: TimerManager
    let smartHome: SmartHomeService
    let brain: AssistantBrain

    private var cancellables = Set<AnyCancellable>()

    init() {
        let settings = AppSettings()
        let audioManager = BluetoothAudioManager()
        let remoteController = RemoteButtonController()
        let voiceEngine = VoiceEngine()
        let speechSynthesizer = SpeechSynthesizer()
        let chimePlayer = ChimePlayer()
        let timerManager = TimerManager()
        let smartHome = SmartHomeService()
        let brain = AssistantBrain(timerManager: timerManager, smartHome: smartHome)

        self.settings = settings
        self.audioManager = audioManager
        self.remoteController = remoteController
        self.voiceEngine = voiceEngine
        self.speechSynthesizer = speechSynthesizer
        self.chimePlayer = chimePlayer
        self.timerManager = timerManager
        self.smartHome = smartHome
        self.brain = brain

        bindCallbacks()
    }

    private func bindCallbacks() {
        remoteController.onTriggerAssistant = { [weak self] in
            self?.triggerActiveListening(source: "Botão da JBL")
        }

        remoteController.onStopAssistant = { [weak self] in
            self?.interruptCurrentAction()
        }

        voiceEngine.onWakeWordDetected = { [weak self] in
            self?.triggerActiveListening(source: "Palavra de ativação")
        }

        voiceEngine.onCommandCaptured = { [weak self] command in
            Task { @MainActor in
                await self?.handleCapturedCommand(command)
            }
        }

        audioManager.onInterruptionEnded = { [weak self] in
            guard let self, self.isHubRunning else { return }
            self.resumeIdleMode()
        }

        timerManager.onTimerFired = { [weak self] timer in
            guard let self else { return }
            self.audioManager.configureForHighQualityPlayback()
            self.chimePlayer.play(.timerAlarm)
            let msg = "Atenção! O timer \(timer.label) terminou."
            self.messages.append(ChatMessage(role: .system, text: msg))
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                self.speakAndResume(msg)
            }
        }

        // Propaga mudanças de objetos internos para a interface SwiftUI
        audioManager.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        voiceEngine.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        speechSynthesizer.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        timerManager.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        smartHome.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        settings.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
    }

    func startHub() async {
        let granted = await voiceEngine.requestPermissions()
        guard granted else {
            statusBanner = voiceEngine.permissionError ?? "Permissões necessárias."
            return
        }

        isHubRunning = true
        UIApplication.shared.isIdleTimerDisabled = settings.keepScreenAwake
        remoteController.activate()

        if settings.isHomeAssistantConfigured {
            await smartHome.refreshHomeAssistantDevices(
                baseURL: settings.homeAssistantURL,
                token: settings.homeAssistantToken
            )
        }

        resumeIdleMode()
    }

    func stopHub() {
        isHubRunning = false
        voiceEngine.stop()
        speechSynthesizer.stop()
        chimePlayer.stop()
        audioManager.setBackgroundKeepAlive(enabled: false)
        UIApplication.shared.isIdleTimerDisabled = false
        state = .standby
        statusBanner = "Hub pausado"
    }

    func toggleHub() {
        if isHubRunning {
            stopHub()
        } else {
            Task { await startHub() }
        }
    }

    func triggerActiveListening(source: String = "Manual") {
        speechSynthesizer.stop()
        chimePlayer.stop()

        if !isHubRunning {
            isHubRunning = true
            remoteController.activate()
        }

        audioManager.configureForListening(preferBluetoothMic: settings.preferBluetoothMic)
        chimePlayer.play(.wakeUp)
        state = .listeningCommand
        statusBanner = "Ouvindo (\(source))..."
        remoteController.updateNowPlaying(statusText: "Ouvindo você...")

        // Pequeno atraso para o chime não ser capturado pelo microfone
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { [weak self] in
            guard let self, self.state == .listeningCommand else { return }
            self.voiceEngine.startCommandListening(localeIdentifier: self.settings.speechLocale)
        }
    }

    func submitTextCommand(_ text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        voiceEngine.stop()
        speechSynthesizer.stop()
        Task {
            await handleCapturedCommand(cleaned)
        }
    }

    func interruptCurrentAction() {
        speechSynthesizer.stop()
        chimePlayer.stop()
        voiceEngine.stop()
        if isHubRunning {
            resumeIdleMode()
        } else {
            state = .standby
        }
    }

    private func handleCapturedCommand(_ command: String) async {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            chimePlayer.play(.error)
            if isHubRunning { resumeIdleMode() } else { state = .standby }
            return
        }

        chimePlayer.play(.commandAccepted)
        messages.append(ChatMessage(role: .user, text: trimmed))
        state = .thinking
        statusBanner = "Pensando..."
        remoteController.updateNowPlaying(statusText: "Processando...")

        let response = await brain.process(command: trimmed, settings: settings)
        messages.append(ChatMessage(role: .assistant, text: response.spokenReply, toolSummary: response.toolSummary))

        speakAndResume(response.spokenReply)
    }

    private func speakAndResume(_ text: String) {
        // Alterna para A2DP para falar com qualidade máxima na JBL Go 2!
        audioManager.configureForHighQualityPlayback()
        state = .speaking
        statusBanner = "Respondendo na \(audioManager.connectedDeviceName)..."
        remoteController.updateNowPlaying(statusText: "Respondendo...")

        speechSynthesizer.speak(text, locale: settings.speechLocale) { [weak self] in
            guard let self else { return }
            if self.isHubRunning {
                self.resumeIdleMode()
            } else {
                self.state = .standby
            }
        }
    }

    func resumeIdleMode() {
        guard isHubRunning else {
            state = .standby
            return
        }

        UIApplication.shared.isIdleTimerDisabled = settings.keepScreenAwake

        switch settings.activationMode {
        case .buttonOnly:
            voiceEngine.stop()
            audioManager.configureForHighQualityPlayback()
            audioManager.setBackgroundKeepAlive(enabled: settings.backgroundKeepAlive)
            state = .standby
            statusBanner = "Pronto (A2DP HD) • Aperte Play na JBL Go 2"
            remoteController.updateNowPlaying(statusText: "Aperte Play na JBL para falar")

        case .hybrid, .wakeWordOnly:
            audioManager.setBackgroundKeepAlive(enabled: settings.backgroundKeepAlive)
            audioManager.configureForListening(preferBluetoothMic: settings.preferBluetoothMic)
            voiceEngine.startWakeWordListening(
                localeIdentifier: settings.speechLocale,
                wakeWords: settings.wakeWords
            )
            state = .listeningWakeWord
            let firstWake = settings.wakeWords.first ?? "ei jbl"
            statusBanner = "Diga \"\(firstWake)\" ou aperte Play na JBL"
            remoteController.updateNowPlaying(statusText: "Ouvindo: \(firstWake)")
        }
    }
}
