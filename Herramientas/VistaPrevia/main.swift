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
Letters.folder = URL(fileURLWithPath: "Sources/Resources/Fonts")
let keeper = TileKeeper.shared

// El sol en Medellín: mediodía y medianoche (UTC-5).
let medellin = Spot(latitude: 6.2442, longitude: -75.5812)
let noon = Date(timeIntervalSince1970: 1_798_736_400) // 2026-12-31 17:00 UTC
func dark(_ at: Date) -> Bool { DayNight.isNight(theme: .auto, date: at, place: medellin, utcOffsetS: -5 * 3600, wasNight: false) }
check(!dark(noon), "al mediodía el mapa es de día")
check(dark(noon.addingTimeInterval(12 * 3600)), "a medianoche el mapa es de noche")

rules()

struct City { let name: String, from: Spot, to: Spot }

let cities = [
    City(name: "medellin", from: Spot(latitude: 6.2088, longitude: -75.5680), to: Spot(latitude: 6.2445, longitude: -75.5736)),
    City(name: "bogota", from: Spot(latitude: 4.6533, longitude: -74.0836), to: Spot(latitude: 4.6980, longitude: -74.0310)),
]

for city in cities { do {
    let route = try await Valhalla.route(from: city.from, heading: nil, to: city.to,
                                         destinationName: "Mirador", avoidHighways: false, excludeUnpaved: false)
    print("ruta: \(city.name), \(Int(route.lengthM)) m, \(route.steps.count) maniobras, \(route.steps.filter { $0.matters }.count) con algo que hacer")
    rideWhole(route, city.name)
    await readCameras(city.from, city.name)
    let keys = Tiles.along(route)
    keeper.prefetch(keys)
    for _ in 0..<240 where !keys.allSatisfy({ keeper.has($0) }) { try? await Task.sleep(nanoseconds: 500_000_000) }
    check(keys.allSatisfy { keeper.has($0) }, "el mapa de la ruta quedó en el disco: \(keys.count) cuadros, \(keeper.megabytes()) MB")

    let turn = route.steps.first { $0.matters && !$0.isArrival && route.cumulative[$0.beginIndex] > 300 } ?? route.steps[0]
    let turnAt = route.cumulative[turn.beginIndex]

    func ride(_ name: String, at m: Double, speed: Double, night: Bool, following: Bool = true) async {
        let frames = MapFrames()
        let navigator = Navigator(route: route)
        var spent: [Double] = []
        var image: CGImage?
        // Unos segundos de viaje, para que el mapa se acomode y lleguen los cuadros.
        for i in 0..<40 {
            let along = max(0, m - Double(39 - i) * speed / 4)
            let spot = route.at(along).0
            let course = Merc.bearing(spot, route.at(along + 20).0)
            let location = CLLocation(coordinate: spot, altitude: 1500, horizontalAccuracy: 5, verticalAccuracy: 5, course: course,
                                      speed: speed, timestamp: Date())
            var input = MapInput()
            input.fix = location
            input.route = following ? route : nil
            input.guidance = following ? navigator.update(location) : nil
            input.goal = following ? route.points.last : nil
            input.theme = night ? .night : .day
            let start = DispatchTime.now().uptimeNanoseconds
            decorate(&input)
            image = await withCheckedContinuation { go in frames.draw(input) { drawn, _ in go.resume(returning: drawn) } }
            spent.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
            try? await Task.sleep(nanoseconds: 60_000_000)
        }
        if let image = image { save(image, "\(city.name)-\(name)") }
        spent.sort()
        check(image != nil && spent[20] < 60, "\(city.name) \(name): mediana \(Int(spent[20])) ms por cuadro, el peor \(Int(spent[39])) ms")
    }

    await ride("dia", at: turnAt - 76, speed: 10, night: false)
    await ride("noche", at: turnAt - 150, speed: 15, night: true)
    await ride("rapido", at: route.lengthM / 2, speed: 27, night: false)
    await ride("sin-ruta", at: route.lengthM / 3, speed: 8, night: true, following: false)

    // Donde la ruta pasa frente a una cámara, si pasa.
    var m = 0.0
    while m < route.metres {
        let (spot, heading) = route.at(m)
        if let next = SpeedCameras.ahead(spot, heading: heading, cameras), (200.0...320.0).contains(next.metres) {
            await ride("camara", at: m, speed: 19, night: false)
            break
        }
        m += 40
    }
} catch {
    check(false, "\(city.name), la prueba con el mapa real: \(error)")
} }
await extras()
exit(failures == 0 ? 0 : 1)
