import SwiftUI

struct SettingsView: View {
    @ObservedObject var coordinator: SmartHubCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var showAdvanced = false
    @State private var newWebhookName = ""
    @State private var newWebhookURL = ""

    private let liveModels = [
        ("gemini-2.5-flash-native-audio-preview-12-2025", "Gemini 2.5 Flash Live"),
        ("gemini-live-1", "Gemini Live 1 (GA)"),
        ("gemini-3.1-flash-live-preview", "Gemini 3.1 Flash Live"),
        ("gemini-4-live", "Gemini 4 Live")
    ]

    private let voices = [
        ("Aoede", "Aoede (feminina · calorosa)"),
        ("Kore", "Kore (feminina · clara)"),
        ("Zephyr", "Zephyr (feminina · suave)"),
        ("Puck", "Puck (masculina · leve)"),
        ("Charon", "Charon (masculina · calma)"),
        ("Fenrir", "Fenrir (masculina · grave)")
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section("Gemini Live (Tempo Real)") {
                    SecureField("Chave da API (Google AI Studio)", text: $coordinator.settings.geminiAPIKey)

                    Picker("Modelo Live", selection: $coordinator.settings.liveModel) {
                        ForEach(liveModels, id: \.0) { id, label in
                            Text(label).tag(id)
                        }
                    }

                    Picker("Voz da Aura", selection: $coordinator.settings.liveVoice) {
                        ForEach(voices, id: \.0) { id, label in
                            Text(label).tag(id)
                        }
                    }

                    Toggle("Usar microfone da JBL Go 2 (HFP)", isOn: $coordinator.settings.preferBluetoothMic)
                    Toggle("Manter tela ligada", isOn: $coordinator.settings.keepScreenAwake)
                }

                Section("Você & Memória") {
                    TextField("Seu nome", text: $coordinator.memoryStore.userName)
                    TextField("Sua cidade (clima & briefing)", text: $coordinator.settings.defaultCity)

                    if coordinator.memoryStore.facts.isEmpty {
                        Text("Nenhuma memória salva ainda.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(coordinator.memoryStore.facts, id: \.self) { fact in
                            Text("• \(fact)").font(.caption)
                        }
                        Button("Limpar memórias", role: .destructive) {
                            coordinator.memoryStore.clearAll()
                        }
                    }
                }

                Section {
                    DisclosureGroup("Avançado · Casa Inteligente", isExpanded: $showAdvanced) {
                        TextField("URL Home Assistant", text: $coordinator.settings.homeAssistantURL)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .keyboardType(.URL)

                        SecureField("Long-Lived Access Token", text: $coordinator.settings.homeAssistantToken)

                        Button("Sincronizar Home Assistant") {
                            Task {
                                await coordinator.smartHome.refreshHomeAssistantDevices(
                                    baseURL: coordinator.settings.homeAssistantURL,
                                    token: coordinator.settings.homeAssistantToken
                                )
                            }
                        }

                        if !coordinator.smartHome.lastStatusMessage.isEmpty {
                            Text(coordinator.smartHome.lastStatusMessage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        ForEach(coordinator.settings.customWebhooks) { hook in
                            VStack(alignment: .leading) {
                                Text(hook.name).font(.subheadline.bold())
                                Text(hook.url).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .onDelete { offsets in
                            coordinator.settings.customWebhooks.remove(atOffsets: offsets)
                        }

                        TextField("Webhook · Nome", text: $newWebhookName)
                        TextField("Webhook · URL HTTP", text: $newWebhookURL)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .keyboardType(.URL)

                        Button("Adicionar Webhook") {
                            let name = newWebhookName.trimmingCharacters(in: .whitespacesAndNewlines)
                            let url = newWebhookURL.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !name.isEmpty, !url.isEmpty else { return }
                            coordinator.settings.customWebhooks.append(CustomWebhook(name: name, url: url))
                            newWebhookName = ""
                            newWebhookURL = ""
                        }
                    }
                }
            }
            .navigationTitle("aura · ajustes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Concluir") {
                        coordinator.resumeIdleMode()
                        dismiss()
                    }
                }
            }
        }
    }
}
