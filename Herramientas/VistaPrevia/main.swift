// Dibuja en un Mac, sin iPhone ni moto, los mismos cuadros que la app manda al Tripper.
// Uso: ver .github/workflows/vista-previa.yml
import Foundation
import CoreGraphics
import CoreLocation
import ImageIO

func save(_ image: CGImage, _ name: String) {
    let url = URL(fileURLWithPath: "salida/\(name).png")
    guard let to = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
    CGImageDestinationAddImage(to, image, nil)
    CGImageDestinationFinalize(to)
}

func check(_ ok: Bool, _ what: String) {
    print(ok ? "BIEN  \(what)" : "FALLA \(what)")
    if !ok { failures += 1 }
}

var failures = 0
try? FileManager.default.createDirectory(atPath: "salida", withIntermediateDirectories: true)
DashLetters.folder = URL(fileURLWithPath: "Sources/Fonts")
let keeper = TileKeeper(folder: URL(fileURLWithPath: "salida/mapa"))

// El sol en Medellín: mediodía y medianoche (UTC-5).
let medellin = Spot(lat: 6.2442, lng: -75.5812)
let noon = Date(timeIntervalSince1970: 1_798_736_400) // 2026-12-31 17:00 UTC
check(DayNight.elevation(medellin, noon) > 55, "al mediodía el sol está alto: \(Int(DayNight.elevation(medellin, noon)))°")
check(!DayNight.isNight(.auto, place: medellin, at: noon), "mediodía es de día")
check(DayNight.isNight(.auto, place: medellin, at: noon.addingTimeInterval(12 * 3600)), "medianoche es de noche")

struct City { let name: String, from: Spot, to: Spot }

let cities = [
    City(name: "medellin", from: Spot(lat: 6.2088, lng: -75.5680), to: Spot(lat: 6.2445, lng: -75.5736)),
    City(name: "bogota", from: Spot(lat: 4.6533, lng: -74.0836), to: Spot(lat: 4.6980, lng: -74.0310)),
]

for city in cities { do {
    let route = try await Valhalla.route(from: city.from, heading: nil, to: city.to,
                                         destinationName: "Mirador", avoidHighways: false, excludeUnpaved: false)
    print("ruta: \(city.name), \(Int(route.lengthM)) m, \(route.steps.count) maniobras, \(route.steps.filter { $0.matters }.count) con algo que hacer")
    let keys = Tiles.along(route)
    await keeper.download(keys) { _ in }
    check(keys.allSatisfy { keeper.has($0) }, "el mapa de la ruta quedó en el disco: \(keys.count) cuadros, \(keeper.megabytes()) MB")

    let turn = route.steps.first { $0.matters && !$0.isArrival && route.cumulative[$0.beginIndex] > 300 } ?? route.steps[0]
    let turnAt = route.cumulative[turn.beginIndex]

    func ride(_ name: String, at m: Double, speed: Double, night: Bool, following: Bool = true) async {
        let follower = MapFollower(keeper: keeper)
        let navigator = Navigator(route: route)
        guard let ctx = Brush.canvas(DashPainter.width, DashPainter.height) else { return }
        var spent: [Double] = []
        // Unos segundos de viaje, para que el mapa se acomode y lleguen los cuadros.
        for i in 0..<40 {
            let along = max(0, m - Double(39 - i) * speed / 4)
            let spot = route.spot(at: along)
            let course = World.bearing(spot, route.spot(at: along + 20))
            let location = CLLocation(coordinate: spot, altitude: 1500, horizontalAccuracy: 5, verticalAccuracy: 5, course: course,
                                      speed: speed, timestamp: Date())
            var look = MapFollower.Look()
            look.location = location
            look.route = following ? route : nil
            look.guidance = following ? navigator.update(location) : nil
            look.goal = route.points.last
            look.night = night
            decorate(&look, i: i)
            if let scene = follower.scene(look) {
                let start = DispatchTime.now().uptimeNanoseconds
                ctx.saveGState()
                paint(scene, look, ctx)
                ctx.restoreGState()
                spent.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
            }
            try? await Task.sleep(nanoseconds: 60_000_000)
        }
        if let image = ctx.makeImage() { save(image, "\(city.name)-\(name)") }
        spent.sort()
        check(!spent.isEmpty && follower.bare == nil, "\(city.name) \(name): \(spent.count) cuadros, mediana \(Int(spent[spent.count / 2])) ms, el peor \(Int(spent.last ?? 0)) ms")
    }

    await ride("dia", at: turnAt - 76, speed: 10, night: false)
    await ride("noche", at: turnAt - 150, speed: 15, night: true)
    await ride("rapido", at: route.lengthM / 2, speed: 27, night: false)
    await ride("sin-ruta", at: route.lengthM / 3, speed: 8, night: true, following: false)

    let whole = MapSight.whole(route.points, w: 660, h: 330, margin: 60)
    var tiles: [(TileKey, MapTile)] = []
    for key in whole.tiles(whole.level) { if let tile = await keeper.bring(key) { tiles.append((key, tile)) } }
    if let ctx = Brush.canvas(660, 330) {
        MapInk.draw(MapScene(sight: whole, tiles: tiles, night: true, route: route, goal: route.points.last, rider: false), ctx)
        if let image = ctx.makeImage() { save(image, "\(city.name)-ruta-entera") }
    }
} catch {
    check(false, "\(city.name), la prueba con el mapa real: \(error)")
} }
await extras()
exit(failures == 0 ? 0 : 1)
