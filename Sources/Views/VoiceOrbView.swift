import SwiftUI

struct VoiceOrbView: View {
    let state: HubState
    let audioLevel: Float
    let onTap: () -> Void

    @State private var breathe = false

    private var coreHighlight: Color {
        switch state {
        case .standby: return Color(red: 0.88, green: 0.91, blue: 0.95)
        case .listeningWakeWord: return Color(red: 0.88, green: 0.95, blue: 1.0)
        case .listeningCommand: return Color(red: 1.0, green: 0.93, blue: 0.84)
        case .thinking: return Color(red: 0.93, green: 0.91, blue: 1.0)
        case .speaking: return Color(red: 0.82, green: 0.98, blue: 0.90)
        }
    }

    private var midColor: Color {
        switch state {
        case .standby: return Color(red: 0.39, green: 0.45, blue: 0.55)
        case .listeningWakeWord: return Color(red: 0.22, green: 0.74, blue: 0.97)
        case .listeningCommand: return Color(red: 0.98, green: 0.57, blue: 0.24)
        case .thinking: return Color(red: 0.65, green: 0.55, blue: 0.98)
        case .speaking: return Color(red: 0.20, green: 0.83, blue: 0.60)
        }
    }

    private var deepColor: Color {
        switch state {
        case .standby: return Color(red: 0.06, green: 0.09, blue: 0.16)
        case .listeningWakeWord: return Color(red: 0.05, green: 0.29, blue: 0.43)
        case .listeningCommand: return Color(red: 0.49, green: 0.18, blue: 0.07)
        case .thinking: return Color(red: 0.23, green: 0.03, blue: 0.39)
        case .speaking: return Color(red: 0.02, green: 0.31, blue: 0.23)
        }
    }

    private var auraOpacity: Double {
        switch state {
        case .standby: return 0.22
        case .listeningWakeWord: return 0.42
        case .listeningCommand: return 0.62
        case .thinking: return 0.54
        case .speaking: return 0.52
        }
    }

    var body: some View {
        Button(action: onTap) {
            ZStack {
                // Halo volumétrico reativo ao volume real do microfone
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [midColor.opacity(auraOpacity), Color.clear],
                            center: .center,
                            startRadius: 24,
                            endRadius: 135
                        )
                    )
                    .frame(width: 260 + CGFloat(audioLevel) * 60, height: 260 + CGFloat(audioLevel) * 60)
                    .blur(radius: 26)
                    .animation(.easeOut(duration: 0.12), value: audioLevel)

                // Anel fino sutil
                Circle()
                    .stroke(Color.white.opacity(state == .listeningCommand ? 0.28 : 0.10), lineWidth: 1)
                    .frame(width: breathe ? 214 : 196, height: breathe ? 214 : 196)
                    .animation(.easeInOut(duration: 2.8).repeatForever(autoreverses: true), value: breathe)

                // Esfera principal luminosa (sem ícones, puro vidro/luz)
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [coreHighlight, midColor, deepColor],
                            center: UnitPoint(x: 0.34, y: 0.30),
                            startRadius: 6,
                            endRadius: 105
                        )
                    )
                    .frame(width: 176, height: 176)
                    .scaleEffect(breathe ? 1.03 : 0.98)
                    .scaleEffect(1.0 + CGFloat(audioLevel) * 0.08)
                    .shadow(color: midColor.opacity(0.45), radius: 36)
                    .animation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true), value: breathe)
                    .animation(.easeOut(duration: 0.1), value: audioLevel)
            }
        }
        .buttonStyle(.plain)
        .onAppear { breathe = true }
    }
}
