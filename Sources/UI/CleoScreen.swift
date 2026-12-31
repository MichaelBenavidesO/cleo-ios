import SwiftUI

// Portado de ui/CleoScreen.kt de Cleo Baquiano (AGPL-3.0): el dial y los lugares, los viajes y los ajustes de todos los días.

enum CleoTab: String, CaseIterable {
    case home, trips, settings
    var title: String {
        switch self {
        case .home: return "Inicio"
        case .trips: return "Viajes"
        case .settings: return "Ajustes"
        }
    }
    var icon: CleoIcon {
        switch self {
        case .home: return .go
        case .trips: return .road
        case .settings: return .system("slider.horizontal.3")
        }
    }
}

struct CleoScreen: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var scheme
    @State private var tab = CleoTab(rawValue: UserDefaults.standard.string(forKey: "vista") ?? "") ?? .home
    @State private var finding: Finding?
    @State private var note: String?

    var body: some View {
        let look = Look(scheme)
        VStack(spacing: 0) {
            bar(look)
            ZStack(alignment: .bottom) {
                if let what = finding {
                    FindScreen(finding: what) { finding = nil }
                } else {
                    switch tab {
                    case .home: HomeTab(finding: $finding, tab: $tab, say: say)
                    case .trips: TripsTab(trips: model.trips)
                    case .settings: SettingsTab(garage: model.garage)
                    }
                }
                if let note = note {
                    Text(note).font(.cleo(14)).foregroundColor(look.onInverse).padding(14).frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12).fill(look.inverse)).padding(16).transition(.opacity)
                }
            }
            .frame(maxHeight: .infinity)
            tabs(look)
        }
        .background(look.ground.ignoresSafeArea())
        .onChange(of: scenePhase) { phase in model.scenePhaseChanged(phase) }
        #if targetEnvironment(simulator)
        .task { await tour() }
        #endif
    }

    #if targetEnvironment(simulator)
    /// Para las capturas de pantalla: abre la app en una vista y con un destino (`-destino "lat,lng,nombre" -buscar SI`).
    private func tour() async {
        let d = UserDefaults.standard
        if d.string(forKey: "buscar") != nil { finding = .place }
        if d.string(forKey: "oscuro") != nil {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            model.startScreenTest()
        }
        guard let parts = d.string(forKey: "destino")?.split(separator: ","), parts.count == 3, let lat = Double(parts[0]), let lng = Double(parts[1]) else { return }
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        model.go(to: Place(name: String(parts[2]), detail: "", coordinate: Spot(latitude: lat, longitude: lng)))
    }
    #endif

    private func say(_ text: String) {
        withAnimation { note = text }
        UIAccessibility.post(notification: .announcement, argument: text)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { if note == text { withAnimation { note = nil } } }
    }

    private func bar(_ look: Look) -> some View {
        HStack(spacing: 10) {
            BrandIcon(size: 34, words: look.words)
            Text("Cleo").font(.cleo(26, .bold, fixed: true)).foregroundColor(look.words)
            Text("Baquiano").font(.cleo(22, .bold, fixed: true)).foregroundColor(look.soft)
            Spacer()
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }

    private func tabs(_ look: Look) -> some View {
        HStack(spacing: 0) {
            ForEach(CleoTab.allCases, id: \.self) { each in
                let on = each == tab
                Button {
                    finding = nil
                    tab = each
                } label: {
                    VStack(spacing: 3) {
                        Icon(icon: each.icon, size: 24, color: on ? look.accent : look.soft)
                        Text(each.title).font(.cleo(14, .bold, fixed: true)).foregroundColor(on ? look.accent : look.soft)
                    }
                    .frame(maxWidth: .infinity, minHeight: 60).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? [.isSelected] : [])
            }
        }
        .background(look.surface.ignoresSafeArea(edges: .bottom))
        .overlay(Rectangle().fill(look.hairline).frame(height: 1), alignment: .top)
    }
}

// MARK: Inicio

