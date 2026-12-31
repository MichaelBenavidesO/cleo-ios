import SwiftUI

/// Los pocos ajustes de todos los días, y el resto detrás de un renglón.
struct SettingsTab: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var garage: Garage
    @ObservedObject private var settings = AppSettings.shared
    @State private var advanced = UserDefaults.standard.string(forKey: "oscuro") != nil
    @State private var showLog = false
    @State private var megabytes: Int?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let look = Look(scheme)
        ScrollView {
            VStack(spacing: 20) {
                DashPreviewCard()
                wifi(look)
                Group2(title: "En el tablero") {
                    SwitchRow(title: "Giro arriba", sub: "La tarjeta de Pato en vez de la burbuja del tablero", on: $settings.cardOnTop)
                    Line()
                    SwitchRow(title: "Cámaras", sub: "Los radares en el mapa, con aviso 500 m antes", on: $settings.showCameras)
                    Line()
                    SwitchRow(title: "Anillo del clima", sub: "Cuando no hay ruta: el clima, y la batería si está baja", on: $settings.showRing)
                    Line()
                    SwitchRow(title: "Clima", sub: "La temperatura, junto a la hora del tablero", on: $settings.showWeather)
                    Line()
                    SwitchRow(title: "Apple Music", sub: "Joystick: el centro cambia a música y los lados cambian de canción", on: $settings.appleMusic)
                }
                ownMap(look)
                Group2(title: "Apariencia") {
                    SegmentRow(title: "Tema del mapa", sub: settings.mapTheme.about, options: MapTheme.allCases.map { ($0, $0.label) }, chosen: $settings.mapTheme)
                    Line()
                    SegmentRow(title: "Tema de la app", options: AppTheme.allCases.map { ($0, $0.label) }, chosen: $settings.appTheme)
                }
                Group2 {
                    TapRow(icon: .system("doc.on.doc"), title: "Registro", sub: "Para encontrar una falla: ábrelo, toca Copiar y envíalo") { showLog = true }
                }
                Group2 {
                    TapRow(title: "Avanzado", sub: "Conexión, video y registro detallado", mark: advanced ? "chevron.up" : "chevron.down") { advanced.toggle() }
                    if advanced { more }
                }
                about(look)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: settings.appleMusic) { on in
            if on { AppleMusic.ask { ok in if !ok { settings.appleMusic = false } } }
        }
        .sheet(isPresented: $showLog) { LogView() }
        .task(id: model.mapLoad?.over) { megabytes = await Task.detached { TileKeeper.shared.megabytes() }.value }
    }

    private func wifi(_ look: Look) -> some View {
        Group2(title: "Wi-Fi del tablero") {
            VStack(alignment: .leading, spacing: 10) {
                TextField("", text: $settings.ssid, prompt: Text("RE_XXXX_XXXXXX").foregroundColor(look.soft))
                    .textInputAutocapitalization(.never).autocorrectionDisabled(true).submitLabel(.done)
                    .font(.system(size: 17, design: .monospaced)).foregroundColor(look.words)
                    .padding(.horizontal, 14).frame(minHeight: 50)
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(settings.ssid.isEmpty ? Look.orange : look.quiet, lineWidth: settings.ssid.isEmpty ? 2 : 1))
                    .accessibilityLabel("Nombre del Wi-Fi del tablero")
                Text("Cópialo exacto de Ajustes → Wi-Fi del iPhone: con una letra distinta, el tablero rechaza la conexión. La clave suele ser 12345678.")
                    .font(.cleo(14)).foregroundColor(look.soft)
            }
            .padding(16)
        }
    }

    private func ownMap(_ look: Look) -> some View {
        let load = model.mapLoad.flatMap { $0.zone ? $0 : nil }
        return Group2(title: "Mapa propio") {
            SwitchRow(title: "Voz en el casco", sub: "Dice los giros y las cámaras en el intercomunicador", on: $settings.helmetVoice)
            Line()
            SwitchRow(title: "Evitar vías destapadas", sub: "Para la próxima ruta que busques", on: $settings.excludeUnpaved)
            Line()
            SwitchRow(title: "Evitar autopistas", sub: "Para la próxima ruta que busques", on: $settings.avoidHighways)
            Line()
            actions("Casa y trabajo", "Al tocar, se borra la dirección. La eliges de nuevo en Inicio",
                    [("Cambiar casa", garage.own(.home) != nil, { garage.keep(.home, nil) }), ("Cambiar trabajo", garage.own(.work) != nil, { garage.keep(.work, nil) })], look)
            Line()
            actions("Mapa sin señal", load.map { $0.words } ?? "Guarda \(Int(AppModel.zoneKm)) km a la redonda. Mapa en el celular: \(megabytes ?? 0) MB",
                    [("Guardar mi zona", model.locationAllowed, { model.keepZone() }), ("Borrar mapa", (megabytes ?? 0) > 0, {
                        TileKeeper.shared.clear()
                        megabytes = 0
                    })], look)
        }
    }

    private func actions(_ title: String, _ sub: String, _ buttons: [(String, Bool, () -> Void)], _ look: Look) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            RowWords(title: title, sub: sub)
            HStack(spacing: 10) {
                ForEach(buttons, id: \.0) { item in
                    Pill(text: item.0, main: false, action: item.2).disabled(!item.1).opacity(item.1 ? 1 : 0.45)
                }
            }
        }
        .padding(16)
    }

    @ViewBuilder private var more: some View {
        Line()
        TapRow(title: model.testingScreen ? "Cancelar la prueba" : "Probar con la pantalla apagada",
               sub: model.screenTest ?? "Sin la moto: revisa si este iPhone puede mandar el mapa así") {
            if model.testingScreen { model.endScreenTest(nil) } else { model.startScreenTest() }
        }
        .disabled(model.wantConnected)
        Line()
        SegmentRow(title: "Envío de comandos", sub: "En Automático, Pato pasa solo a Directo si el tablero no contesta",
                   options: [(SendMode.auto, "Automático"), (.broadcast, "Broadcast"), (.direct, "Directo")], chosen: $settings.sendMode)
        Line()
        SegmentRow(title: "Cuadros por segundo", sub: "Lo probado es 4. Si el tablero se congela, baja a 2", options: [2, 4, 6].map { ($0, "\($0)") }, chosen: $settings.fps)
        Line()
        SegmentRow(title: "Calidad del video (kbps)", sub: "Lo probado es 400. Se aplica al volver a conectar", options: [200, 300, 400, 512].map { ($0, "\($0)") }, chosen: $settings.bitrateKbps)
        Line()
        SwitchRow(title: "Coma decimal", sub: "2,5 km en vez de 2.5 km", on: $settings.decimalComma)
        Line()
        SwitchRow(title: "Registro detallado", sub: "Más datos en el registro, para enviarlo después de una prueba", on: $settings.detailedLog)
    }

    private func about(_ look: Look) -> some View {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        return Text("""
        Pato para iPhone \(version). Versión no oficial, portada de Cleo Baquiano (Afecheverri) y REau (Murkiriel), con licencia AGPL-3.0. Sin relación con Royal Enfield.

        Mapa: OpenFreeMap © OpenMapTiles, datos y radares © colaboradores de OpenStreetMap (los radares, por Overpass: puede faltar alguno). Rutas: Valhalla, servidor de FOSSGIS. Búsqueda: Apple. Clima: Open-Meteo. Letra: Hanken Grotesk.
        """)
        .font(.cleo(13)).foregroundColor(look.soft).frame(maxWidth: .infinity, alignment: .leading)
    }
}
