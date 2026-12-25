import SwiftUI

struct ContentView: View {
    @ObservedObject var coordinator: SmartHubCoordinator
    @State private var showSettings = false
    @State private var textInput = ""

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.05, green: 0.06, blue: 0.10), Color.black],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                VStack(spacing: 16) {
                    connectionHeader

                    if !coordinator.timerManager.activeTimers.isEmpty {
                        activeTimersStrip
                    }

                    Spacer(minLength: 4)

                    VoiceOrbView(
                        state: coordinator.state,
                        audioLevel: coordinator.voiceEngine.audioLevel
                    ) {
                        if coordinator.state == .listeningCommand || coordinator.state == .speaking {
                            coordinator.interruptCurrentAction()
                        } else {
                            coordinator.triggerActiveListening(source: "Toque na tela")
                        }
                    }

                    VStack(spacing: 6) {
                        Text(coordinator.statusBanner)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white.opacity(0.9))
                            .multilineTextAlignment(.center)

                        if !coordinator.voiceEngine.liveTranscript.isEmpty && coordinator.state == .listeningCommand {
                            Text("“\(coordinator.voiceEngine.liveTranscript)”")
                                .font(.callout.italic())
                                .foregroundStyle(.orange)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal)
                        }
                    }
                    .padding(.horizontal)

                    hubControlButtons

                    if !coordinator.smartHome.devices.isEmpty {
                        quickDevicesStrip
                    }

                    conversationFeed

                    textCommandBar
                }
                .padding(.vertical, 12)
            }
            .navigationTitle("JBL Smart Hub")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .foregroundStyle(.white)
                    }
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView(coordinator: coordinator)
            }
        }
    }

    private var connectionHeader: some View {
        HStack(spacing: 10) {
            Image(systemName: coordinator.audioManager.isBluetoothConnected ? "hifispeaker.fill" : "iphone")
                .font(.title3)
                .foregroundStyle(coordinator.audioManager.isJBLDetected ? .orange : (coordinator.audioManager.isBluetoothConnected ? .cyan : .gray))

            VStack(alignment: .leading, spacing: 2) {
                Text(coordinator.audioManager.connectedDeviceName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("\(coordinator.audioManager.activeProfile.rawValue) • Mic: \(coordinator.audioManager.activeInputName)")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }

            Spacer()

            Circle()
                .fill(coordinator.isHubRunning ? Color.green : Color.gray.opacity(0.5))
                .frame(width: 10, height: 10)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal)
    }

    private var hubControlButtons: some View {
        HStack(spacing: 12) {
            Button {
                coordinator.toggleHub()
            } label: {
                Label(
                    coordinator.isHubRunning ? "Pausar Hub" : "Ativar Hub",
                    systemImage: coordinator.isHubRunning ? "pause.circle.fill" : "power.circle.fill"
                )
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(coordinator.isHubRunning ? Color.red.opacity(0.25) : Color.orange, in: Capsule())
                .foregroundStyle(.white)
            }

            Button {
                coordinator.triggerActiveListening(source: "Botão Falar")
            } label: {
                Label("Falar Agora", systemImage: "mic.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.white.opacity(0.12), in: Capsule())
                    .foregroundStyle(.white)
            }
        }
    }

    private var activeTimersStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(coordinator.timerManager.activeTimers) { timer in
                    HStack(spacing: 8) {
                        Image(systemName: "timer")
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(timer.label)
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.75))
                            Text(timer.formattedRemaining)
                                .font(.callout.monospacedDigit().bold())
                                .foregroundStyle(.white)
                        }
                        Button {
                            coordinator.timerManager.cancelTimer(id: timer.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.white.opacity(0.6))
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(.horizontal)
        }
    }

    private var quickDevicesStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(coordinator.smartHome.devices.prefix(12)) { device in
                    let isOn = device.state.lowercased() == "on"
                    Button {
                        Task {
                            _ = await coordinator.smartHome.callHomeAssistantService(
                                baseURL: coordinator.settings.homeAssistantURL,
                                token: coordinator.settings.homeAssistantToken,
                                domain: device.domain,
                                service: isOn ? "turn_off" : "turn_on",
                                entityId: device.id
                            )
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: isOn ? "lightbulb.fill" : "lightbulb")
                                .foregroundStyle(isOn ? .yellow : .gray)
                            Text(device.name)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(isOn ? Color.yellow.opacity(0.22) : Color.white.opacity(0.08), in: Capsule())
                    }
                }
            }
            .padding(.horizontal)
        }
    }

    private var conversationFeed: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if coordinator.messages.isEmpty {
                        Text("Dica: pareie sua JBL Go 2 nos Ajustes do iPhone, toque em Ativar Hub e diga “Ei JBL, que horas são?” ou aperte Play na caixinha.")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.55))
                            .padding()
                            .frame(maxWidth: .infinity, alignment: .center)
                    } else {
                        ForEach(coordinator.messages) { msg in
                            VStack(alignment: msg.role == .user ? .trailing : .leading, spacing: 4) {
                                Text(msg.text)
                                    .font(.subheadline)
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 9)
                                    .background(
                                        msg.role == .user ? Color.orange.opacity(0.32) : Color.white.opacity(0.10),
                                        in: RoundedRectangle(cornerRadius: 14)
                                    )

                                if let summary = msg.toolSummary, !summary.isEmpty {
                                    Text(summary)
                                        .font(.caption2)
                                        .foregroundStyle(.cyan.opacity(0.85))
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: msg.role == .user ? .trailing : .leading)
                            .id(msg.id)
                        }
                    }
                }
                .padding(.horizontal)
            }
            .frame(maxHeight: 220)
            .onChange(of: coordinator.messages.count) { _, _ in
                if let lastId = coordinator.messages.last?.id {
                    withAnimation {
                        proxy.scrollTo(lastId, anchor: .bottom)
                    }
                }
            }
        }
    }

    private var textCommandBar: some View {
        HStack(spacing: 8) {
            TextField("Digite um comando para testar...", text: $textInput)
                .textFieldStyle(.plain)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.white.opacity(0.09), in: Capsule())
                .foregroundStyle(.white)
                .onSubmit { sendText() }

            Button(action: sendText) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal)
    }

    private func sendText() {
        let cmd = textInput
        textInput = ""
        coordinator.submitTextCommand(cmd)
    }
}
