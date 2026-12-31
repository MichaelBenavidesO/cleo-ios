import SwiftUI

// Portado de ui/CleoDial.kt de Cleo Baquiano (AGPL-3.0).

enum DialPhase { case stopped, connecting, on }

/// Lo que un viaje necesita, en un punto del anillo: verde si está, naranja si falta.
struct RideLine: Identifiable {
    enum Item: String { case wifi, place, map, battery, helmet }
    let item: Item
    let title: String
    let icon: CleoIcon
    /// nil: no se sabe o es opcional.
    let good: Bool?
    let needed: Bool
    let say: String
    var id: String { item.rawValue }
}

/// Lo único que se hace en cada salida, en el estilo del menú del tablero.
struct CleoDial: View {
    let phase: DialPhase
    let since: Date?
    let lines: [RideLine]
    let toggle: () -> Void
    let onLine: (RideLine) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var turning = false

    private let dial: CGFloat = 312, disc: CGFloat = 236, ring: CGFloat = 127

    var body: some View {
        let look = Look(scheme)
        let on = phase != .stopped
        ZStack {
            Circle().fill(look.plate)
            Circle().stroke(look.quiet, lineWidth: 3).frame(width: ring * 2, height: ring * 2)
            if phase == .on { Circle().stroke(Look.orange, lineWidth: 5).frame(width: ring * 2, height: ring * 2) }
            if phase == .connecting {
                Circle().trim(from: 0, to: 100.0 / 360).stroke(Look.orange, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .frame(width: ring * 2, height: ring * 2)
                    .rotationEffect(.degrees(turning ? 360 : 0))
                    .onAppear {
                        guard !still else { return }
                        withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) { turning = true }
                    }
                    .onDisappear { turning = false }
            }
            Button(action: toggle) {
                ZStack {
                    Circle().fill(on ? look.surface : Look.orange)
                    Hills(top: 0.42).fill(on ? look.quiet : Look.dusk).clipShape(Circle())
                    words(look, on)
                }
                .frame(width: disc, height: disc)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(on ? "Desconectar" : "Conectar")
            ForEach(Array(lines.enumerated()), id: \.element.id) { item in
                badge(item.element, (Double(item.offset) - Double(lines.count - 1) / 2) * 31, look)
            }
        }
        .frame(width: dial, height: dial)
    }

    @ViewBuilder
    private func words(_ look: Look, _ on: Bool) -> some View {
        if phase == .on, let since = since {
            VStack(spacing: 2) {
                TimelineView(.periodic(from: since, by: 1)) { now in
                    Text(Self.clock(now.date.timeIntervalSince(since))).font(.cleo(40, .bold, fixed: true)).monospacedDigit().foregroundColor(look.words)
                }
                Text("Toca para apagar").font(.cleo(15, fixed: true)).foregroundColor(look.soft)
            }
        } else {
            Text(phase == .stopped ? "Conectar" : phase == .connecting ? "Conectando" : "En marcha")
                .font(.cleo(on ? 28 : 38, .bold, fixed: true)).foregroundColor(on ? look.words : Look.deep)
        }
    }

    static func clock(_ s: TimeInterval) -> String {
        let t = max(0, Int(s))
        return t < 3600 ? String(format: "%d:%02d", t / 60, t % 60) : String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60)
    }

    private func badge(_ line: RideLine, _ degrees: Double, _ look: Look) -> some View {
        let missing = line.good == false && line.needed
        let dot = line.good == true ? Look.ready : missing ? Look.orange : Look.mist
        let a = degrees * .pi / 180
        return Button { onLine(line) } label: {
            ZStack {
                Circle().fill(look.plate).frame(width: 44, height: 44)
                Circle().fill(missing ? look.inverse : look.surface).frame(width: 36, height: 36)
                Icon(icon: line.icon, size: 20, color: missing ? look.onInverse : look.soft)
                Circle().fill(dot).frame(width: 12, height: 12).overlay(Circle().strokeBorder(look.plate, lineWidth: 2).frame(width: 14, height: 14)).offset(x: 15, y: -15)
            }
            .frame(width: 48, height: 48).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(line.title): \(line.say)")
        .offset(x: ring * CGFloat(sin(a)), y: -ring * CGFloat(cos(a)))
    }
}
