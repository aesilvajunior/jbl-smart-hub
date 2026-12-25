import SwiftUI

struct SettingsView: View {
    @ObservedObject var coordinator: SmartHubCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var newWebhookName = ""
    @State private var newWebhookURL = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Inteligência Artificial") {
                    Picker("Provedor", selection: $coordinator.settings.aiProvider) {
                        ForEach(AIProvider.allCases) { provider in
                            Text(provider.displayName).tag(provider)
                        }
                    }
                    .onChange(of: coordinator.settings.aiProvider) { _, newValue in
                        coordinator.settings.aiModel = newValue.defaultModel
                    }

                    TextField("Modelo (ex: gemini-2.5-flash)", text: $coordinator.settings.aiModel)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)

                    if coordinator.settings.aiProvider == .gemini {
                        SecureField("Gemini API Key", text: $coordinator.settings.geminiAPIKey)
                    } else {
                        SecureField("OpenAI API Key", text: $coordinator.settings.openAIAPIKey)
                    }
                }

                Section("Ativação e Áudio (JBL Go 2)") {
                    Picker("Modo de Ativação", selection: $coordinator.settings.activationMode) {
                        ForEach(ActivationMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }

                    TextField("Palavras de ativação (separadas por vírgula)", text: $coordinator.settings.wakeWordsRaw)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)

                    Toggle("Usar microfone da JBL Go 2 (HFP)", isOn: $coordinator.settings.preferBluetoothMic)
                    Toggle("Manter tela ligada (modo Echo Show)", isOn: $coordinator.settings.keepScreenAwake)
                    Toggle("Keep-alive em segundo plano", isOn: $coordinator.settings.backgroundKeepAlive)

                    TextField("Cidade padrão para clima", text: $coordinator.settings.defaultCity)
                }

                Section("Home Assistant (Casa Inteligente)") {
                    TextField("URL (ex: http://homeassistant.local:8123)", text: $coordinator.settings.homeAssistantURL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)

                    SecureField("Long-Lived Access Token", text: $coordinator.settings.homeAssistantToken)

                    Button("Sincronizar Dispositivos Agora") {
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
                }

                Section("Webhooks Locais (Tuya / ESPHome / MQTT)") {
                    ForEach(coordinator.settings.customWebhooks) { hook in
                        VStack(alignment: .leading) {
                            Text(hook.name).font(.subheadline.bold())
                            Text(hook.url).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { offsets in
                        coordinator.settings.customWebhooks.remove(atOffsets: offsets)
                    }

                    TextField("Nome (ex: Ligar Abajur)", text: $newWebhookName)
                    TextField("URL HTTP (ex: http://192.168.1.50/toggle)", text: $newWebhookURL)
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

                Section("Sobre HomeKit Nativo") {
                    Text("Para instalar com conta Apple gratuita (Sideloadly/AltStore), o entitlement nativo do HomeKit fica desativado por padrão. Você ainda pode controlar seus acessórios HomeKit pelo Home Assistant ou pedindo para a assistente rodar um Atalho da Apple (Shortcuts).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Concluir") {
                        if coordinator.isHubRunning {
                            coordinator.resumeIdleMode()
                        }
                        dismiss()
                    }
                }
            }
        }
    }
}
