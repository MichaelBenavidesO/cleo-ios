import Foundation
import CoreGraphics

// Lo que la app pone en cada cuadro además del mapa.

func decorate(_ input: inout MapInput) {
    if let g = input.guidance {
        input.cards.turn = RouteCards.of(g, comma: true)
    } else {
        input.cards.ring = .weather(tempC: 19, code: 2, dark: input.theme == .night)
    }
}

/// Todas las flechas, las pastillas y los dibujos del clima, en una hoja de día y otra de noche.
func extras() async {
    let shapes: [TurnShape] = [.straight, .slight, .turn, .sharp, .uturn, .fork, .roundabout, .arrive, .ferry, .wait]
    for night in [false, true] {
        guard let ctx = MapInk.bitmap(width: 1080, height: 900) else { return }
        ctx.setFillColor(night ? MapInk.night.ground : MapInk.day.ground)
        ctx.fill(CGRect(x: 0, y: 0, width: 1080, height: 900))
        for (i, shape) in shapes.enumerated() {
            var cards = DashCards()
            let words = shape == .wait
            cards.turn = TurnCard(shape: shape, right: i % 2 == 0, exit: shape == .roundabout ? 3 : 0, distance: words ? "Buscando la ruta" : "340 m",
                                  road: words ? "" : ["Calle 10", "Avenida Ciudad de Cali con Calle 13"][i % 2])
            if i % 3 == 0 { cards.camera = CameraCard(distance: "Cámara 180 m", limit: i == 0 ? 50 : 100, fast: i > 0) }
            if i % 3 == 1 { cards.hint = "Sin internet: no hay mapa" }
            ctx.saveGState()
            ctx.translateBy(x: CGFloat(i % 4) * 270 - 128, y: CGFloat(i / 4) * 125 - 30)
            DashCardInk.draw(cards, night: night, in: ctx)
            ctx.restoreGState()
        }
        let rings: [RingCard] = [.weather(tempC: 28, code: 0, dark: false), .weather(tempC: 14, code: 0, dark: true), .weather(tempC: 19, code: 2, dark: false),
                                 .weather(tempC: 12, code: 2, dark: true), .weather(tempC: 17, code: 3, dark: false), .weather(tempC: 9, code: 45, dark: false),
                                 .weather(tempC: 15, code: 51, dark: false), .weather(tempC: 13, code: 63, dark: false), .weather(tempC: -2, code: 73, dark: false),
                                 .weather(tempC: 16, code: 95, dark: false), .battery(percent: 18), .battery(percent: 7)]
        for (i, ring) in rings.enumerated() {
            ctx.saveGState()
            ctx.translateBy(x: CGFloat(i % 6) * 170 - 370, y: CGFloat(i / 6) * 140 + 290)
            RingInk.draw(ring, night: night, in: ctx)
            ctx.restoreGState()
        }
        if let image = ctx.makeImage() { save(image, night ? "hoja-noche" : "hoja-dia") }
    }
}
