import Foundation
import UIKit

#if ENABLE_HOMEKIT
import HomeKit
#endif

struct SmartDeviceSummary: Identifiable, Equatable {
    let id: String
    let name: String
    let state: String
    let domain: String
}

@MainActor
final class SmartHomeService: ObservableObject {
    @Published private(set) var devices: [SmartDeviceSummary] = []
    @Published private(set) var lastStatusMessage: String = ""

    #if ENABLE_HOMEKIT
    private let homeManager = HMHomeManager()
    #endif

    // MARK: - Home Assistant REST API

    func refreshHomeAssistantDevices(baseURL: String, token: String) async {
        let cleanBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !cleanBase.isEmpty, !token.isEmpty,
              let url = URL(string: "\(cleanBase)/api/states") else {
            return
        }

        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 8

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                lastStatusMessage = "Erro ao conectar ao Home Assistant."
                return
            }

            if let json = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                let supportedDomains: Set<String> = ["light", "switch", "fan", "climate", "scene", "script", "cover", "media_player"]
                let parsed: [SmartDeviceSummary] = json.compactMap { item in
                    guard let entityId = item["entity_id"] as? String,
                          let state = item["state"] as? String else { return nil }
                    let domain = entityId.split(separator: ".").first.map(String.init) ?? ""
                    guard supportedDomains.contains(domain) else { return nil }
                    let attrs = item["attributes"] as? [String: Any]
                    let friendly = (attrs?["friendly_name"] as? String) ?? entityId
                    return SmartDeviceSummary(id: entityId, name: friendly, state: state, domain: domain)
                }
                devices = parsed.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                lastStatusMessage = "\(devices.count) dispositivos carregados do Home Assistant."
            }
        } catch {
            lastStatusMessage = "Home Assistant offline: \(error.localizedDescription)"
        }
    }

    func callHomeAssistantService(
        baseURL: String,
        token: String,
        domain: String,
        service: String,
        entityId: String,
        extraData: [String: Any] = [:]
    ) async -> String {
        let cleanBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !cleanBase.isEmpty, !token.isEmpty else {
            return "O Home Assistant não está configurado nos Ajustes do app."
        }
        guard let url = URL(string: "\(cleanBase)/api/services/\(domain)/\(service)") else {
            return "URL do Home Assistant inválida."
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 8

        var payload = extraData
        if !entityId.isEmpty {
            payload["entity_id"] = entityId
        }
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return "O Home Assistant rejeitou o comando para \(entityId)."
            }
            await refreshHomeAssistantDevices(baseURL: baseURL, token: token)
            return "Comando \(service) enviado para \(entityId) com sucesso."
        } catch {
            return "Não consegui falar com o Home Assistant: \(error.localizedDescription)"
        }
    }

    // MARK: - Custom Local Webhooks (Tuya / ESPHome / MQTT HTTP Bridge)

    func triggerWebhook(_ webhook: CustomWebhook) async -> String {
        guard let url = URL(string: webhook.url.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return "URL inválida no webhook \(webhook.name)."
        }
        var request = URLRequest(url: url)
        request.httpMethod = webhook.method.uppercased()
        request.timeoutInterval = 8
        if !webhook.body.isEmpty && request.httpMethod != "GET" {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(webhook.body.utf8)
        }

        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                return "Automação '\(webhook.name)' executada."
            }
            return "Webhook '\(webhook.name)' retornou erro HTTP."
        } catch {
            return "Falha ao chamar '\(webhook.name)': \(error.localizedDescription)"
        }
    }

    // MARK: - Apple Shortcuts (funciona inclusive com conta Apple gratuita para acionar cenas HomeKit!)

    func runAppleShortcut(name: String, inputText: String? = nil) -> String {
        let encodedName = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? name
        var urlString = "shortcuts://run-shortcut?name=\(encodedName)"
        if let inputText, !inputText.isEmpty,
           let encodedInput = inputText.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            urlString += "&input=text&text=\(encodedInput)"
        }
        guard let url = URL(string: urlString) else {
            return "Nome de atalho inválido."
        }
        UIApplication.shared.open(url)
        return "Executando o Atalho da Apple '\(name)'."
    }

    // MARK: - HomeKit Nativo (ativado quando compilado com ENABLE_HOMEKIT e conta Developer paga)

    func controlNativeHomeKit(accessoryName: String, turnOn: Bool) async -> String {
        #if ENABLE_HOMEKIT
        for home in homeManager.homes {
            for accessory in home.accessories where accessory.name.localizedCaseInsensitiveContains(accessoryName) {
                for service in accessory.services {
                    if let powerChar = service.characteristics.first(where: { $0.characteristicType == HMCharacteristicTypePowerState }) {
                        do {
                            try await powerChar.writeValue(turnOn)
                            return "\(accessory.name) foi \(turnOn ? "ligado" : "desligado") via HomeKit."
                        } catch {
                            return "Erro ao controlar \(accessory.name) no HomeKit: \(error.localizedDescription)"
                        }
                    }
                }
            }
        }
        return "Não encontrei o acessório '\(accessoryName)' no HomeKit."
        #else
        return "HomeKit nativo desativado nesta compilação gratuita. Use Home Assistant ou um Atalho da Apple para controlar '\(accessoryName)'."
        #endif
    }
}
