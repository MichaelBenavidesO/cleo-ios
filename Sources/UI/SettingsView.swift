import SwiftUI

struct SettingsView: View {
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            Form {
                Section {
                    TextField("RE_XXXX_XXXXXX", text: $settings.ssid)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .font(.system(.body, design: .monospaced))
                } header: {
                    Text("Nombre del Wi-Fi del Tripper")
                } footer: {
                    Text("Cópialo exacto de Ajustes → Wi-Fi (empieza por RE_). El tablero lo revisa dentro del saludo cifrado: si tiene una letra distinta, rechaza la conexión. La clave del Wi-Fi suele ser 12345678.")
                }

                Section {
                    Picker("Envío de comandos", selection: $settings.sendMode) {
                        ForEach(SendMode.allCases) { mode in Text(mode.label).tag(mode) }
                    }
                } header: {
                    Text("Conexión")
                } footer: {
                    Text("Android usa broadcast. iOS puede bloquearlo sin un permiso especial de Apple; en Automático, Cleo pasa sola a Directo si no hay respuesta.")
                }

                Section {
                    Picker("Cuadros por segundo", selection: $settings.fps) {
                        ForEach([2, 4, 6], id: \.self) { Text("\($0) fps").tag($0) }
                    }
                    Picker("Calidad", selection: $settings.bitrateKbps) {
                        ForEach([200, 300, 400, 512], id: \.self) { Text("\($0) kbps").tag($0) }
                    }
                } header: {
                    Text("Video al tablero")
                } footer: {
                    Text("Lo probado en Android: 4 fps a 400 kbps. Si el tablero se congela, baja a 2 fps o 200 kbps.")
                }

                Section {
                    Picker("Tema", selection: $settings.mapTheme) {
                        ForEach(MapTheme.allCases) { t in Text(t.label).tag(t) }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Mapa")
                } footer: {
                    Text("Automático cambia a Noche cuando se pone el sol donde estás. Mapa: © OpenMapTiles © OpenStreetMap, servido por OpenFreeMap.")
                }

                Section {
                    Toggle("Tarjeta del giro arriba", isOn: $settings.cardOnTop)
                    Toggle("Anillo del clima y la batería", isOn: $settings.showRing)
                } header: {
                    Text("Sobre el mapa del tablero")
                } footer: {
                    Text("Con la tarjeta de Cleo se apaga la burbuja del giro del tablero. Si los botones del mapa dejan de responder, oprime el centro del joystick una vez. El anillo sale cuando no hay guía.")
                }

                Section("Ruta") {
                    Toggle("Evitar autopistas", isOn: $settings.avoidHighways)
                    Toggle("Evitar caminos sin pavimentar", isOn: $settings.excludeUnpaved)
                    Toggle("Coma decimal (2,5 km)", isOn: $settings.decimalComma)
                    Toggle("Clima en el tablero", isOn: $settings.showWeather)
                }

                Section {
                    Toggle("Registro detallado", isOn: $settings.detailedLog)
                } header: {
                    Text("Pruebas")
                } footer: {
                    Text("Agrega al registro la telemetría y cada cambio de la guía. Útil para enviar el registro después de una prueba.")
                }

                Section("Acerca de") {
                    Text("Cleo para iPhone 0.1 — versión de prueba, no oficial. Portada de Cleo Baquiano / REau (AGPL-3.0). Sin relación con Royal Enfield.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } }
            }
        }
    }
}
