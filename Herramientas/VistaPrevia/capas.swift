import Foundation
import CoreGraphics

// Lo que la app pone en cada cuadro además del mapa.

func decorate(_ look: inout MapFollower.Look, i: Int) {}

func paint(_ scene: MapScene, _ look: MapFollower.Look, _ ctx: CGContext) { MapInk.draw(scene, ctx) }

func extras(_ route: Route) async {}
