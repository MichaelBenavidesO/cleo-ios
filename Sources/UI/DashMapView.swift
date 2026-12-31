import SwiftUI

/// El vidrio redondo del tablero: el cuadro del mapa ocupa los 300 píxeles de arriba de un círculo de 526.
private struct Glass: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.addEllipse(in: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.width))
        }
        .intersection(Path(rect))
    }
}

private extension Path {
    func intersection(_ other: Path) -> Path { Path(cgPath.intersection(other.cgPath)) }
}

/// El mapa que se envía al Tripper, tal cual llega: el mismo cuadro de 528×304 dibujado por Cleo.
struct DashMapView: View {
    @ObservedObject var preview: MapPreview

    var body: some View {
        ZStack {
            Rectangle().fill(preview.night ? Look.deep : Color(hex: 0xEDEAE0))
            if let image = preview.image {
                Image(uiImage: image).resizable().interpolation(.high)
            }
        }
        .aspectRatio(CGFloat(MapFrames.width) / CGFloat(MapFrames.height), contentMode: .fit)
        .clipShape(Glass())
        .accessibilityElement()
        .accessibilityLabel("Así se ve el mapa en el tablero")
    }
}

/// La vista previa en su tarjeta, con los botones del zoom.
struct DashPreviewCard: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let look = Look(scheme)
        VStack(spacing: 8) {
            DashMapView(preview: model.preview)
                .padding(.horizontal, 16).padding(.top, 14)
                .background(Color(hex: 0x0A120F))
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            HStack {
                zoom("minus", "Alejar el mapa", look) { model.zoom(by: 1) }
                Text("Así se ve en el tablero").font(.cleo(14)).foregroundColor(look.soft).frame(maxWidth: .infinity)
                zoom("plus", "Acercar el mapa", look) { model.zoom(by: -1) }
            }
        }
    }

    private func zoom(_ mark: String, _ say: String, _ look: Look, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: mark).font(.system(size: 16, weight: .bold)).foregroundColor(look.words)
                .frame(width: 44, height: 44).background(Circle().fill(look.quiet.opacity(0.6)))
        }
        .buttonStyle(.plain).accessibilityLabel(say)
    }
}
