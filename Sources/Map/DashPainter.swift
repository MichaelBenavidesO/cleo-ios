import Foundation
import CoreGraphics
import Combine

/// La última imagen del tablero, para la vista previa del teléfono.
final class DashScreen: ObservableObject {
    @Published var image: CGImage?
}

/// Dibuja los cuadros del tablero (528×304) en su propio hilo: el mismo cuadro va al video y a la vista previa.
final class DashPainter {
    /// El cuadro del video y, dentro de él desde la esquina de arriba a la izquierda, el del tablero (526×300).
    static let width = 528, height = 304

    let screen = DashScreen()
    private let queue = DispatchQueue(label: "cleo.painter", qos: .userInitiated)
    private lazy var canvas = Brush.canvas(Self.width, Self.height)
    private var last: CGImage?
    private var slow = 0

    /// `draw` nil repite el último cuadro. `then` recibe el cuadro en el hilo del dibujo.
    func paint(_ draw: ((CGContext) -> Void)?, then: ((CGImage) -> Void)?) {
        queue.async {
            if let draw = draw, let ctx = self.canvas {
                let start = DispatchTime.now().uptimeNanoseconds
                ctx.saveGState()
                draw(ctx)
                ctx.restoreGState()
                let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
                if ms > 120 {
                    self.slow += 1
                    if self.slow == 1 || self.slow % 50 == 0 { dlog("mapa", "un cuadro tardó \(Int(ms)) ms (van \(self.slow))") }
                }
                self.last = ctx.makeImage()
                let image = self.last
                DispatchQueue.main.async { self.screen.image = image }
            }
            if let image = self.last { then?(image) }
        }
    }
}
