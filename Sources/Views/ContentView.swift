import SwiftUI

struct ContentView: View {
    @ObservedObject var coordinator: SmartHubCoordinator
    @State private var showSettings = false
    @State private var showKeyboard = false
    @State private var textInput = ""

    private var statusText: String {
        if coordinator.liveClient.isConnected {
            let caption = coordinator.liveClient.liveCaption.trimmingCharacters(in: .whitespacesAndNewlines)
            if !caption.isEmpty { return caption }
            return coordinator.state == .speaking ? "Falando..." : "Ouvindo..."
        }
        return coordinator.statusBanner
    }

    var body: some View {
        ZStack {
            Color.white.ignoresSafeArea()

            VStack {
                // Topo idêntico à referência
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Me pergunte qualquer coisa...")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Color(red: 0.07, green: 0.09, blue: 0.15))

                        Text(coordinator.audioManager.isBluetoothConnected
                             ? "May · \(coordinator.audioManager.connectedDeviceName)"
                             : "May")
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(Color(red: 0.56, green: 0.56, blue: 0.58))
                    }

                    Spacer()

                    HStack(spacing: 4) {
                        Button {
                            showSettings = true
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(Color(red: 0.56, green: 0.56, blue: 0.58))
                                .frame(width: 36, height: 36)
                        }

                        Button {
                            showKeyboard = false
                            coordinator.stopLiveConversation()
                            coordinator.ambientEngine.stop()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(Color(red: 0.56, green: 0.56, blue: 0.58))
                                .frame(width: 36, height: 36)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)

                Spacer()

                // Centro: Orb sedoso azul-gelo
                VoiceOrbView(
                    state: coordinator.state,
                    audioLevel: coordinator.activeAudioLevel
                ) {
                    showKeyboard = false
                    coordinator.toggleLiveConversation()
                }

                Spacer()

                // Pílulas minimalistas de som ambiente e timers (só quando ativos)
                if coordinator.ambientEngine.currentSound != nil || !coordinator.timerManager.activeTimers.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            if let ambientText = coordinator.ambientEngine.formattedPillText {
                                HStack(spacing: 6) {
                                    Text(ambientText)
                                        .font(.system(size: 12).monospacedDigit())
                                        .foregroundStyle(Color(red: 0.23, green: 0.23, blue: 0.24))
                                    Button {
                                        coordinator.ambientEngine.stop()
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(Color(red: 0.56, green: 0.56, blue: 0.58))
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color(red: 0.95, green: 0.95, blue: 0.97), in: Capsule())
                            }

                            ForEach(coordinator.timerManager.activeTimers) { timer in
                                HStack(spacing: 6) {
                                    Text("\(timer.formattedRemaining) · \(timer.label)")
                                        .font(.system(size: 12).monospacedDigit())
                                        .foregroundStyle(Color(red: 0.23, green: 0.23, blue: 0.24))
                                    Button {
                                        coordinator.timerManager.cancelTimer(id: timer.id)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(Color(red: 0.56, green: 0.56, blue: 0.58))
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color(red: 0.95, green: 0.95, blue: 0.97), in: Capsule())
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                    .padding(.bottom, 8)
                }

                // Rodapé: botão mic à esquerda, status centralizado, botão TI à direita
                if showKeyboard {
                    HStack(spacing: 8) {
                        TextField("Escreva para a May...", text: $textInput)
                            .textFieldStyle(.plain)
                            .foregroundStyle(Color(red: 0.11, green: 0.11, blue: 0.12))
                            .font(.system(size: 15))
                            .onSubmit { sendText() }

                        Button(action: sendText) {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                                .background(Color(red: 0.11, green: 0.11, blue: 0.12), in: Circle())
                        }
                    }
                    .padding(.leading, 18)
                    .padding(.trailing, 6)
                    .padding(.vertical, 6)
                    .background(Color(red: 0.95, green: 0.95, blue: 0.97), in: Capsule())
                    .padding(.horizontal, 20)
                    .padding(.bottom, 16)
                } else {
                    HStack(spacing: 12) {
                        Button {
                            coordinator.toggleLiveConversation()
                        } label: {
                            Image(systemName: "mic.fill")
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(coordinator.isHubRunning ? Color.white : Color(red: 0.28, green: 0.28, blue: 0.29))
                                .frame(width: 48, height: 48)
                                .background(
                                    coordinator.isHubRunning
                                        ? Color(red: 0.11, green: 0.11, blue: 0.12)
                                        : Color(red: 0.95, green: 0.95, blue: 0.97),
                                    in: Circle()
                                )
                        }

                        Text(statusText)
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(Color(red: 0.11, green: 0.11, blue: 0.12))
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity)

                        Button {
                            showKeyboard = true
                        } label: {
                            Text("TI")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(Color(red: 0.28, green: 0.28, blue: 0.29))
                                .frame(width: 48, height: 48)
                                .background(Color(red: 0.95, green: 0.95, blue: 0.97), in: Circle())
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 16)
                }
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(coordinator: coordinator)
        }
    }

    private func sendText() {
        let cmd = textInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return }
        textInput = ""
        showKeyboard = false
        coordinator.submitTextCommand(cmd)
    }
}
