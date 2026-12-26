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
    @Published var statusBanner: String = "Toque para falar"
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
    let personalData: PersonalDataStore
    let ambientEngine: AmbientSoundEngine
    let liveClient: GeminiLiveClient
    let hdRecorder: HDAudioRecorder
    let neuralTTS: GeminiNeuralTTS

    private var cancellables = Set<AnyCancellable>()
    private var conversationHistory: [(role: String, text: String)] = []

    var activeAudioLevel: Float {
        if liveClient.isConnected { return liveClient.audioLevel }
        if hdRecorder.isRecording { return hdRecorder.level }
        if neuralTTS.isSpeaking { return neuralTTS.outputLevel }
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
        let personalData = PersonalDataStore()
        let ambientEngine = AmbientSoundEngine()
        let liveClient = GeminiLiveClient()
        let hdRecorder = HDAudioRecorder()
        let neuralTTS = GeminiNeuralTTS()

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
        self.personalData = personalData
        self.ambientEngine = ambientEngine
        self.liveClient = liveClient
        self.hdRecorder = hdRecorder
        self.neuralTTS = neuralTTS

        bindCallbacks()
    }

    private func bindCallbacks() {
        remoteController.onTriggerAssistant = { [weak self] in
            self?.toggleConversation()
        }

        remoteController.onStopAssistant = { [weak self] in
            self?.stopAllActive()
        }

        hdRecorder.onFinished = { [weak self] audioData, mime in
            guard let self else { return }
            // Troca imediatamente para A2DP HD antes de responder na JBL Go 2!
            self.audioManager.configureForHighQualityPlayback()
            guard !audioData.isEmpty else {
                self.state = .standby
                self.statusBanner = "Toque para falar"
                return
            }
            Task { await self.processHDTurn(text: nil, audioData: audioData, audioMime: mime) }
        }

        liveClient.onSpeakingChanged = { [weak self] speaking in
            guard let self else { return }
            self.ambientEngine.setDucked(speaking)
            if self.liveClient.isConnected {
                self.state = speaking ? .speaking : .listeningCommand
                if !speaking { self.statusBanner = "Ouvindo..." }
            }
        }

        liveClient.onToolCall = { [weak self] _, name, args in
            guard let self else { return "ok" }
            return await self.executeTool(name: name, args: args)
        }

        liveClient.onDisconnected = { [weak self] errorMsg in
            guard let self else { return }
            self.isHubRunning = false
            self.ambientEngine.setDucked(false)
            self.state = .standby
            self.statusBanner = "Toque para falar"
            self.statusSubnote = errorMsg ?? ""
        }

        timerManager.onTimerFired = { [weak self] timer in
            guard let self else { return }
            self.audioManager.configureForHighQualityPlayback()
            self.chimePlayer.play(.timerAlarm)
            let msg = "Atenção, o timer \(timer.label) terminou."
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                self.speakHD(msg)
            }
        }

        audioManager.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        liveClient.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        hdRecorder.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        neuralTTS.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        timerManager.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        ambientEngine.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        memoryStore.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        personalData.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        settings.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
    }

    // MARK: - Main Toggle (HD A2DP Default vs Live Optional)

    func toggleConversation() {
        if settings.audioMode == "live" {
            toggleLiveConversation()
            return
        }

        if hdRecorder.isRecording {
            hdRecorder.stopRecording(deliver: true)
        } else if state == .speaking {
            neuralTTS.stop()
            speechSynthesizer.stop()
            ambientEngine.setDucked(false)
            state = .standby
            statusBanner = "Toque para falar"
        } else if state == .standby {
            Task { await startHDRecording() }
        }
    }

    func stopAllActive() {
        hdRecorder.stopRecording(deliver: false)
        neuralTTS.stop()
        speechSynthesizer.stop()
        liveClient.disconnect(notify: false)
        isHubRunning = false
        ambientEngine.setDucked(false)
        if ambientEngine.currentSound == nil {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        state = .standby
        statusBanner = "Toque para falar"
        statusSubnote = ""
    }

    func runRoutine(_ name: String) {
        switch name {
        case "bom_dia":
            submitTextCommand("Bom dia, May! Me dê meu briefing de hoje com clima e um resumo rápido.")
        case "foco":
            audioManager.configureForHighQualityPlayback()
            _ = ambientEngine.play(soundName: "ruido_branco", durationMinutes: 25)
            _ = timerManager.addTimer(seconds: 25 * 60, label: "Foco")
            statusBanner = "Modo foco · 25 min"
        case "boa_noite":
            audioManager.configureForHighQualityPlayback()
            _ = ambientEngine.play(soundName: "chuva", durationMinutes: 30)
            submitTextCommand("Boa noite, May. Deseje uma boa noite calma e curta.")
        case "historia":
            submitTextCommand("May, me conte uma história curta, calma e acolhedora para relaxar.")
        default:
            break
        }
    }

    func submitTextCommand(_ text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        if liveClient.isConnected {
            statusBanner = "“\(cleaned)”"
            liveClient.sendText(cleaned)
        } else {
            Task { await processHDTurn(text: cleaned, audioData: nil, audioMime: nil) }
        }
    }

    func testVoiceOnJBL() {
        audioManager.configureForHighQualityPlayback()
        speakHD("Oi! Eu sou a May. Agora o som está saindo em alta definição na sua caixinha.")
    }

    func resumeIdleMode() {
        UIApplication.shared.isIdleTimerDisabled = settings.keepScreenAwake && (isHubRunning || ambientEngine.currentSound != nil)
    }

    // MARK: - HD A2DP Audio Pipeline

    private func startHDRecording() async {
        let apiKey = settings.geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            statusBanner = "Configure sua chave em ••• → Conexão"
            return
        }

        let granted = await AVAudioApplication.requestRecordPermission()
        guard granted else {
            statusBanner = "Libere o microfone nos Ajustes"
            return
        }

        isHubRunning = true
        UIApplication.shared.isIdleTimerDisabled = settings.keepScreenAwake
        remoteController.activate(statusText: "May")
        audioManager.configureForListening(preferBluetoothMic: settings.preferBluetoothMic)
        chimePlayer.play(.wakeUp)

        state = .listeningCommand
        statusBanner = "Ouvindo..."
        statusSubnote = "Toque para enviar"

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            guard let self, self.state == .listeningCommand else { return }
            self.hdRecorder.startRecording()
        }
    }

    private func processHDTurn(text: String?, audioData: Data?, audioMime: String?) async {
        let apiKey = settings.geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            statusBanner = "Configure sua chave em ••• → Conexão"
            state = .standby
            return
        }

        chimePlayer.play(.commandAccepted)
        state = .thinking
        statusBanner = "Pensando..."
        statusSubnote = ""

        do {
            let rawJSON = try await callGeminiHD(apiKey: apiKey, text: text, audioData: audioData, audioMime: audioMime)
            let cleaned = rawJSON
                .replacingOccurrences(of: "```json", with: "")
                .replacingOccurrences(of: "```", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            var reply = cleaned
            var transcript = text ?? ""
            var action = "none"
            var params: [String: Any] = [:]

            if let data = cleaned.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                reply = (obj["reply"] as? String) ?? "Pronto."
                transcript = (obj["transcript"] as? String) ?? transcript
                action = (obj["action"] as? String) ?? "none"
                params = (obj["params"] as? [String: Any]) ?? [:]
            }

            if action != "none" {
                let toolOut = await executeTool(name: action, args: params)
                if action == "get_weather" {
                    reply = toolOut
                }
            }

            if !transcript.isEmpty {
                conversationHistory.append(("user", transcript))
                conversationHistory.append(("assistant", reply))
                if conversationHistory.count > 12 {
                    conversationHistory.removeFirst(conversationHistory.count - 12)
                }
            }

            speakHD(reply)
        } catch {
            chimePlayer.play(.error)
            state = .standby
            statusBanner = "Tente novamente"
            statusSubnote = error.localizedDescription
        }
    }

    private func speakHD(_ text: String) {
        let apiKey = settings.geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        // Garante rota A2DP HD antes de tocar na JBL Go 2!
        audioManager.configureForHighQualityPlayback()
        ambientEngine.setDucked(true)
        state = .speaking
        statusBanner = text
        statusSubnote = ""

        guard !apiKey.isEmpty else {
            speechSynthesizer.speak(text, locale: "pt-BR") { [weak self] in
                self?.ambientEngine.setDucked(false)
                self?.state = .standby
                self?.statusBanner = "Toque para falar"
            }
            return
        }

        // Pequena pausa para o Bluetooth consolidar A2DP HD
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            self.neuralTTS.speak(text: text, apiKey: apiKey, voiceName: self.settings.liveVoice) { [weak self] in
                guard let self else { return }
                self.ambientEngine.setDucked(false)
                self.state = .standby
                self.statusBanner = "Toque para falar"
                self.isHubRunning = false
            }
        }
    }

    private func callGeminiHD(apiKey: String, text: String?, audioData: Data?, audioMime: String?) async throws -> String {
        guard let encodedKey = apiKey.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent?key=\(encodedKey)") else {
            throw URLError(.badURL)
        }

        var contents: [[String: Any]] = conversationHistory.suffix(6).map { item in
            ["role": item.role == "assistant" ? "model" : "user", "parts": [["text": item.text]]]
        }

        var userParts: [[String: Any]] = []
        if let audioData, !audioData.isEmpty {
            userParts.append([
                "inline_data": [
                    "mime_type": audioMime ?? "audio/mp4",
                    "data": audioData.base64EncodedString()
                ]
            ])
            userParts.append(["text": "Ouça o áudio em português do Brasil, preencha 'transcript' e responda no JSON especificado."])
        } else {
            userParts.append(["text": text ?? ""])
        }
        contents.append(["role": "user", "parts": userParts])

        let body: [String: Any] = [
            "system_instruction": ["parts": [["text": buildHDSystemPrompt()]]],
            "contents": contents,
            "generationConfig": [
                "temperature": 0.5,
                "responseMimeType": "application/json"
            ]
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 20
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let outText = parts.first?["text"] as? String else {
            throw NSError(domain: "GeminiHD", code: -1, userInfo: [NSLocalizedDescriptionKey: "Erro ao consultar a May."])
        }
        return outText
    }

    // MARK: - Optional Live WebSocket Mode

    func toggleLiveConversation() {
        if liveClient.isConnected || state != .standby {
            stopAllActive()
        } else {
            Task { await startLiveConversation() }
        }
    }

    func startLiveConversation() async {
        let apiKey = settings.geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            statusBanner = "Configure sua chave em ••• → Conexão"
            return
        }
        let granted = await AVAudioApplication.requestRecordPermission()
        guard granted else {
            statusBanner = "Libere o microfone nos Ajustes"
            return
        }

        isHubRunning = true
        UIApplication.shared.isIdleTimerDisabled = settings.keepScreenAwake
        remoteController.activate(statusText: "May ao vivo")
        audioManager.configureForListening(preferBluetoothMic: settings.preferBluetoothMic)
        chimePlayer.play(.wakeUp)
        state = .listeningWakeWord
        statusBanner = "Conectando..."

        liveClient.connect(
            apiKey: apiKey,
            model: settings.liveModel,
            voiceName: settings.liveVoice,
            systemInstruction: buildLiveSystemInstruction(),
            tools: buildLiveTools()
        )
    }

    // MARK: - Prompts & Tools

    private func buildHDSystemPrompt() -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "pt_BR")
        fmt.dateStyle = .full
        fmt.timeStyle = .short

        let openTasks = personalData.tasks.filter { !$0.completed }.prefix(10).map { "- \($0.title)" }.joined(separator: "\n")
        let openRems = personalData.reminders.filter { !$0.completed }.prefix(10).map { "- \($0.title)" }.joined(separator: "\n")

        return """
        Você é a May (se pronuncia "Mei", homenagem carinhosa à gatinha do usuário), uma assistente pessoal minimalista e acolhedora rodando na caixinha JBL Go 2.
        Fale sempre em português do Brasil com tom humano, calmo e conciso (1 a 3 frases curtas, sem markdown).
        Data e hora atual: \(fmt.string(from: Date())). Cidade padrão: \(settings.defaultCity).
        \(memoryStore.formatForPrompt())
        \(openTasks.isEmpty ? "" : "Tarefas abertas:\n\(openTasks)")
        \(openRems.isEmpty ? "" : "Lembretes ativos:\n\(openRems)")

        SEMPRE responda estritamente em JSON válido:
        {
          "transcript": "o que o usuário falou",
          "reply": "resposta natural para falar em voz alta",
          "action": "none" | "set_timer" | "cancel_timers" | "get_weather" | "play_ambient_sound" | "stop_ambient_sound" | "open_spotify" | "add_reminder" | "add_task" | "remember_fact",
          "params": {}
        }
        """
    }

    private func buildLiveSystemInstruction() -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "pt_BR")
        fmt.dateStyle = .full
        fmt.timeStyle = .short
        return """
        Você é a May (se pronuncia "Mei", homenagem carinhosa à gatinha do usuário), assistente minimalista na JBL Go 2.
        Fale em português do Brasil de forma natural, calorosa e breve.
        Data e hora atual: \(fmt.string(from: Date())). Cidade padrão: \(settings.defaultCity).
        \(memoryStore.formatForPrompt())
        """
    }

    private func buildLiveTools() -> [[String: Any]] {
        let declarations: [[String: Any]] = [
            [
                "name": "set_timer",
                "description": "Inicia um timer regressivo em segundos.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "seconds": ["type": "INTEGER", "description": "Duração em segundos."],
                        "label": ["type": "STRING", "description": "Nome do timer."]
                    ],
                    "required": ["seconds", "label"]
                ]
            ],
            [
                "name": "get_weather",
                "description": "Consulta o clima atual de uma cidade.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": ["city": ["type": "STRING", "description": "Cidade."]],
                    "required": ["city"]
                ]
            ],
            [
                "name": "play_ambient_sound",
                "description": "Toca som ambiente (chuva, lareira, oceano, ruido_branco, relaxante) com sleep timer.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "sound": ["type": "STRING", "description": "Som ambiente."],
                        "duration_minutes": ["type": "INTEGER", "description": "Minutos (0 sem limite)."]
                    ],
                    "required": ["sound", "duration_minutes"]
                ]
            ],
            [
                "name": "open_spotify",
                "description": "Abre o Spotify buscando música ou artista.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": ["query": ["type": "STRING", "description": "Busca no Spotify."]],
                    "required": ["query"]
                ]
            ],
            [
                "name": "add_reminder",
                "description": "Adiciona um lembrete pessoal.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "title": ["type": "STRING", "description": "Texto do lembrete."],
                        "dueText": ["type": "STRING", "description": "Quando lembrar (opcional)."]
                    ],
                    "required": ["title"]
                ]
            ],
            [
                "name": "add_task",
                "description": "Adiciona uma tarefa pessoal.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": ["title": ["type": "STRING", "description": "Texto da tarefa."]],
                    "required": ["title"]
                ]
            ],
            [
                "name": "remember_fact",
                "description": "Salva uma memória pessoal.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": ["fact": ["type": "STRING", "description": "Fato para lembrar."]],
                    "required": ["fact"]
                ]
            ]
        ]
        return [["googleSearch": [String: Any]()], ["functionDeclarations": declarations]]
    }

    private func executeTool(name: String, args: [String: Any]) async -> String {
        switch name {
        case "set_timer":
            let secs = (args["seconds"] as? Int) ?? Int((args["seconds"] as? Double) ?? 60)
            let label = (args["label"] as? String) ?? "Timer"
            _ = timerManager.addTimer(seconds: secs, label: label)
            return "Timer \(label) iniciado."
        case "cancel_timers":
            _ = timerManager.cancelAllTimers()
            return "Timers cancelados."
        case "get_weather":
            let city = (args["city"] as? String) ?? settings.defaultCity
            return (try? await WeatherService.fetchWeather(for: city).spokenSummary) ?? "Não consegui consultar o clima."
        case "play_ambient_sound":
            let s = (args["sound"] as? String) ?? "chuva"
            let m = (args["duration_minutes"] as? Int) ?? Int((args["duration_minutes"] as? Double) ?? 0)
            let played = ambientEngine.play(soundName: s, durationMinutes: m)
            return "Tocando \(played.displayLabel)."
        case "stop_ambient_sound":
            ambientEngine.stop()
            return "Som ambiente desligado."
        case "open_spotify":
            let q = (args["query"] as? String) ?? ""
            let encoded = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? q
            if let url = URL(string: "spotify:search:\(encoded)") {
                await UIApplication.shared.open(url)
            }
            return "Abrindo Spotify."
        case "add_reminder":
            let title = (args["title"] as? String) ?? ""
            let due = (args["dueText"] as? String) ?? ""
            personalData.addReminder(title: title, dueText: due)
            return "Lembrete salvo."
        case "add_task":
            let title = (args["title"] as? String) ?? ""
            personalData.addTask(title: title)
            return "Tarefa adicionada."
        case "remember_fact":
            let fact = (args["fact"] as? String) ?? ""
            memoryStore.remember(fact)
            return "Memória salva."
        default:
            return "ok"
        }
    }
}
