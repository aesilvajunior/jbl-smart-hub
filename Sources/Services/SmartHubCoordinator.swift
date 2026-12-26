import AVFoundation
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
    @Published var statusBanner: String = "toque para conversar"
    @Published var statusSubnote: String = ""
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
    var memoryStore: MemoryStore
    let ambientEngine: AmbientSoundEngine
    let liveClient: GeminiLiveClient

    private var cancellables = Set<AnyCancellable>()

    var activeAudioLevel: Float {
        if liveClient.isConnected {
            return liveClient.audioLevel
        }
        return voiceEngine.audioLevel
    }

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
        let memoryStore = MemoryStore()
        let ambientEngine = AmbientSoundEngine()
        let liveClient = GeminiLiveClient()

        self.settings = settings
        self.audioManager = audioManager
        self.remoteController = remoteController
        self.voiceEngine = voiceEngine
        self.speechSynthesizer = speechSynthesizer
        self.chimePlayer = chimePlayer
        self.timerManager = timerManager
        self.smartHome = smartHome
        self.brain = brain
        self.memoryStore = memoryStore
        self.ambientEngine = ambientEngine
        self.liveClient = liveClient

        bindCallbacks()
    }

    private func bindCallbacks() {
        remoteController.onTriggerAssistant = { [weak self] in
            self?.toggleLiveConversation()
        }

        remoteController.onStopAssistant = { [weak self] in
            self?.stopLiveConversation()
        }

        liveClient.onSpeakingChanged = { [weak self] speaking in
            guard let self else { return }
            self.ambientEngine.setDucked(speaking)
            if self.liveClient.isConnected {
                self.state = speaking ? .speaking : .listeningCommand
                if !speaking {
                    self.statusBanner = "ouvindo..."
                }
            }
        }

        liveClient.onToolCall = { [weak self] _, name, args in
            guard let self else { return "ok" }
            return await self.executeLiveTool(name: name, args: args)
        }

        liveClient.onDisconnected = { [weak self] errorMsg in
            guard let self else { return }
            self.isHubRunning = false
            self.ambientEngine.setDucked(false)
            self.state = .standby
            self.statusBanner = "toque para conversar"
            self.statusSubnote = errorMsg ?? ""
        }

        timerManager.onTimerFired = { [weak self] timer in
            guard let self else { return }
            self.chimePlayer.play(.timerAlarm)
            if self.liveClient.isConnected {
                self.liveClient.sendText("O timer \(timer.label) acabou de disparar. Avise o usuário de forma breve e simpática.")
            } else {
                self.statusBanner = "timer \(timer.label) terminou"
            }
        }

        audioManager.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        liveClient.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        timerManager.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        ambientEngine.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        memoryStore.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        smartHome.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        settings.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
    }

    // MARK: - Gemini Live Session Control

    func toggleLiveConversation() {
        if liveClient.isConnected || state != .standby {
            stopLiveConversation()
        } else {
            Task { await startLiveConversation() }
        }
    }

    func startLiveConversation() async {
        let apiKey = settings.geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            statusBanner = "adicione sua chave do Gemini em •••"
            statusSubnote = ""
            return
        }

        let granted = await AVAudioApplication.requestRecordPermission()
        guard granted else {
            statusBanner = "microfone bloqueado nos Ajustes"
            return
        }

        isHubRunning = true
        UIApplication.shared.isIdleTimerDisabled = settings.keepScreenAwake
        remoteController.activate(statusText: "Aura ao vivo")
        audioManager.configureForListening(preferBluetoothMic: settings.preferBluetoothMic)
        chimePlayer.play(.wakeUp)

        state = .listeningWakeWord
        statusBanner = "conectando..."
        statusSubnote = ""

        if settings.isHomeAssistantConfigured {
            await smartHome.refreshHomeAssistantDevices(
                baseURL: settings.homeAssistantURL,
                token: settings.homeAssistantToken
            )
        }

        liveClient.connect(
            apiKey: apiKey,
            model: settings.liveModel,
            voiceName: settings.liveVoice,
            systemInstruction: buildLiveSystemInstruction(),
            tools: buildLiveTools()
        )
    }

    func stopLiveConversation() {
        chimePlayer.play(.commandAccepted)
        liveClient.disconnect(notify: false)
        isHubRunning = false
        ambientEngine.setDucked(false)
        if ambientEngine.currentSound == nil {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        state = .standby
        statusBanner = "toque para conversar"
        statusSubnote = ""
    }

    func submitTextCommand(_ text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        if liveClient.isConnected {
            statusBanner = "“\(cleaned)”"
            liveClient.sendText(cleaned)
        } else {
            Task {
                await startLiveConversation()
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if liveClient.isConnected {
                    liveClient.sendText(cleaned)
                }
            }
        }
    }

    func resumeIdleMode() {
        UIApplication.shared.isIdleTimerDisabled = settings.keepScreenAwake && (isHubRunning || ambientEngine.currentSound != nil)
    }

    // MARK: - Live System Prompt & Tools

    private func buildLiveSystemInstruction() -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "pt_BR")
        fmt.dateStyle = .full
        fmt.timeStyle = .short

        let haText = smartHome.devices.isEmpty
            ? ""
            : "\nDispositivos Home Assistant:\n" + smartHome.devices.prefix(30).map { "- \($0.id) (\($0.name)): \($0.state)" }.joined(separator: "\n")

        return """
        Você é a May (se pronuncia "Mei", homenagem carinhosa à gatinha do usuário), uma assistente inteligente minimalista e acolhedora rodando na caixinha JBL Go 2 do usuário.
        Fale sempre em português do Brasil de forma natural, humana, descontraída e objetiva (respostas curtas e agradáveis de ouvir).
        Data e hora atual: \(fmt.string(from: Date())). Cidade padrão: \(settings.defaultCity).

        \(memoryStore.formatForPrompt())\(haText)

        Instruções:
        - Quando o usuário disser "bom dia" ou pedir briefing: consulte o clima via get_weather e resuma 2 ou 3 notícias do dia com Google Search.
        - Quando pedir som ambiente (chuva, lareira, ruído branco, oceano, relaxante), chame play_ambient_sound.
        - Quando pedir para tocar algo no Spotify, chame open_spotify.
        - Quando revelar nome ou preferências, salve com remember_fact.
        - Quando se despedir ("tchau May", "tchau Mei"), despeça-se brevemente e chame end_session.
        """
    }

    private func buildLiveTools() -> [[String: Any]] {
        var declarations: [[String: Any]] = [
            [
                "name": "set_timer",
                "description": "Inicia um timer regressivo em segundos.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "seconds": ["type": "INTEGER", "description": "Duração em segundos."],
                        "label": ["type": "STRING", "description": "Nome curto do timer."]
                    ],
                    "required": ["seconds", "label"]
                ]
            ],
            [
                "name": "cancel_timers",
                "description": "Cancela todos os timers ativos.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "confirm": ["type": "BOOLEAN", "description": "Sempre true."]
                    ],
                    "required": ["confirm"]
                ]
            ],
            [
                "name": "get_weather",
                "description": "Consulta temperatura e condição climática atual de uma cidade.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "city": ["type": "STRING", "description": "Nome da cidade."]
                    ],
                    "required": ["city"]
                ]
            ],
            [
                "name": "play_ambient_sound",
                "description": "Toca som ambiente em loop (chuva, lareira, ruido_branco, oceano, relaxante) com sleep timer opcional.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "sound": ["type": "STRING", "description": "Tipo de som ambiente."],
                        "duration_minutes": ["type": "INTEGER", "description": "Minutos até desligar (0 sem limite)."]
                    ],
                    "required": ["sound", "duration_minutes"]
                ]
            ],
            [
                "name": "stop_ambient_sound",
                "description": "Para o som ambiente atual.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "confirm": ["type": "BOOLEAN", "description": "Sempre true."]
                    ],
                    "required": ["confirm"]
                ]
            ],
            [
                "name": "open_spotify",
                "description": "Abre o Spotify no iPhone buscando uma música, artista ou playlist.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "query": ["type": "STRING", "description": "Música, artista ou playlist."]
                    ],
                    "required": ["query"]
                ]
            ],
            [
                "name": "run_apple_shortcut",
                "description": "Executa um Atalho da Apple pelo nome.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "name": ["type": "STRING", "description": "Nome exato do Atalho."]
                    ],
                    "required": ["name"]
                ]
            ],
            [
                "name": "remember_fact",
                "description": "Salva uma informação pessoal do usuário na memória local.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "fact": ["type": "STRING", "description": "Fato curto para lembrar."]
                    ],
                    "required": ["fact"]
                ]
            ],
            [
                "name": "forget_fact",
                "description": "Remove um fato da memória local.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "query": ["type": "STRING", "description": "Palavra-chave do fato."]
                    ],
                    "required": ["query"]
                ]
            ],
            [
                "name": "end_session",
                "description": "Encerra a sessão de conversa quando o usuário se despedir.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "confirm": ["type": "BOOLEAN", "description": "Sempre true."]
                    ],
                    "required": ["confirm"]
                ]
            ]
        ]

        if settings.isHomeAssistantConfigured {
            declarations.append([
                "name": "home_assistant_control",
                "description": "Controla dispositivo no Home Assistant.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "domain": ["type": "STRING", "description": "Domínio (light, switch, scene)."],
                        "service": ["type": "STRING", "description": "Serviço (turn_on, turn_off, toggle)."],
                        "entity_id": ["type": "STRING", "description": "ID da entidade."]
                    ],
                    "required": ["domain", "service", "entity_id"]
                ]
            ])
        }

        return [
            ["googleSearch": [String: Any]()],
            ["functionDeclarations": declarations]
        ]
    }

    private func executeLiveTool(name: String, args: [String: Any]) async -> String {
        switch name {
        case "set_timer":
            let secs = (args["seconds"] as? Int) ?? Int((args["seconds"] as? Double) ?? 60)
            let label = (args["label"] as? String) ?? "timer"
            _ = timerManager.addTimer(seconds: secs, label: label)
            return "Timer \(label) iniciado por \(secs) segundos."

        case "cancel_timers":
            let n = timerManager.cancelAllTimers()
            return n > 0 ? "\(n) timer(s) cancelado(s)." : "Nenhum timer ativo."

        case "get_weather":
            let city = (args["city"] as? String) ?? settings.defaultCity
            if let report = try? await WeatherService.fetchWeather(for: city) {
                return report.spokenSummary
            }
            return "Não consegui consultar o clima para \(city)."

        case "play_ambient_sound":
            let sound = (args["sound"] as? String) ?? "chuva"
            let mins = (args["duration_minutes"] as? Int) ?? Int((args["duration_minutes"] as? Double) ?? 0)
            let played = ambientEngine.play(soundName: sound, durationMinutes: mins)
            return mins > 0 ? "Tocando \(played.displayLabel) por \(mins) minutos." : "Tocando \(played.displayLabel)."

        case "stop_ambient_sound":
            ambientEngine.stop()
            return "Som ambiente desligado."

        case "open_spotify":
            let query = (args["query"] as? String) ?? ""
            let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
            if let url = URL(string: "spotify:search:\(encoded)") {
                await UIApplication.shared.open(url)
            }
            return "Abrindo Spotify com a busca \(query)."

        case "run_apple_shortcut":
            let shortcutName = (args["name"] as? String) ?? ""
            return smartHome.runAppleShortcut(name: shortcutName)

        case "remember_fact":
            let fact = (args["fact"] as? String) ?? ""
            memoryStore.remember(fact)
            return "Salvo na memória: \(fact)"

        case "forget_fact":
            let q = (args["query"] as? String) ?? ""
            let removed = memoryStore.forget(matching: q)
            return removed > 0 ? "Informação removida." : "Nada encontrado."

        case "end_session":
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
                self?.stopLiveConversation()
            }
            return "Sessão será encerrada após a despedida."

        case "home_assistant_control":
            let domain = (args["domain"] as? String) ?? "homeassistant"
            let service = (args["service"] as? String) ?? "toggle"
            let entity = (args["entity_id"] as? String) ?? ""
            return await smartHome.callHomeAssistantService(
                baseURL: settings.homeAssistantURL,
                token: settings.homeAssistantToken,
                domain: domain,
                service: service,
                entityId: entity
            )

        default:
            return "Ferramenta não encontrada."
        }
    }
}
