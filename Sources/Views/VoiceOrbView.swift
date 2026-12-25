import SwiftUI

struct VoiceOrbView: View {
    let state: HubState
    let audioLevel: Float
    let onTap: () -> Void

    @State private var pulse = false

    private var primaryColor: Color {
        switch state {
        case .standby: return .gray
        case .listeningWakeWord: return .cyan
        case .listeningCommand: return .orange
        case .thinking: return .purple
        case .speaking: return .green
        }
    }

    private var iconName: String {
        switch state {
        case .standby: return "mic.slash.fill"
        case .listeningWakeWord: return "waveform"
        case .listeningCommand: return "mic.fill"
        case .thinking: return "sparkles"
        case .speaking: return "speaker.wave.3.fill"
        }
    }

    var body: some View {
        Button(action: onTap) {
            ZStack {
                // Halo externo reativo ao volume da voz
                Circle()
                    .fill(primaryColor.opacity(0.18))
                    .frame(width: 170 + CGFloat(audioLevel) * 55, height: 170 + CGFloat(audioLevel) * 55)
                    .blur(radius: 16)
                    .animation(.easeOut(duration: 0.12), value: audioLevel)

                // Anel pulsante
                Circle()
                    .stroke(primaryColor.opacity(0.45), lineWidth: 2)
                    .frame(width: pulse ? 156 : 132, height: pulse ? 156 : 132)
                    .opacity(pulse ? 0.15 : 0.7)
                    .animation(
                        state == .standby ? .default : .easeInOut(duration: 1.4).repeatForever(autoreverses: true),
                        value: pulse
                    )

                // Orbe principal
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [primaryColor.opacity(0.95), primaryColor.opacity(0.35), Color.black.opacity(0.85)],
                            center: .center,
                            startRadius: 8,
                            endRadius: 68
                        )
                    )
                    .frame(width: 124, height: 124)
                    .shadow(color: primaryColor.opacity(0.5), radius: 22)

                Image(systemName: iconName)
                    .font(.system(size: 38, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
        .buttonStyle(.plain)
        .onAppear { pulse = true }
    }
}
