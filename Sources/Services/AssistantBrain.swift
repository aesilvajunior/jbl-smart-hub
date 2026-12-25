import Foundation

struct AssistantResponse {
    let spokenReply: String
    let toolSummary: String?
}

@MainActor
final class AssistantBrain {
    private let timerManager: TimerManager
    private let smartHome: SmartHomeService

    private var history: [(role: String, text: String)] = []

    init(timerManager: TimerManager, smartHome: SmartHomeService) {
        self.timerManager = timerManager
        self.smartHome = smartHome
    }

    func resetConversation() {
        history.removeAll()
    }

    func process(command: String, settings: AppSettings) async -> AssistantResponse {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return AssistantResponse(spokenReply: "Não entendi o comando. Pode repetir?", toolSummary: nil)
        }

        // 1. Atalhos locais instantâneos (funcionam mesmo sem chave de API configurada)
        if let localResponse = await tryLocalIntent(trimmed, settings: settings) {
            return localResponse
        }

        // 2. Se não houver API key configurada, orienta o usuário
        guard !settings.activeAPIKey.isEmpty else {
            return AssistantResponse(
                spokenReply: "Para conversas inteligentes, adicione sua chave da API do Gemini ou da OpenAI nos Ajustes do app.",
                toolSummary: "Sem chave de API configurada"
            )
        }

