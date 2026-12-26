import SwiftUI

struct ContentView: View {
    @ObservedObject var coordinator: SmartHubCoordinator
    @State private var showSettings = false
    @State private var showKeyboard = false
    @State private var textInput = ""

    private var whisperText: String {
        switch coordinator.state {
        case .listeningCommand:
            let live = coordinator.voiceEngine.liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
            return live.isEmpty ? "ouvindo..." : "“\(live)”"
        case .thinking:
            return "pensando..."
        case .speaking:
            return coordinator.messages.last(where: { $0.role == .assistant })?.text ?? ""
        case .listeningWakeWord:
            let wake = coordinator.settings.wakeWords.first ?? "aura"
            return "diga “\(wake)”"
        case .standby:
            return "toque para falar"
        }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack {
                // Topo ultra-minimalista
                HStack {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(coordinator.isHubRunning ? Color.white : Color.white.opacity(0.25))
                            .frame(width: 6, height: 6)
                            .shadow(color: coordinator.isHubRunning ? .white.opacity(0.75) : .clear, radius: 6)

                        Text("aura")
                            .font(.system(size: 12, weight: .medium))
                            .tracking(3.0)
                            .foregroundStyle(Color.white.opacity(0.48))
                    }

                    Spacer()

                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.38))
                            .frame(width: 36, height: 36)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 8)

                Spacer()

                // Centro: somente o Orb + sussurro discreto
                VStack(spacing: 34) {
                    VoiceOrbView(
                        state: coordinator.state,
                        audioLevel: coordinator.voiceEngine.audioLevel
                    ) {
                        showKeyboard = false
                        if coordinator.state == .listeningCommand || coordinator.state == .speaking {
                            coordinator.interruptCurrentAction()
                        } else {
                            coordinator.triggerActiveListening(source: "Orb")
                        }
                    }

                    VStack(spacing: 6) {
                        Text(whisperText)
                            .font(.system(size: 15, weight: .regular))
                            .foregroundStyle(Color.white.opacity(0.72))
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                            .padding(.horizontal, 32)

                        if coordinator.audioManager.isBluetoothConnected {
                            Text(coordinator.audioManager.connectedDeviceName.lowercased())
                                .font(.system(size: 11, weight: .regular))
                                .tracking(1.2)
                                .foregroundStyle(Color.white.opacity(0.30))
                        }
                    }
                    .frame(minHeight: 54)
                }

                Spacer()

                // Rodapé discreto (timers ativos + ícone opcional de teclado)
                if showKeyboard {
                    HStack(spacing: 8) {
                        TextField("digite um comando...", text: $textInput)
                            .textFieldStyle(.plain)
                            .foregroundStyle(.white)
                            .font(.system(size: 15))
                            .onSubmit { sendText() }

                        Button(action: sendText) {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.black)
                                .frame(width: 32, height: 32)
                                .background(Color.white, in: Circle())
                        }
                    }
                    .padding(.leading, 16)
                    .padding(.trailing, 6)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.08), in: Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 1))
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
                } else {
                    HStack {
                        if !coordinator.timerManager.activeTimers.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(coordinator.timerManager.activeTimers) { timer in
                                        HStack(spacing: 6) {
                                            Text("\(timer.formattedRemaining) · \(timer.label)")
                                                .font(.system(size: 12, weight: .regular).monospacedDigit())
                                                .foregroundStyle(Color.white.opacity(0.82))
                                            Button {
                                                coordinator.timerManager.cancelTimer(id: timer.id)
                                            } label: {
                                                Image(systemName: "xmark")
                                                    .font(.system(size: 10, weight: .semibold))
                                                    .foregroundStyle(Color.white.opacity(0.45))
                                            }
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(Color.white.opacity(0.07), in: Capsule())
                                    }
                                }
                            }
                        } else {
                            Spacer()
                        }

                        Button {
                            showKeyboard = true
                        } label: {
                            Image(systemName: "keyboard")
                                .font(.system(size: 15))
                                .foregroundStyle(Color.white.opacity(0.32))
                                .frame(width: 36, height: 36)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 10)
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
