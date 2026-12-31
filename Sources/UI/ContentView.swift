import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSettings = false
    @State private var showLog = false

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 14) {
                    dashPreview
                    connectionCard
                    if model.guiding {
                        guidanceCard
                    } else {
                        searchCard
                    }
                    if let msg = model.message {
                        Text(msg)
                            .font(.footnote)
                            .foregroundColor(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding()
            }
            .navigationTitle("Cleo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { showLog = true } label: { Label("Registro", systemImage: "list.bullet.rectangle") }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showSettings = true } label: { Label("Ajustes", systemImage: "gearshape") }
                }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(isPresented: $showLog) { LogView() }
        }
        .navigationViewStyle(.stack)
        .onChange(of: scenePhase) { phase in model.scenePhaseChanged(phase) }
    }

    // MARK: Vista previa del Tripper

    private var dashPreview: some View {
        VStack(spacing: 6) {
            DashMapView(preview: model.preview)
                .frame(width: 330, height: 190)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.gray.opacity(0.5), lineWidth: 1))
            HStack(spacing: 16) {
                Button { model.zoom(by: -1) } label: { Image(systemName: "plus.magnifyingglass") }
                Text("Así se ve en el Tripper").font(.caption).foregroundColor(.secondary)
                Button { model.zoom(by: 1) } label: { Image(systemName: "minus.magnifyingglass") }
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Conexión

    private var connectionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Circle().fill(stateColor).frame(width: 12, height: 12)
                Text(model.dashState.label).font(.subheadline).lineLimit(3)
                Spacer()
            }
            if settings.ssid.isEmpty {
                Text("Primero escribe en Ajustes el nombre del Wi-Fi del Tripper (RE_…).")
                    .font(.footnote).foregroundColor(.orange)
            } else if !model.wantConnected {
                Text("1) Ajustes del iPhone → Wi-Fi → únete a \(settings.ssid) (clave 12345678).\n2) Vuelve aquí y toca Conectar.")
                    .font(.footnote).foregroundColor(.secondary)
            }
            if model.wantConnected && !model.appActive {
                Text("Deja Cleo abierta en pantalla: en segundo plano iOS no deja enviar el mapa.")
                    .font(.footnote).foregroundColor(.orange)
            }
            Button(action: model.toggleConnection) {
                Text(model.wantConnected ? "Desconectar del Tripper" : "Conectar al Tripper")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(model.wantConnected ? .red : .orange)
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(white: 0.12)))
    }

    private var stateColor: Color {
        switch model.dashState {
        case .streaming: return .green
        case .connecting, .authenticating, .ready: return .yellow
        case .failed: return .red
        case .idle: return .gray
        }
    }

    // MARK: Búsqueda

    private var searchCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("¿A dónde vamos?", text: $model.query)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.search)
                    .onSubmit { model.search() }
                Button { model.search() } label: {
                    if model.searching { ProgressView() } else { Image(systemName: "magnifyingglass") }
                }
            }
            ForEach(model.results) { place in
                Button { model.choose(place) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(place.name).foregroundColor(.primary)
                        if !place.detail.isEmpty {
                            Text(place.detail).font(.caption).foregroundColor(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Divider()
            }
            if model.computingRoute {
                HStack { ProgressView(); Text("Calculando ruta en moto…").font(.footnote) }
            }
            if let r = model.route {
                VStack(alignment: .leading, spacing: 6) {
                    Text(r.destinationName).font(.headline)
                    Text("\(Navigator.distanceText(r.lengthM)) · \(Navigator.durationText(r.timeS))")
                        .foregroundColor(.secondary)
                    HStack {
                        Button("Iniciar guía") { model.startGuidance() }
                            .buttonStyle(.borderedProminent)
                        Button("Cancelar") { model.cancelRoute() }
                            .buttonStyle(.bordered)
                    }
                }
            }
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(white: 0.12)))
    }

    // MARK: Guía

    private var guidanceCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let g = model.guidance {
                Text(g.arrived ? "Llegaste" : Navigator.distanceText(g.distanceToTurnM))
                    .font(.system(size: 34, weight: .bold))
                Text(g.offRoute ? "Recalculando…" : g.instruction).font(.headline)
                Text("Faltan \(Navigator.distanceText(g.remainingM)) · \(Navigator.durationText(g.remainingS))")
                    .foregroundColor(.secondary)
            } else {
                Text("Esperando el GPS…")
            }
            Button("Terminar guía") { model.stopGuidance() }
                .buttonStyle(.bordered)
                .tint(.red)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(white: 0.12)))
    }
}
