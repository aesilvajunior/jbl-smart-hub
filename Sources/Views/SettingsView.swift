import SwiftUI

struct SettingsView: View {
    @ObservedObject var coordinator: SmartHubCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var showConnection = false
    @State private var showSmartHome = false
    @State private var newWebhookName = ""
    @State private var newWebhookURL = ""

    private let voices = [
        ("Aoede", "Aoede (calorosa e natural)"),
        ("Kore", "Kore (clara e direta)"),
        ("Zephyr", "Zephyr (suave)"),
        ("Puck", "Puck (leve)"),
        ("Charon", "Charon (calma)"),
        ("Fenrir", "Fenrir (grave)")
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section("Você") {
                    TextField("Como a May deve te chamar", text: $coordinator.memoryStore.userName)
                    TextField("Sua cidade", text: $coordinator.settings.defaultCity)

                    Picker("Aparência", selection: $coordinator.settings.themePreference) {
                        Text("Automático (claro/escuro)").tag("auto")
                        Text("Sempre claro").tag("light")
                        Text("Sempre escuro").tag("dark")
                    }
                }

                Section("Voz & Áudio (JBL Go 2)") {
                    Picker("Voz da May", selection: $coordinator.settings.liveVoice) {
                        ForEach(voices, id: \.0) { id, label in
                            Text(label).tag(id)
                        }
                    }

                    Picker("Qualidade na JBL Go 2", selection: $coordinator.settings.audioMode) {
                        Text("Áudio HD (A2DP · Recomendado)").tag("hd")
                        Text("Conversa contínua (Live)").tag("live")
                    }

                    Toggle("Usar microfone da JBL Go 2", isOn: $coordinator.settings.preferBluetoothMic)
                    Toggle("Manter tela ligada", isOn: $coordinator.settings.keepScreenAwake)

                    Button("Testar voz na JBL") {
                        dismiss()
                        coordinator.testVoiceOnJBL()
                    }
                }

                Section("Memórias da May") {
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
                    DisclosureGroup("Conexão", isExpanded: $showConnection) {
                        SecureField("Chave pessoal (AIza...)", text: $coordinator.settings.geminiAPIKey)
                    }

                    DisclosureGroup("Avançado · Casa Inteligente", isExpanded: $showSmartHome) {
                        TextField("URL Home Assistant", text: $coordinator.settings.homeAssistantURL)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .keyboardType(.URL)
                        SecureField("Long-Lived Access Token", text: $coordinator.settings.homeAssistantToken)
                        TextField("Webhook · Nome", text: $newWebhookName)
                        TextField("Webhook · URL HTTP", text: $newWebhookURL)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .keyboardType(.URL)
                        Button("Adicionar Webhook") {
                            let n = newWebhookName.trimmingCharacters(in: .whitespacesAndNewlines)
                            let u = newWebhookURL.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !n.isEmpty, !u.isEmpty else { return }
                            coordinator.settings.customWebhooks.append(CustomWebhook(name: n, url: u))
                            newWebhookName = ""
                            newWebhookURL = ""
                        }
                    }
                }
            }
            .navigationTitle("Ajustes")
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