        // 3. Chama Gemini ou OpenAI com instruções de ferramentas em JSON estruturado
        do {
            let systemPrompt = buildSystemPrompt(settings: settings)
            let rawJSON: String
            switch settings.aiProvider {
            case .gemini:
                rawJSON = try await callGemini(
                    userText: trimmed,
                    systemPrompt: systemPrompt,
                    apiKey: settings.activeAPIKey,
                    model: settings.aiModel
                )
            case .openai:
                rawJSON = try await callOpenAI(
                    userText: trimmed,
                    systemPrompt: systemPrompt,
                    apiKey: settings.activeAPIKey,
                    model: settings.aiModel
                )
            }

            let response = await interpretAndExecute(rawJSON: rawJSON, settings: settings)
            appendHistory(user: trimmed, assistant: response.spokenReply)
            return response
        } catch {
            return AssistantResponse(
                spokenReply: "Desculpe, ocorreu um erro ao consultar a inteligência artificial.",
                toolSummary: error.localizedDescription
            )
        }
    }

    // MARK: - Local Fast-Path Intents

    private func tryLocalIntent(_ text: String, settings: AppSettings) async -> AssistantResponse? {
        let lower = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).lowercased()

        if lower.contains("que horas") || lower == "horas" || lower.contains("horario atual") {
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "pt_BR")
            fmt.timeStyle = .short
            let timeStr = fmt.string(from: Date())
            return AssistantResponse(spokenReply: "Agora são \(timeStr).", toolSummary: "Relógio local")
        }

        if lower.contains("cancelar timer") || lower.contains("cancela o timer") || lower.contains("parar timer") {
            let count = timerManager.cancelAllTimers()
            let reply = count > 0 ? "Pronto, cancelei \(count) timer." : "Não há nenhum timer ativo no momento."
            return AssistantResponse(spokenReply: reply, toolSummary: "Timers")
        }

        // Ex: "timer de 5 minutos" ou "alarme de 30 segundos"
        if (lower.contains("timer") || lower.contains("temporizador") || lower.contains("cronometro")),
           let seconds = extractDurationSeconds(from: lower) {
            _ = timerManager.addTimer(seconds: seconds, label: "Timer de voz")
            return AssistantResponse(
                spokenReply: "Certo, iniciei um timer de \(formatDurationSpoken(seconds)).",
                toolSummary: "Timer: \(formatDurationSpoken(seconds))"
            )
        }

        // Se não tiver API key e o usuário pedir clima
        if settings.activeAPIKey.isEmpty && (lower.contains("clima") || lower.contains("tempo") || lower.contains("temperatura")) {
            do {
                let weather = try await WeatherService.fetchWeather(for: settings.defaultCity)
                return AssistantResponse(spokenReply: weather.spokenSummary, toolSummary: "Clima (\(weather.city))")
            } catch {
                return AssistantResponse(spokenReply: "Não consegui consultar o clima agora.", toolSummary: "Clima erro")
            }
        }

        return nil
    }

    // MARK: - AI Prompt & Execution

    private func buildSystemPrompt(settings: AppSettings) -> String {
        let nowFmt = DateFormatter()
        nowFmt.locale = Locale(identifier: "pt_BR")
        nowFmt.dateStyle = .full
        nowFmt.timeStyle = .short

        let haList: String
        if smartHome.devices.isEmpty {
            haList = "Nenhum dispositivo Home Assistant carregado."
        } else {
            haList = smartHome.devices.prefix(40).map { "- \($0.id) (\($0.name)): \($0.state)" }.joined(separator: "\n")
        }

        let webhookList: String
        if settings.customWebhooks.isEmpty {
            webhookList = "Nenhum webhook customizado."
        } else {
            webhookList = settings.customWebhooks.map { "- \($0.name)" }.joined(separator: "\n")
        }

        return """
        Você é a assistente inteligente da JBL Go 2 (estilo Alexa/HomePod), respondendo em português do Brasil.
        Suas respostas serão lidas em voz alta no alto-falante: seja natural, simpática e concisa (1 a 3 frases curtas, sem markdown).
        Data e hora atual: \(nowFmt.string(from: Date())).
        Cidade padrão do usuário: \(settings.defaultCity).

        Dispositivos Home Assistant disponíveis:
        \(haList)

        Webhooks customizados disponíveis:
        \(webhookList)

        SEMPRE responda estritamente em JSON válido com este formato:
        {
          "reply": "texto curto para falar em voz alta",
          "action": "none" | "set_timer" | "cancel_timers" | "get_weather" | "home_assistant" | "run_shortcut" | "trigger_webhook" | "homekit_control",
          "params": { ... }
        }

        Regras para "params":
        - set_timer: {"seconds": 300, "label": "Macarrão"}
        - cancel_timers: {}
        - get_weather: {"city": "São Paulo"}
        - home_assistant: {"domain": "light", "service": "turn_on", "entity_id": "light.sala"}
        - run_shortcut: {"name": "Nome do Atalho", "input": ""}
        - trigger_webhook: {"name": "Nome do Webhook"}
        - homekit_control: {"accessory": "Luz da Sala", "turn_on": true}
        - none: {}
        """
    }

    private func interpretAndExecute(rawJSON: String, settings: AppSettings) async -> AssistantResponse {
        let cleaned = rawJSON
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let data = cleaned.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return AssistantResponse(spokenReply: cleaned, toolSummary: nil)
        }

        let reply = (obj["reply"] as? String) ?? "Feito."
        let action = (obj["action"] as? String) ?? "none"
        let params = (obj["params"] as? [String: Any]) ?? [:]

        switch action {
        case "set_timer":
            let seconds = (params["seconds"] as? Int) ?? Int((params["seconds"] as? Double) ?? 60)
            let label = (params["label"] as? String) ?? "Timer"
            _ = timerManager.addTimer(seconds: seconds, label: label)
            return AssistantResponse(spokenReply: reply, toolSummary: "Timer criado: \(label) (\(formatDurationSpoken(seconds)))")

        case "cancel_timers":
            let count = timerManager.cancelAllTimers()
            return AssistantResponse(spokenReply: reply, toolSummary: "\(count) timer(s) cancelado(s)")

        case "get_weather":
            let city = (params["city"] as? String) ?? settings.defaultCity
            do {
                let report = try await WeatherService.fetchWeather(for: city)
                return AssistantResponse(spokenReply: report.spokenSummary, toolSummary: "Clima: \(report.city)")
            } catch {
                return AssistantResponse(spokenReply: "Não consegui obter a previsão do tempo para \(city).", toolSummary: "Erro no clima")
            }

        case "home_assistant":
            let domain = (params["domain"] as? String) ?? "homeassistant"
            let service = (params["service"] as? String) ?? "toggle"
            let entityId = (params["entity_id"] as? String) ?? ""
            let result = await smartHome.callHomeAssistantService(
                baseURL: settings.homeAssistantURL,
                token: settings.homeAssistantToken,
                domain: domain,
                service: service,
                entityId: entityId
            )
            return AssistantResponse(spokenReply: reply, toolSummary: result)

        case "run_shortcut":
            let name = (params["name"] as? String) ?? ""
            let input = params["input"] as? String
            let result = smartHome.runAppleShortcut(name: name, inputText: input)
            return AssistantResponse(spokenReply: reply, toolSummary: result)

        case "trigger_webhook":
            let name = (params["name"] as? String) ?? ""
            if let hook = settings.customWebhooks.first(where: { $0.name.localizedCaseInsensitiveContains(name) }) {
                let result = await smartHome.triggerWebhook(hook)
                return AssistantResponse(spokenReply: reply, toolSummary: result)
            }
            return AssistantResponse(spokenReply: "Não encontrei o webhook \(name) nas configurações.", toolSummary: "Webhook não encontrado")

        case "homekit_control":
            let accessory = (params["accessory"] as? String) ?? ""
            let turnOn = (params["turn_on"] as? Bool) ?? true
            let result = await smartHome.controlNativeHomeKit(accessoryName: accessory, turnOn: turnOn)
            return AssistantResponse(spokenReply: result, toolSummary: "HomeKit")

        default:
            return AssistantResponse(spokenReply: reply, toolSummary: nil)
        }
    }

    // MARK: - Provider HTTP Clients

    private func callGemini(userText: String, systemPrompt: String, apiKey: String, model: String) async throws -> String {
        let modelName = model.isEmpty ? AIProvider.gemini.defaultModel : model
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(modelName):generateContent?key=\(apiKey)") else {
            throw URLError(.badURL)
        }

        var contents: [[String: Any]] = history.suffix(6).map { item in
            [
                "role": item.role == "assistant" ? "model" : "user",
                "parts": [["text": item.text]]
            ]
        }
        contents.append(["role": "user", "parts": [["text": userText]]])

        let body: [String: Any] = [
            "system_instruction": ["parts": [["text": systemPrompt]]],
            "contents": contents,
            "generationConfig": [
                "temperature": 0.4,
                "responseMimeType": "application/json"
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 20
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let errText = String(data: data, encoding: .utf8) ?? "Erro HTTP"
            throw NSError(domain: "GeminiAPI", code: (response as? HTTPURLResponse)?.statusCode ?? 500, userInfo: [NSLocalizedDescriptionKey: errText])
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let text = parts.first?["text"] as? String else {
            throw NSError(domain: "GeminiAPI", code: -1, userInfo: [NSLocalizedDescriptionKey: "Resposta inválida do Gemini."])
        }
        return text
    }

    private func callOpenAI(userText: String, systemPrompt: String, apiKey: String, model: String) async throws -> String {
        let modelName = model.isEmpty ? AIProvider.openai.defaultModel : model
        guard let url = URL(string: "https://api.openai.com/v1/chat/completions") else {
            throw URLError(.badURL)
        }

        var messages: [[String: String]] = [["role": "system", "content": systemPrompt]]
        for item in history.suffix(6) {
            messages.append(["role": item.role, "content": item.text])
        }
        messages.append(["role": "user", "content": userText])

        let body: [String: Any] = [
            "model": modelName,
            "messages": messages,
            "temperature": 0.4,
            "response_format": ["type": "json_object"]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 20
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let errText = String(data: data, encoding: .utf8) ?? "Erro HTTP"
            throw NSError(domain: "OpenAIAPI", code: (response as? HTTPURLResponse)?.statusCode ?? 500, userInfo: [NSLocalizedDescriptionKey: errText])
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw NSError(domain: "OpenAIAPI", code: -1, userInfo: [NSLocalizedDescriptionKey: "Resposta inválida da OpenAI."])
        }
        return content
    }

    private func appendHistory(user: String, assistant: String) {
        history.append(("user", user))
        history.append(("assistant", assistant))
        if history.count > 12 {
            history.removeFirst(history.count - 12)
        }
    }

    // MARK: - Helpers

    private func extractDurationSeconds(from text: String) -> Int? {
        let pattern = #"(\d+)\s*(hora|horas|minuto|minutos|min|segundo|segundos|seg)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else { return nil }

        var total = 0
        for match in matches {
            let value = Int(nsText.substring(with: match.range(at: 1))) ?? 0
            let unit = nsText.substring(with: match.range(at: 2))
            if unit.hasPrefix("hora") {
                total += value * 3600
            } else if unit.hasPrefix("min") {
                total += value * 60
            } else {
                total += value
            }
        }
        return total > 0 ? total : nil
    }

    private func formatDurationSpoken(_ seconds: Int) -> String {
        if seconds >= 3600 {
            let h = seconds / 3600
            let m = (seconds % 3600) / 60
            return m > 0 ? "\(h) hora(s) e \(m) minuto(s)" : "\(h) hora(s)"
        } else if seconds >= 60 {
            let m = seconds / 60
            let s = seconds % 60
            return s > 0 ? "\(m) minuto(s) e \(s) segundo(s)" : "\(m) minuto(s)"
        }
        return "\(seconds) segundo(s)"
    }
}
