import SwiftUI

// Portado de ui/CleoMap.kt de Cleo Baquiano (AGPL-3.0).

/// Para qué es la búsqueda.
enum Finding: Hashable {
    case place, home, work, fuel
    var title: String {
        switch self {
        case .place: return "¿A dónde vas?"
        case .home: return "¿Dónde queda tu casa?"
        case .work: return "¿Dónde trabajas?"
        case .fuel: return "Gasolineras cerca"
        }
    }
}

/// El camino puesto: el lugar, cuánto falta y hasta cuándo, su dibujo y cómo quitarlo.
struct GoingCard: View {
    @EnvironmentObject var model: AppModel
    let other: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let look = Look(scheme)
        VStack(alignment: .leading, spacing: 0) {
            if let route = model.route { RoutePicture(route: route, night: look.dark) }
            VStack(alignment: .leading, spacing: 4) {
                Text(model.destination?.name ?? "").font(.cleo(22, .bold)).foregroundColor(look.words).lineLimit(2)
                if !line.isEmpty { Text(line).font(.cleo(15)).foregroundColor(look.soft) }
                if let g = model.guidance, model.guiding, !g.arrived, !g.offRoute, !g.instruction.isEmpty {
                    Text("En \(RouteCards.distance(g.distanceToTurnM, comma: AppSettings.shared.decimalComma)): \(g.instruction)").font(.cleo(15, .middle)).foregroundColor(look.words)
                }
                if let load = model.mapLoad, !load.zone { Text(load.words).font(.cleo(14)).foregroundColor(look.soft) }
            }
            .padding(.horizontal, 18).padding(.top, 14)
            HStack(spacing: 0) {
                if model.routeTrouble != nil && !model.computingRoute { WordButton(text: "Reintentar") { model.findRoute() } }
                WordButton(text: "Buscar otro", action: other)
                WordButton(text: "Quitar") { model.stopRoute() }
            }
            .padding(.horizontal, 6).padding(.bottom, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading).card(look)
    }

    /// "23 km · 45 min · llegas 12:45", lo que falta.
    private var line: String {
        if let g = model.guidance, model.guiding {
            if g.arrived { return "Has llegado a tu destino" }
            if g.offRoute { return "Buscando la ruta" }
            return Self.summary(g.remainingM, g.remainingS)
        }
        if model.computingRoute { return "Buscando la ruta" }
        if let trouble = model.routeTrouble { return trouble }
        return model.route.map { Self.summary($0.lengthM, $0.timeS) } ?? ""
    }

    private static func summary(_ metres: Double, _ seconds: Double) -> String {
        let clock = Date().addingTimeInterval(seconds).formatted(date: .omitted, time: .shortened)
        return "\(RouteCards.distance(metres, comma: AppSettings.shared.decimalComma)) · \(Navigator.durationText(seconds)) · llegas \(clock)"
    }
}

/// Toda la ruta en un mapa plano.
private struct RoutePicture: View {
    let route: Route
    let night: Bool
    @State private var picture: CGImage?

    var body: some View {
        ZStack {
            Rectangle().fill(night ? Look.deep : Color(hex: 0xEDEAE0))
            if let picture = picture { Image(decorative: picture, scale: 1).resizable() }
        }
        .aspectRatio(2, contentMode: .fit)
        .accessibilityElement().accessibilityLabel("Mapa de la ruta")
        .task(id: "\(route.id) \(night)") { await draw() }
    }

    /// Se dibuja con lo que haya y otra vez cuando llegan más calles; de una ruta muy larga, solo la línea.
    private func draw() async {
        let route = self.route, night = self.night
        var seen = -1
        for _ in 0..<30 {
            let (image, have, all) = await Task.detached(priority: .userInitiated) { () -> (CGImage?, Int, Int) in
                let view = MapViewport.whole(route.points, w: 660, h: 330, margin: 60)
                let wanted = view.tiles(view.level)
                let tiles = wanted.count > 16 ? [] : wanted.compactMap { key in TileKeeper.shared.tile(key).map { (key, $0) } }
                guard let ctx = MapInk.bitmap(width: 660, height: 330) else { return (nil, 0, 0) }
                var scene = MapScene(view: view, tiles: tiles, night: night)
                scene.route = route
                scene.goal = route.points.last
                scene.rider = false
                MapInk.render(scene, in: ctx)
                return (ctx.makeImage(), tiles.count, wanted.count > 16 ? 0 : wanted.count)
            }.value
            if Task.isCancelled { return }
            if have != seen { picture = image }
            seen = have
            if have >= all { return }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }
}

/// La búsqueda: lo escrito se busca solo tras un momento; sin escribir, los lugares de antes.
struct FindScreen: View {
    @EnvironmentObject var model: AppModel
    let finding: Finding
    let done: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var words = ""
    @State private var found: [Place]?
    @State private var busy = false
    @State private var offline = false
    @State private var turn = 0
    @FocusState private var writing: Bool

