import SwiftUI

struct ContentView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var coordinator: SmartHubCoordinator
    @State private var showSettings = false
    @State private var showHubDrawer = false
    @State private var showKeyboard = false
    @State private var textInput = ""

    private var isDark: Bool { colorScheme == .dark }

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
            (isDark ? Color.black : Color.white)
                .ignoresSafeArea()

            VStack {
                // Topo limpo estilo Apple
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Me pergunte qualquer coisa...")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.primary)

                        Text(coordinator.audioManager.isBluetoothConnected
                             ? "May · \(coordinator.audioManager.connectedDeviceName)"
                             : "May")
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    HStack(spacing: 4) {
                        Button {
                            showSettings = true
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 36, height: 36)
                        }

                        Button {
                            showKeyboard = false
                            coordinator.stopAllActive()
                            coordinator.ambientEngine.stop()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 36, height: 36)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)

                Spacer()

                // Centro: Orb 3D líquido estilo Nova Siri (60fps)
                VoiceOrbView(
                    state: coordinator.state,
                    audioLevel: coordinator.activeAudioLevel
                ) {
                    showKeyboard = false
                    coordinator.toggleConversation()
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
                                    Button {
                                        coordinator.ambientEngine.stop()
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(.ultraThinMaterial, in: Capsule())
                            }

                            ForEach(coordinator.timerManager.activeTimers) { timer in
                                HStack(spacing: 6) {
                                    Text("\(timer.formattedRemaining) · \(timer.label)")
                                        .font(.system(size: 12).monospacedDigit())
                                    Button {
                                        coordinator.timerManager.cancelTimer(id: timer.id)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(.ultraThinMaterial, in: Capsule())
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                    .padding(.bottom, 6)
                }

                // Rodapé: mic à esquerda, status centralizado, TI à direita
                if showKeyboard {
                    HStack(spacing: 8) {
                        TextField("Escreva para a May...", text: $textInput)
                            .textFieldStyle(.plain)
                            .font(.system(size: 15))
                            .onSubmit { sendText() }

                        Button(action: sendText) {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(Color(uiColor: .systemBackground))
                                .frame(width: 34, height: 34)
                                .background(Color.primary, in: Circle())
                        }
                    }
                    .padding(.leading, 18)
                    .padding(.trailing, 6)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
                } else {
                    HStack(spacing: 12) {
                        Button {
                            coordinator.toggleConversation()
                        } label: {
                            Image(systemName: "mic.fill")
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(coordinator.state == .listeningCommand ? Color(uiColor: .systemBackground) : Color.primary)
                                .frame(width: 48, height: 48)
                                .background(
                                    coordinator.state == .listeningCommand ? Color.primary : Color.secondary.opacity(0.14),
                                    in: Circle()
                                )
                        }

                        VStack(spacing: 2) {
                            Text(statusText)
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)

                            if !coordinator.statusSubnote.isEmpty {
                                Text(coordinator.statusSubnote)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity)

                        Button {
                            showKeyboard = true
                        } label: {
                            Text("TI")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(.primary)
                                .frame(width: 48, height: 48)
                                .background(Color.secondary.opacity(0.14), in: Circle())
                        }
                    }
                    .padding(.horizontal, 20)
                }

                // Barrinha sutil para abrir "Seu dia" (arrastar para cima ou tocar)
                Button {
                    showHubDrawer = true
                } label: {
                    Capsule()
                        .fill(Color.secondary.opacity(0.35))
                        .frame(width: 38, height: 4)
                        .padding(.vertical, 8)
                }
            }
        }
        .gesture(
            DragGesture(minimumDistance: 30)
                .onEnded { value in
                    if value.translation.height < -60 {
                        showHubDrawer = true
                    }
                }
        )
        .sheet(isPresented: $showHubDrawer) {
            HubDrawerView(coordinator: coordinator)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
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
