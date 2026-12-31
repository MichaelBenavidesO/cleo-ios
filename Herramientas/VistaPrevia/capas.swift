import Foundation
import CoreGraphics

// Lo que la app pone en cada cuadro además del mapa.

func draw(_ frames: MapFrames, _ input: MapInput, done: @escaping (CGImage) -> Void) {
    frames.draw(input, done: done)
}

func extras() async {}
