import SwiftUI

struct VoiceOrbView: View {
    let state: HubState
    let audioLevel: Float
    let onTap: () -> Void

    @State private var drift = false

    private var shadowColor: Color {
        switch state {
        case .listeningCommand, .speaking:
            return Color(red: 0.48, green: 0.78, blue: 0.98).opacity(0.42)
        default:
            return Color(red: 0.64, green: 0.81, blue: 0.92).opacity(0.28)
        }
    }

    var body: some View {
        Button(action: onTap) {
            ZStack {
                // Halo suave azul-gelo atrás do orb
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color(red: 0.66, green: 0.86, blue: 1.0).opacity(0.40), Color.clear],
                            center: .center,
                            startRadius: 30,
                            endRadius: 140
                        )
                    )
                    .frame(width: 264, height: 264)
                    .blur(radius: 18)

                // Esfera principal com dobras sedosas azul-gelo e branco pérola
                ZStack {
                    RadialGradient(
                        colors: [
                            Color.white,
                            Color(red: 0.91, green: 0.96, blue: 1.0),
                            Color(red: 0.80, green: 0.91, blue: 0.99),
                            Color(red: 0.73, green: 0.87, blue: 0.97)
                        ],
                        center: UnitPoint(x: 0.34, y: 0.26),
                        startRadius: 10,
                        endRadius: 145
                    )

                    AngularGradient(
                        colors: [
                            Color.white.opacity(0.92),
                            Color(red: 0.77, green: 0.91, blue: 1.0).opacity(0.65),
                            Color(red: 0.58, green: 0.74, blue: 0.85).opacity(0.38),
                            Color(red: 0.94, green: 0.98, blue: 1.0).opacity(0.90),
                            Color.white.opacity(0.92)
                        ],
                        center: .center
                    )
                    .blur(radius: 18)
                    .rotationEffect(.degrees(drift ? 42 : 0))
                    .scaleEffect(drift ? 1.12 : 1.0)
                    .animation(
                        .easeInOut(duration: state == .speaking ? 3.8 : 9.0).repeatForever(autoreverses: true),
                        value: drift
                    )

                    Ellipse()
                        .fill(
                            RadialGradient(
                                colors: [
                                    Color(red: 0.61, green: 0.78, blue: 0.89).opacity(0.46),
                                    Color.clear
                                ],
                                center: .center,
                                startRadius: 8,
                                endRadius: 95
                            )
                        )
                        .frame(width: 190, height: 150)
                        .offset(x: drift ? 22 : -10, y: drift ? 28 : 8)
                        .blur(radius: 16)
                        .animation(.easeInOut(duration: 7.5).repeatForever(autoreverses: true), value: drift)

                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [Color.white.opacity(0.95), Color.clear],
                                center: UnitPoint(x: 0.35, y: 0.30),
                                startRadius: 4,
                                endRadius: 90
                            )
                        )
                        .offset(x: drift ? -10 : 8, y: drift ? 8 : -8)
                        .blur(radius: 10)
                        .animation(.easeInOut(duration: 6.5).repeatForever(autoreverses: true), value: drift)
                }
                .frame(width: 228, height: 228)
                .clipShape(Circle())
                .overlay(
                    Circle()
                        .stroke(Color.white.opacity(0.85), lineWidth: 1)
                )
                .scaleEffect(1.0 + CGFloat(audioLevel) * 0.08)
                .shadow(color: shadowColor, radius: 28, y: 14)
                .animation(.easeOut(duration: 0.12), value: audioLevel)
            }
        }
        .buttonStyle(.plain)
        .onAppear { drift = true }
    }
}