private struct HomeTab: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var settings = AppSettings.shared
    @Binding var finding: Finding?
    @Binding var tab: CleoTab
    let say: (String) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let look = Look(scheme)
        let lines = self.lines
        ScrollView {
            VStack(spacing: 18) {
                CleoDial(phase: phase, since: model.onSince, lines: lines, toggle: model.toggleConnection) { line in
                    if line.good == false && line.needed { fix(line) } else { say("\(line.title): \(line.say)") }
                }
                if !model.wantConnected, let missing = lines.first(where: { $0.needed && $0.good == false }) {
                    missingCard(missing, look)
                } else {
                    status(look)
                }
                Group2 {
                    SegmentRow(title: "Mapa", sub: settings.mapTheme.about, options: MapTheme.allCases.map { ($0, $0.label) }, chosen: $settings.mapTheme)
                }
                if model.destination == nil { searchBar(look) } else { GoingCard { finding = .place } }
                HStack(spacing: 10) {
                    quick("Casa", .home, look) { goOwn(.home, .home) }
                    quick("Trabajo", .work, look) { goOwn(.work, .work) }
                    quick("Gasolina", .system("fuelpump"), look) { finding = .fuel }
                }
                if model.wantConnected || model.route != nil { DashPreviewCard() }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            #if targetEnvironment(simulator)
            .offset(y: UserDefaults.standard.string(forKey: "abajo") != nil ? -560 : 0)
            #endif
        }
    }

    private var phase: DialPhase {
        if !model.wantConnected { return .stopped }
        return model.dashState == .streaming ? .on : .connecting
    }

    private var lines: [RideLine] {
        let wifi = !settings.ssid.trimmingCharacters(in: .whitespaces).isEmpty
        let device = UIDevice.current
        let percent = Int((device.batteryLevel * 100).rounded())
        let power = percent < 0 ? nil : Optional(device.batteryState != .unplugged || percent > 20)
        let load = model.mapLoad
        let helmet = PhoneInfo.helmet
        return [
            RideLine(item: .wifi, title: "Wi-Fi del tablero", icon: .system("wifi"), good: wifi, needed: true,
                     say: wifi ? "\(settings.ssid). Únete a esa red en Ajustes del iPhone" : "Falta escribir el nombre de la red (RE_…)"),
            RideLine(item: .place, title: "Ubicación", icon: .pin, good: model.locationAllowed, needed: true,
                     say: model.locationAllowed ? "Con permiso" : "Cleo no tiene permiso para ver tu ubicación"),
            RideLine(item: .map, title: "Mapa sin señal", icon: .system("map"), good: load.map { $0.full }, needed: false,
                     say: load?.words ?? "Al elegir un destino, su mapa se guarda en el teléfono"),
            RideLine(item: .battery, title: "Batería", icon: .battery, good: power, needed: false,
                     say: percent < 0 ? "No se sabe" : "\(percent) %. La pantalla va encendida: mejor con cargador"),
            RideLine(item: .helmet, title: "Casco o intercomunicador", icon: .helmet, good: helmet != nil ? true : nil, needed: false,
                     say: helmet ?? "Opcional: conéctalo por Bluetooth"),
        ]
    }

    private func fix(_ line: RideLine) {
        if line.item == .place, let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } else { tab = .settings }
    }

    private func missingCard(_ line: RideLine, _ look: Look) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(line.title).font(.cleo(16, .bold))
                Text(line.say).font(.cleo(14))
            }
            .foregroundColor(look.onInverse).frame(maxWidth: .infinity, alignment: .leading)
            Pill(text: "Arreglar") { fix(line) }
        }
        .padding(.leading, 16).padding([.trailing, .vertical], 12)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(look.inverse))
    }

    private func status(_ look: Look) -> some View {
        let (head, line): (String, String) = {
            switch model.dashState {
            case .streaming: return ("En marcha", "Pantalla apagada: haz primero la prueba en Ajustes → Avanzado")
            case .failed(let why): return ("No se pudo conectar", "\(why). Cleo lo vuelve a intentar")
            case .idle where !model.wantConnected: return ("Todo listo para salir", "Pon el contacto, únete al Wi-Fi \(settings.ssid) y toca Conectar")
            default: return ("Conectando con el tablero", model.dashState.label)
            }
        }()
        return VStack(spacing: 4) {
            Text(head).font(.cleo(22, .bold)).foregroundColor(look.words)
            Text(line).font(.cleo(15)).foregroundColor(look.soft)
        }
        .multilineTextAlignment(.center).frame(maxWidth: .infinity)
    }

    private func searchBar(_ look: Look) -> some View {
        Button { finding = .place } label: {
            HStack(spacing: 12) {
                Icon(icon: .search, size: 24, color: look.accent)
                Text("¿A dónde vas?").font(.cleo(16, .bold)).foregroundColor(look.words)
                Spacer()
            }
            .padding(.horizontal, 18).frame(minHeight: 60).contentShape(Rectangle()).card(look)
        }
        .buttonStyle(.plain)
    }

    private func quick(_ name: String, _ icon: CleoIcon, _ look: Look, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Icon(icon: icon, size: 30, color: look.accent)
                Text(name).font(.cleo(16, .bold)).foregroundColor(look.words).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 92).contentShape(Rectangle()).card(look)
        }
        .buttonStyle(.plain)
    }

    /// Casa y trabajo se buscan la primera vez y después ya se saben.
    private func goOwn(_ which: Garage.Own, _ look: Finding) {
        if let place = model.garage.own(which) { model.go(to: place) } else { finding = look }
    }
}
