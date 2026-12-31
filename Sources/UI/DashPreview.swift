import SwiftUI

/// Lo que se manda al Tripper, tal cual: el mismo cuadro del video.
struct DashPreview: View {
    @ObservedObject var screen: DashScreen

    var body: some View {
        ZStack {
            Color.black
            if let image = screen.image {
                Image(decorative: image, scale: 1).resizable().interpolation(.high)
            }
        }
        .aspectRatio(CGFloat(DashPainter.width) / CGFloat(DashPainter.height), contentMode: .fit)
        .accessibilityLabel("Así se ve en el Tripper")
    }
}
