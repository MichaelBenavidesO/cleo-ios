import SwiftUI
import MapKit

// Portado de ui/CleoTrips.kt de Cleo Baquiano (AGPL-3.0).

/// El último viaje y, a un toque, los de antes; y dónde quedó la moto.
struct TripsTab: View {
    @ObservedObject var trips: TripKeeper
    @State private var older = false
    @State private var picked: UUID?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let look = Look(scheme)
        let trip = trips.trips.first { $0.id == picked } ?? trips.trips.first
        ScrollView {
            VStack(spacing: 16) {
                TripCard(trip: trip)
                if trips.trips.count > 1 || (older && trip != nil) {
                    Group2 {
                        TapRow(icon: .road, title: "Viajes anteriores", sub: "\(trips.trips.count) guardados", mark: older ? "chevron.up" : "chevron.down") { older.toggle() }
                        if older {
                            ForEach(trips.trips.prefix(12)) { each in
                                Line()
                                TapRow(title: Self.day(each.start), sub: Self.words(each), mark: each.id == trip?.id ? "checkmark" : "chevron.right") { picked = each.id }
                            }
                        }
                    }
                }
                if let at = trips.parked {
                    Group2 {
                        TapRow(icon: .pin, title: "Dónde quedó", sub: "La moto, \(at.date.formatted(.dateTime.locale(Self.spanish).day().month(.abbreviated).hour().minute()))") {
                            let item = MKMapItem(placemark: MKPlacemark(coordinate: at.spot))
                            item.name = "Mi moto"
                            item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
                        }
                    }
                }
                if older, let trip = trip {
                    WordButton(text: "Borrar el viaje que se ve arriba") {
                        trips.delete(trip)
                        picked = nil
                    }
                }
                Text("Pato guarda el recorrido mientras está con el tablero o guiando. Todo se queda en tu teléfono.")
                    .font(.cleo(14)).foregroundColor(look.soft).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
    }

    static let spanish = Locale(identifier: "es_CO")

    static func day(_ date: Date) -> String {
        let text = date.formatted(.dateTime.locale(spanish).weekday(.wide).day().month(.wide))
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    static func words(_ trip: Trip) -> String {
        "\(RouteCards.distance(trip.metres, comma: AppSettings.shared.decimalComma)) · \(Navigator.durationText(trip.seconds))"
    }
}

/// Un viaje: su línea sobre las montañas al atardecer, y sus tres números.
private struct TripCard: View {
    let trip: Trip?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let look = Look(scheme)
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color(hex: 0x264638))
                Hills(top: 0.3).fill(Look.forest)
                Canvas { ctx, size in
                    ctx.fill(Path(ellipseIn: CGRect(x: size.width - 76, y: 24, width: 48, height: 48)), with: .color(Look.orange))
                    let line = Self.fit(trip?.spots ?? [], in: CGRect(x: 24, y: 78, width: size.width - 48, height: size.height - 96))
                    guard let first = line.first, let last = line.last else { return }
                    var path = Path()
                    path.addLines(line)
                    ctx.stroke(path, with: .color(Look.ivory), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                    ctx.fill(Path(ellipseIn: CGRect(x: first.x - 6, y: first.y - 6, width: 12, height: 12)), with: .color(Look.ready))
                    ctx.fill(Path(ellipseIn: CGRect(x: last.x - 7, y: last.y - 7, width: 14, height: 14)), with: .color(Look.orange))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(trip.map { TripsTab.day($0.start) } ?? "Tu próximo viaje").font(.cleo(20, .bold)).foregroundColor(Look.ivory)
                    Text(trip.map { $0.start.formatted(date: .omitted, time: .shortened) } ?? "Sale aquí cuando ruedes con Pato").font(.cleo(14)).foregroundColor(Look.mist)
                }
                .padding(.leading, 20).padding(.top, 18).padding(.trailing, 90)
            }
            .frame(height: 190)
            HStack(alignment: .top) {
                number(trip.map { String(format: "%.1f", $0.metres / 1000).replacingOccurrences(of: ".", with: AppSettings.shared.decimalComma ? "," : ".") } ?? "–", "km", look)
                number(trip.map { String(format: "%d:%02d", Int($0.seconds) / 3600, Int($0.seconds) / 60 % 60) } ?? "–", "horas", look)
                number(trip.map { "\(Int(($0.topSpeed * 3.6).rounded()))" } ?? "–", "máx. km/h", look)
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
        }
        .card(look)
    }

    private func number(_ value: String, _ unit: String, _ look: Look) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.cleo(28, .bold)).foregroundColor(look.words).lineLimit(1).minimumScaleFactor(0.6)
            Text(unit).font(.cleo(14)).foregroundColor(look.soft)
        }
        .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }

    /// La línea del viaje, entera y centrada en `box`.
    static func fit(_ spots: [Spot], in box: CGRect) -> [CGPoint] {
        guard spots.count > 1, box.width > 0, box.height > 0 else { return [] }
        let p = spots.map { (Merc.x($0.longitude), Merc.y($0.latitude)) }
        let x0 = p.map { $0.0 }.min()!, x1 = p.map { $0.0 }.max()!, y0 = p.map { $0.1 }.min()!, y1 = p.map { $0.1 }.max()!
        let k = min(Double(box.width) / max(x1 - x0, 1e-9), Double(box.height) / max(y1 - y0, 1e-9))
        return p.map { CGPoint(x: Double(box.midX) + ($0.0 - (x0 + x1) / 2) * k, y: Double(box.midY) + ($0.1 - (y0 + y1) / 2) * k) }
    }
}