    var body: some View {
        let look = Look(scheme)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(finding.title).font(.cleo(26, .bold)).foregroundColor(look.words).accessibilityAddTraits(.isHeader)
                if finding != .fuel { field(look) }
                if busy {
                    quiet("Buscando…", look)
                } else if offline {
                    quiet("No hay internet para buscar. Enciende los datos móviles y vuelve a intentar.", look)
                    WordButton(text: "Reintentar") { turn += 1 }
                } else if let found = found {
                    if found.isEmpty {
                        quiet(finding == .fuel ? "No encontré gasolineras cerca. Revisa la ubicación y la conexión."
                              : "No encontré ese lugar. Prueba con la ciudad al final.", look)
                    } else {
                        rows(nil, found)
                    }
                } else if !model.garage.recent.isEmpty {
                    rows("Recientes", model.garage.recent)
                }
                WordButton(text: "Volver", action: done)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .scrollDismissesKeyboard(.interactively)
        .task(id: "\(words) \(turn)") { await seek() }
        .onAppear { if finding != .fuel { writing = true } }
    }

    private func field(_ look: Look) -> some View {
        HStack(spacing: 12) {
            Icon(icon: .search, size: 22, color: look.accent)
            TextField("", text: $words, prompt: Text("Dirección o lugar").foregroundColor(look.soft))
                .font(.cleo(17)).foregroundColor(look.words).submitLabel(.search).focused($writing).autocorrectionDisabled(true)
                .accessibilityLabel("Dirección o lugar")
            if !words.isEmpty {
                Button { words = "" } label: { Image(systemName: "xmark.circle.fill").foregroundColor(look.soft).frame(width: 44, height: 44) }
                    .accessibilityLabel("Borrar lo escrito")
            }
        }
        .padding(.leading, 16).padding(.trailing, 6).frame(minHeight: 56)
        .background(RoundedRectangle(cornerRadius: 16).fill(look.surface))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(writing ? Look.orange : look.quiet, lineWidth: writing ? 2 : 1))
    }

    private func quiet(_ text: String, _ look: Look) -> some View { Text(text).font(.cleo(15)).foregroundColor(look.soft) }

    private func rows(_ title: String?, _ places: [Place]) -> some View {
        Group2(title: title) {
            ForEach(Array(places.enumerated()), id: \.element.id) { item in
                if item.offset > 0 { Line() }
                TapRow(icon: finding == .fuel ? .system("fuelpump") : .pin, title: item.element.name, sub: item.element.detail.isEmpty ? nil : item.element.detail) { pick(item.element) }
            }
        }
    }

    private func seek() async {
        let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
        if finding != .fuel {
            guard text.count >= 3 else {
                found = nil
                busy = false
                offline = false
                return
            }
            try? await Task.sleep(nanoseconds: 700_000_000)
            if Task.isCancelled { return }
        }
        busy = true
        offline = false
        let here = model.location.last?.coordinate
        do {
            let places: [Place]
            if finding == .fuel {
                if let here = here { places = try await FuelSearch.near(here) } else { places = [] }
            } else {
                places = try await PlaceSearch.search(text, near: here)
            }
            if Task.isCancelled { return }
            found = places
        } catch {
            if Task.isCancelled { return }
            // El buscador de Apple contesta con un error cuando no encuentra nada.
            found = []
            offline = !PlaceSearch.nothing(error)
        }
        busy = false
    }

    private func pick(_ place: Place) {
        if finding == .home { model.garage.keep(.home, Place(name: "Casa", detail: place.detail.isEmpty ? place.name : place.detail, coordinate: place.coordinate)) }
        if finding == .work { model.garage.keep(.work, Place(name: "Trabajo", detail: place.detail.isEmpty ? place.name : place.detail, coordinate: place.coordinate)) }
        model.go(to: finding == .home ? model.garage.own(.home) ?? place : finding == .work ? model.garage.own(.work) ?? place : place)
        done()
    }
}
