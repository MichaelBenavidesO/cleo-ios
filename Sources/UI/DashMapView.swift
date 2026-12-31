import SwiftUI

/// El mapa que se envía al Tripper, tal cual llega al tablero: el mismo cuadro de 528×304 dibujado por Cleo.
struct DashMapView: View {
    @ObservedObject var preview: MapPreview

    var body: some View {
        ZStack {
            Rectangle().fill(preview.night ? Color(red: 0.063, green: 0.129, blue: 0.106) : Color(red: 0.93, green: 0.918, blue: 0.878))
            if let image = preview.image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.medium)
                    .aspectRatio(CGFloat(MapFrames.width) / CGFloat(MapFrames.height), contentMode: .fit)
            }
        }
        .aspectRatio(CGFloat(MapFrames.width) / CGFloat(MapFrames.height), contentMode: .fit)
    }
}
