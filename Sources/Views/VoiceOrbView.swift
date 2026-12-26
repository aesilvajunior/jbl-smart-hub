import SwiftUI

/// Orb 3D líquido estilo Nova Siri renderizado em 60fps via TimelineView,
/// alternando automaticamente entre pérola iridescente (claro) e prisma luminoso (escuro).
struct VoiceOrbView: View {
    @Environment(\.colorScheme) private var colorScheme
    let state: HubState
    let audioLevel: Float
    let onTap: () -> Void

    private var isDark: Bool { colorScheme == .dark }

    private var speedMultiplier: Double {
        switch state {
        case .speaking: return 2.2
        case .listeningCommand: return 1.8
        case .thinking: return 2.6
        case .listeningWakeWord: return 1.5
        case .standby: return 0.75
        }
    }

    var body: some View {
        Button(action: onTap) {
            TimelineView(.animation) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate * speedMultiplier
                let lvl = CGFloat(audioLevel)
                let breathe = CGFloat(sin(t * 1.4)) * 3.0
                let size = 216.0 + breathe + lvl * 22.0

                ZStack {
                    // Halo externo suave
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: isDark
                                    ? [Color.purple.opacity(0.36), Color.cyan.opacity(0.18), .clear]
                                    : [Color(red: 0.65, green: 0.85, blue: 1.0).opacity(0.44), Color(red: 0.85, green: 0.78, blue: 1.0).opacity(0.20), .clear],
                                center: .center,
                                startRadius: 30,
                                endRadius: 148
                            )
                        )
                        .frame(width: 276 + lvl * 36, height: 276 + lvl * 36)
                        .blur(radius: 22)

                    // Esfera líquida 3D iridescente
                    ZStack {
                        // Base
                        RadialGradient(
                            colors: isDark
                                ? [Color(red: 0.12, green: 0.11, blue: 0.29), Color(red: 0.06, green: 0.09, blue: 0.16), Color(red: 0.02, green: 0.03, blue: 0.06)]
                                : [.white, Color(red: 0.92, green: 0.96, blue: 1.0), Color(red: 0.82, green: 0.93, blue: 1.0), Color(red: 0.76, green: 0.89, blue: 0.98)],
                            center: UnitPoint(x: 0.34, y: 0.28),
                            startRadius: 8,
                            endRadius: 130
                        )

                        // Fitilhos líquidos estilo Nova Siri
                        liquidRibbon(
                            color: isDark ? Color.cyan.opacity(0.75) : Color(red: 0.53, green: 0.81, blue: 0.98).opacity(0.60),
                            x: cos(t * 0.9) * (32 + lvl * 18),
                            y: sin(t * 1.1) * (32 + lvl * 18),
                            diameter: 155 + lvl * 20
                        )
                        liquidRibbon(
                            color: isDark ? Color.purple.opacity(0.78) : Color(red: 0.77, green: 0.71, blue: 0.99).opacity(0.52),
                            x: cos(-t * 1.15 + 2.1) * (34 + lvl * 16),
                            y: sin(-t * 1.3 + 2.1) * (34 + lvl * 16),
                            diameter: 148 + lvl * 18
                        )
                        liquidRibbon(
                            color: isDark ? Color.pink.opacity(0.68) : Color(red: 0.98, green: 0.66, blue: 0.83).opacity(0.36),
                            x: cos(t * 1.35 + 4.0) * (30 + lvl * 16),
                            y: sin(t * 1.5 + 4.0) * (30 + lvl * 16),
                            diameter: 132 + lvl * 16
                        )

                        // Reflexo especular vítreo (acabamento Apple)
                        RadialGradient(
                            colors: [
                                Color.white.opacity(isDark ? 0.42 : 0.94),
                                Color.white.opacity(isDark ? 0.08 : 0.22),
                                .clear
                            ],
                            center: UnitPoint(x: 0.32, y: 0.28),
                            startRadius: 4,
                            endRadius: 96
                        )
                    }
                    .frame(width: size, height: size)
                    .clipShape(Circle())
                    .overlay(
                        Circle()
                            .stroke(Color.white.opacity(isDark ? 0.18 : 0.85), lineWidth: 1.2)
                    )
                    .shadow(
                        color: isDark
                            ? Color.purple.opacity(0.35)
                            : Color(red: 0.58, green: 0.79, blue: 0.95).opacity(0.34),
                        radius: 28,
                        y: 12
                    )
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func liquidRibbon(color: Color, x: Double, y: Double, diameter: CGFloat) -> some View {
        Circle()
            .fill(
                RadialGradient(colors: [color, .clear], center: .center, startRadius: 6, endRadius: diameter / 2)
            )
            .frame(width: diameter, height: diameter)
            .offset(x: x, y: y)
            .blur(radius: 16)
            .blendMode(isDark ? .screen : .normal)
    }
}
