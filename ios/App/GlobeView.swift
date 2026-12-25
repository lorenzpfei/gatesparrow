import CoreLocation
import SwiftUI
import UIKit

struct GeoPoint {
    var lat: Double
    var lon: Double

    init(lat: Double, lon: Double) {
        self.lat = lat
        self.lon = lon
    }

    init(_ coordinate: CLLocationCoordinate2D) {
        self.init(lat: coordinate.latitude * .pi / 180, lon: coordinate.longitude * .pi / 180)
    }

    init(_ v: SIMD3<Double>) {
        self.init(lat: asin(max(-1, min(1, v.z))), lon: atan2(v.y, v.x))
    }

    var vector: SIMD3<Double> { [cos(lat) * cos(lon), cos(lat) * sin(lon), sin(lat)] }

    func distanceKm(to other: GeoPoint) -> Double {
        acos(max(-1, min(1, (vector * other.vector).sum()))) * 6371
    }

    func interpolated(to other: GeoPoint, _ t: Double) -> GeoPoint {
        let a = vector, b = other.vector
        let omega = acos(max(-1, min(1, (a * b).sum())))
        return omega < 1e-6 ? self : GeoPoint((a * sin((1 - t) * omega) + b * sin(t * omega)) / sin(omega))
    }

    func moved(by angle: Double, course: Double) -> GeoPoint {
        let latitude = asin(sin(lat) * cos(angle) + cos(lat) * sin(angle) * cos(course))
        return GeoPoint(lat: latitude, lon: lon + atan2(sin(course) * sin(angle) * cos(lat), cos(angle) - sin(lat) * sin(latitude)))
    }
}

enum Sun {
    static func overheadPoint(at date: Date) -> GeoPoint {
        let days = date.timeIntervalSince1970 / 86400 - 10957.5
        let degrees = Double.pi / 180
        let anomaly = (357.528 + 0.9856003 * days) * degrees
        let longitude = (280.460 + 0.9856474 * days + 1.915 * sin(anomaly) + 0.020 * sin(2 * anomaly)) * degrees
        let tilt = 23.439 * degrees
        let rightAscension = atan2(cos(tilt) * sin(longitude), cos(longitude))
        let siderealTime = (280.46061837 + 360.98564736629 * days) * degrees
        return GeoPoint(lat: asin(sin(tilt) * sin(longitude)), lon: rightAscension - siderealTime)
    }
}

private enum WorldMap {
    struct Country {
        let code: String
        let rings: [[GeoPoint]]
    }

    static let countries: [Country] = {
        struct Raw: Decodable {
            let cc: String
            let rings: [[Double]]
        }
        guard let url = Bundle.main.url(forResource: "countries", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let raw = try? JSONDecoder().decode([Raw].self, from: data)
        else { return [] }
        return raw.map { country in
            Country(code: country.cc, rings: country.rings.map { flat in
                stride(from: 0, to: flat.count - 1, by: 2).map { GeoPoint(lat: flat[$0 + 1] * .pi / 180, lon: flat[$0] * .pi / 180) }
            })
        }
    }()
}

private struct Projection {
    let center: CGPoint
    let radius: Double
    let view: GeoPoint
    private let sinLat0: Double
    private let cosLat0: Double
    private let east: SIMD3<Double>
    private let north: SIMD3<Double>
    private let forward: SIMD3<Double>

    init(view: GeoPoint, center: CGPoint, radius: Double) {
        self.view = view
        self.center = center
        self.radius = radius
        sinLat0 = sin(view.lat)
        cosLat0 = cos(view.lat)
        east = [-sin(view.lon), cos(view.lon), 0]
        north = [-sinLat0 * cos(view.lon), -sinLat0 * sin(view.lon), cosLat0]
        forward = view.vector
    }

    var webZoom: Double { log2(2 * .pi * radius / 256) }

    func rotated(_ v: SIMD3<Double>) -> SIMD3<Double> {
        [(v * east).sum(), (v * north).sum(), (v * forward).sum()]
    }

    func isVisible(_ shape: MapDetail.Shape, in size: CGSize) -> Bool {
        let reach = hypot(max(center.x, size.width - center.x), max(center.y, size.height - center.y)) / radius
        let angle = acos(max(-1, min(1, (shape.center * forward).sum())))
        return angle <= asin(min(1, reach)) + shape.spread
    }

    func rotated(_ p: GeoPoint) -> SIMD3<Double> {
        let dLon = p.lon - view.lon, sinLat = sin(p.lat), cosLat = cos(p.lat), cosDLon = cos(dLon)
        return [cosLat * sin(dLon), cosLat0 * sinLat - sinLat0 * cosLat * cosDLon, sinLat0 * sinLat + cosLat0 * cosLat * cosDLon]
    }

    func screen(_ v: SIMD3<Double>) -> CGPoint {
        CGPoint(x: center.x + radius * v.x, y: center.y - radius * v.y)
    }

    func invert(_ point: CGPoint) -> GeoPoint? {
        let x = (point.x - center.x) / radius, y = (center.y - point.y) / radius
        let rho2 = x * x + y * y
        guard rho2 <= 1 else { return nil }
        let z = sqrt(1 - rho2)
        return GeoPoint(lat: asin(max(-1, min(1, z * sinLat0 + y * cosLat0))), lon: view.lon + atan2(x, z * cosLat0 - y * sinLat0))
    }

    var disc: Path {
        Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }

    private func horizon(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> {
        let c = a + (b - a) * (a.z / (a.z - b.z))
        let length = max(hypot(c.x, c.y), 1e-9)
        return [c.x / length, c.y / length, 0]
    }

    func country(_ country: WorldMap.Country) -> Path {
        var path = Path()
        for ring in country.rings { self.ring(ring.map(rotated), into: &path) }
        return path
    }

    func ring(_ v: [SIMD3<Double>], into path: inout Path) {
        guard let start = v.firstIndex(where: { $0.z >= 0 }) else { return }
        path.move(to: screen(v[start]))
        var exit: SIMD3<Double>?
        for k in 1...v.count {
            let a = v[(start + k - 1) % v.count], b = v[(start + k) % v.count]
            switch (a.z >= 0, b.z >= 0) {
            case (true, true):
                path.addLine(to: screen(b))
            case (true, false):
                let crossing = horizon(a, b)
                path.addLine(to: screen(crossing))
                exit = crossing
            case (false, true):
                let entry = horizon(a, b)
                if let exit { limb(from: exit, to: entry, into: &path) }
                path.addLine(to: screen(b))
            case (false, false):
                break
            }
        }
        path.closeSubpath()
    }

    private func limb(from a: SIMD3<Double>, to b: SIMD3<Double>, into path: inout Path) {
        let start = atan2(a.y, a.x)
        var delta = atan2(b.y, b.x) - start
        if delta > .pi { delta -= 2 * .pi } else if delta < -.pi { delta += 2 * .pi }
        let steps = max(1, Int(abs(delta) / 0.08))
        for step in 1...steps {
            let angle = start + delta * Double(step) / Double(steps)
            path.addLine(to: screen([cos(angle), sin(angle), 0]))
        }
    }

    func arc(from a: GeoPoint, to b: GeoPoint) -> [[CGPoint]] {
        let steps = max(2, Int(a.distanceKm(to: b) / 6371 / 0.02))
        var runs: [[CGPoint]] = []
        var current: [CGPoint] = []
        for step in 0...steps {
            let r = rotated(a.interpolated(to: b, Double(step) / Double(steps)))
            if r.z >= 0 {
                current.append(screen(r))
            } else if !current.isEmpty {
                runs.append(current)
                current = []
            }
        }
        if !current.isEmpty { runs.append(current) }
        return runs
    }
}

struct GlobeData {
    struct Route: Identifiable {
        let id: String
        let from: String
        let to: String
        let fromPoint: GeoPoint
        let toPoint: GeoPoint
        var flights: [Flight]
    }

    struct Stop: Identifiable {
        let id: String
        let point: GeoPoint
        let airport: String?
        var stays: [Stay]
    }

    let routes: [Route]
    let stops: [Stop]
    let visited: Set<String>
    let flights: [Flight]
    let stays: [Stay]

    init(flights: [Flight], stays: [Stay], visited: Set<String>) {
        var routes: [String: Route] = [:]
        var stops: [String: Stop] = [:]
        let flown = flights.filter { $0.state != "cancelled" }
        for flight in flown {
            let points = flight.airportCodes.compactMap { code in AirportDirectory.airport(code)?.geoPoint.map { (code, $0) } }
            guard points.count == 2, points[0].0 != points[1].0 else { continue }
            for (code, point) in points { stops[code] = Stop(id: code, point: point, airport: code, stays: []) }
            let ordered = points[0].0 < points[1].0 ? points : points.reversed()
            let id = "\(ordered[0].0)-\(ordered[1].0)"
            routes[id, default: Route(id: id, from: ordered[0].0, to: ordered[1].0, fromPoint: ordered[0].1, toPoint: ordered[1].1, flights: [])].flights.append(flight)
        }
        for stay in stays {
            guard let coordinate = stay.coordinate else { continue }
            let id = "stay-\(stay.countryCode ?? "")-\(stay.city ?? stay.name)"
            stops[id, default: Stop(id: id, point: GeoPoint(coordinate), airport: nil, stays: [])].stays.append(stay)
        }
        self.routes = routes.values.sorted { $0.id < $1.id }
        self.stops = stops.values.sorted { $0.id < $1.id }
        self.visited = visited
        self.flights = flown
        self.stays = stays
    }

    var initialView: GeoPoint {
        let lat = stops.reduce(0) { $0 + $1.point.lat } / Double(max(stops.count, 1))
        let lon = atan2(stops.reduce(0) { $0 + sin($1.point.lon) }, stops.reduce(0) { $0 + cos($1.point.lon) })
        return GeoPoint(lat: lat, lon: lon)
    }
}

private extension AirportInfo {
    var geoPoint: GeoPoint? {
        guard let lat, let lon else { return nil }
        return GeoPoint(CLLocationCoordinate2D(latitude: lat, longitude: lon))
    }
}

extension Flight {
    var airportCodes: [String] {
        [snapshot?.origin, snapshot?.destination].compactMap { $0?.iata ?? $0?.code }
    }
}

enum GlobeSelection: Equatable {
    case route(String)
    case country(String)
    case stops([String])
}

private struct GlobeRenderer {
    let data: GlobeData
    let projection: Projection
    let selection: GlobeSelection?
    var showsLabels = true
    var progress: Double?
    var device: DeviceLocation.Position?
    var night: Date?
    var detail: MapDetail.Contents?
    var size = CGSize.zero

    struct Marker {
        var point: CGPoint
        var stops: [GlobeData.Stop]
        var isStay: Bool { stops.allSatisfy { $0.airport == nil } }
        var label: String? {
            let airports = stops.compactMap(\.airport)
            return airports.count == 1 ? airports[0] : nil
        }
    }

    var markers: [Marker] {
        var markers: [Marker] = []
        for stop in data.stops {
            let v = projection.rotated(stop.point)
            guard v.z >= 0 else { continue }
            let point = projection.screen(v)
            if let index = markers.firstIndex(where: { hypot($0.point.x - point.x, $0.point.y - point.y) < 14 }) {
                markers[index].stops.append(stop)
            } else {
                markers.append(Marker(point: point, stops: [stop]))
            }
        }
        return markers
    }

    func draw(in context: inout GraphicsContext) {
        context.fill(projection.disc, with: .color(Palette.globeOcean))

        let showsFineLand = detail != nil && projection.webZoom >= 4
        var land = Path()
        var scratched = Path()
        var highlighted = Path()
        if showsFineLand, let detail {
            for shape in detail.land where projection.isVisible(shape, in: size) { projection.ring(shape.points.map(projection.rotated), into: &land) }
        }
        for country in showsFineLand ? [] : WorldMap.countries {
            let path = projection.country(country)
            if selection == .country(country.code), !country.code.isEmpty {
                highlighted.addPath(path)
            } else if data.visited.contains(country.code) {
                scratched.addPath(path)
            } else {
                land.addPath(path)
            }
        }
        context.fill(land, with: .color(Palette.globeLand), style: FillStyle(eoFill: true))
        context.fill(scratched, with: .color(Palette.globeVisited), style: FillStyle(eoFill: true))
        context.fill(highlighted, with: .color(Palette.globeSelected), style: FillStyle(eoFill: true))
        for path in [land, scratched, highlighted] {
            context.stroke(path, with: .color(Palette.globeOcean), lineWidth: 0.5)
        }
        if let detail { drawWater(detail, in: &context) }
        if let night { drawNight(at: night, in: context) }
        context.stroke(projection.disc, with: .color(Palette.inkSecondary.opacity(0.3)), lineWidth: 0.5)

        let selectedRoute: String? = if case .route(let id) = selection { id } else { nil }
        for route in data.routes {
            let isSelected = route.id == selectedRoute
            var path = Path()
            for run in projection.arc(from: route.fromPoint, to: route.toPoint) { path.addLines(run) }
            if let leg, let flown {
                var done = Path()
                for run in projection.arc(from: leg.start, to: leg.start.interpolated(to: leg.end, flown)) { done.addLines(run) }
                let style = StrokeStyle(lineWidth: 2, lineCap: .round)
                context.stroke(path, with: .color(Palette.accent.opacity(0.4)), style: style)
                context.stroke(done, with: .color(Palette.accent), style: style)
                continue
            }
            context.stroke(
                path,
                with: .color(isSelected ? Palette.globeSelected : Palette.accent.opacity(selectedRoute == nil ? 1 : 0.4)),
                style: StrokeStyle(lineWidth: isSelected ? 3.5 : min(1.25 + Double(route.flights.count) * 0.5, 3.5), lineCap: .round)
            )
        }

        var labels: [CGRect] = []
        for marker in markers {
            let size = marker.isStay ? 10.0 : 8.0
            let dot = Path(ellipseIn: CGRect(x: marker.point.x - size / 2, y: marker.point.y - size / 2, width: size, height: size))
            context.fill(dot, with: .color(marker.isStay ? Palette.globeStay : Palette.accent))
            context.stroke(dot, with: .color(Palette.globeLand), lineWidth: 1.5)
            guard showsLabels, let label = marker.label else { continue }
            let text = context.resolve(Text(verbatim: label).font(.caption2.weight(.semibold)).foregroundStyle(Palette.accent))
            let textSize = text.measure(in: CGSize(width: 100, height: 20))
            let frame = CGRect(x: marker.point.x + size / 2 + 3, y: marker.point.y - textSize.height / 2, width: textSize.width, height: textSize.height)
            guard !labels.contains(where: { $0.intersects(frame) }), !markers.contains(where: { frame.insetBy(dx: -4, dy: -4).contains($0.point) }) else { continue }
            labels.append(frame)
            context.draw(text, in: frame)
        }

        let plane = plane
        if let plane { labels.append(CGRect(x: plane.point.x - 15, y: plane.point.y - 15, width: 30, height: 30)) }
        if let detail { drawNames(detail, avoiding: labels + markers.map { CGRect(x: $0.point.x - 6, y: $0.point.y - 6, width: 12, height: 12) }, in: &context) }
        if let plane { draw(plane, in: context) }
    }

    private var leg: (start: GeoPoint, end: GeoPoint)? {
        guard data.routes.count == 1, let route = data.routes.first, let origin = data.flights.first?.airportCodes.first else { return nil }
        return origin == route.from ? (route.fromPoint, route.toPoint) : (route.toPoint, route.fromPoint)
    }

    private var flown: Double? {
        guard let device, let leg else { return progress }
        return min(1, leg.start.distanceKm(to: device.point) / max(leg.start.distanceKm(to: leg.end), 1))
    }

    private var plane: (point: CGPoint, heading: Angle)? {
        guard let leg else { return nil }
        let position: GeoPoint
        let next: GeoPoint
        if let device {
            position = device.point
            next = device.course.map { position.moved(by: 0.002, course: $0) } ?? position.interpolated(to: leg.end, 0.01)
        } else if let progress {
            position = leg.start.interpolated(to: leg.end, progress)
            next = leg.start.interpolated(to: leg.end, progress + 0.001)
        } else {
            return nil
        }
        let rotated: SIMD3<Double> = projection.rotated(position)
        guard rotated.z >= 0 else { return nil }
        let point = projection.screen(rotated), ahead = projection.screen(projection.rotated(next))
        return (point, .radians(atan2(ahead.y - point.y, ahead.x - point.x)))
    }

    private func drawNight(at date: Date, in context: GraphicsContext) {
        let midnight: SIMD3<Double> = -Sun.overheadPoint(at: date).vector
        let length = hypot(midnight.x, midnight.y)
        let side: SIMD3<Double> = [-midnight.y / length, midnight.x / length, 0]
        let up: SIMD3<Double> = [-midnight.z * side.y, midnight.z * side.x, midnight.x * side.y - midnight.y * side.x]
        let steps = 45
        let rings: [Path] = (0..<steps).map { step in
            let radius = (90 - 0.8 - Double(step) * 0.4) * .pi / 180
            let ring: [SIMD3<Double>] = (0..<120).map { index in
                let angle = Double(index) * .pi / 60
                let outward: SIMD3<Double> = side * cos(angle) + up * sin(angle)
                let point: SIMD3<Double> = midnight * cos(radius) + outward * sin(radius)
                return projection.rotated(point)
            }
            var path = Path()
            projection.ring(ring, into: &path)
            return path
        }
        // Each band is filled once and without antialiasing, because stacked translucent fills shift the color and leave visible seams.
        for step in 0..<steps {
            var band = rings[step]
            if step + 1 < steps { band.addPath(rings[step + 1]) }
            context.fill(band, with: .color(Palette.globeNight.opacity(0.5 * Double(step + 1) / Double(steps))), style: FillStyle(eoFill: true, antialiased: false))
        }
    }

    private func draw(_ plane: (point: CGPoint, heading: Angle), in context: GraphicsContext) {
        var context = context
        context.translateBy(x: plane.point.x, y: plane.point.y)
        context.rotate(by: plane.heading)
        for (size, color) in [(30.0, Palette.globeLand), (22.0, Palette.globeSelected)] {
            context.draw(Text(Image(systemName: "airplane")).font(.system(size: size, weight: .bold)).foregroundStyle(color), at: .zero)
        }
    }

    private func drawWater(_ detail: MapDetail.Contents, in context: inout GraphicsContext) {
        let zoom = projection.webZoom
        var lakes = Path()
        for lake in detail.lakes where lake.zoom <= zoom {
            for ring in lake.rings where projection.isVisible(ring, in: size) { projection.ring(ring.points.map(projection.rotated), into: &lakes) }
        }
        context.fill(lakes, with: .color(Palette.globeOcean), style: FillStyle(eoFill: true))
        guard zoom >= 4 else { return }
        var rivers = Path()
        for river in detail.rivers where river.zoom <= zoom {
            for line in river.lines where projection.isVisible(line, in: size) {
                for run in line.points.map(projection.rotated).split(whereSeparator: { $0.z < 0 }) { rivers.addLines(run.map(projection.screen)) }
            }
        }
        context.stroke(rivers, with: .color(Palette.globeOcean), lineWidth: 1.25)
    }

    private func drawNames(_ detail: MapDetail.Contents, avoiding occupied: [CGRect], in context: inout GraphicsContext) {
        let zoom = projection.webZoom
        let canvas = CGRect(origin: .zero, size: size)
        var occupied = occupied

        func place(_ text: Text, at vector: SIMD3<Double>, dot: Bool) {
            let position = projection.rotated(vector)
            guard position.z > 0.2 else { return }
            let point = projection.screen(position)
            guard canvas.contains(point) else { return }
            let resolved = context.resolve(text)
            let textSize = resolved.measure(in: CGSize(width: 160, height: 20))
            let frame = CGRect(x: dot ? point.x + 5 : point.x - textSize.width / 2, y: point.y - textSize.height / 2, width: textSize.width, height: textSize.height)
            let area = dot ? frame.union(CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)) : frame
            guard !occupied.contains(where: { $0.intersects(area) }) else { return }
            occupied.append(area.insetBy(dx: -4, dy: -2))
            if dot { context.fill(Path(ellipseIn: CGRect(x: point.x - 2, y: point.y - 2, width: 4, height: 4)), with: .color(Palette.inkSecondary)) }
            context.draw(resolved, in: frame)
        }

        for city in detail.cities.prefix(while: { $0.zoom <= zoom }) {
            place(Text(verbatim: city.name).font(.caption2).foregroundStyle(Palette.accent), at: city.point, dot: true)
        }
        for lake in detail.lakes {
            guard let labelZoom = lake.labelZoom, labelZoom <= zoom, let name = lake.name, let center = lake.rings.first?.center else { continue }
            place(Text(verbatim: name).font(.caption2.italic()).foregroundStyle(Palette.inkSecondary), at: center, dot: false)
        }
    }

    func hit(at point: CGPoint) -> GlobeSelection? {
        if let marker = markers.min(by: { distance($0.point, point) < distance($1.point, point) }), distance(marker.point, point) < 14 {
            return .stops(marker.stops.map(\.id))
        }
        var nearest: (id: String, distance: Double)?
        for route in data.routes {
            for run in projection.arc(from: route.fromPoint, to: route.toPoint) {
                for (a, b) in zip(run, run.dropFirst()) {
                    let d = segmentDistance(point, a, b)
                    if d < (nearest?.distance ?? 20) { nearest = (route.id, d) }
                }
            }
        }
        if let nearest { return .route(nearest.id) }
        guard projection.invert(point) != nil else { return nil }
        return WorldMap.countries
            .first { !$0.code.isEmpty && projection.country($0).contains(point, eoFill: true) }
            .map { .country($0.code) }
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(a.x - b.x, a.y - b.y) }

    private func segmentDistance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> Double {
        let dx = b.x - a.x, dy = b.y - a.y
        let length2 = dx * dx + dy * dy
        let t = length2 == 0 ? 0 : max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / length2))
        return distance(p, CGPoint(x: a.x + t * dx, y: a.y + t * dy))
    }
}

struct GlobePreview: View {
    let data: GlobeData
    @Binding var view: GeoPoint?
    let open: () -> Void

    @State private var dragStart: GeoPoint?
    @State private var radius = 150.0

    var body: some View {
        VStack(spacing: 8) {
            let shownView = view ?? data.initialView
            let shownRadius = radius
            Canvas { context, size in
                let projection = Projection(view: shownView, center: CGPoint(x: size.width / 2, y: size.height / 2), radius: shownRadius)
                GlobeRenderer(data: data, projection: projection, selection: nil, showsLabels: false).draw(in: &context)
            }
            .frame(height: 320)
            .onGeometryChange(for: Double.self) { min($0.size.width, $0.size.height) / 2 - 12 } action: { radius = $0 }
            .contentShape(Rectangle())
            .gesture(HorizontalPan { translation in
                let start = dragStart ?? view ?? data.initialView
                dragStart = start
                view = GeoPoint(lat: start.lat, lon: start.lon - translation / radius)
            } onEnd: {
                dragStart = nil
            })
            .onTapGesture(perform: open)
            .overlay(alignment: .bottomTrailing) { ExpandIcon().padding(.trailing, 16) }
            .accessibilityElement()
            .accessibilityLabel("past.globe")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { open() }
            GlobeLegend(showsStays: data.stops.contains { $0.airport == nil })
                .padding(.horizontal, 20)
        }
    }
}

struct RouteGlobe {
    let radius: Double
    let location: DeviceLocation?
    let showsNight: Bool
    let daylight: Daylight?
    let progress: (Date) -> Double?
}

struct FlightRouteMap: View {
    let data: GlobeData
    let location: DeviceLocation?
    let showsNight: Bool
    let progress: (Date) -> Double?
    let open: (GeoPoint, Double) -> Void
    private let route: GlobeData.Route

    @State private var rotation = 0.0
    @State private var dragStart: Double?
    @State private var size = CGSize(width: 393, height: Self.height)

    static let height: CGFloat = 330
    private static let insets = EdgeInsets(top: 104, leading: 0, bottom: 48, trailing: 0)

    init?(flight: Flight, location: DeviceLocation?, progress: @escaping (Date) -> Double?, open: @escaping (GeoPoint, Double) -> Void) {
        data = GlobeData(flights: [flight], stays: [], visited: [])
        guard let route = data.routes.first else { return nil }
        self.route = route
        self.location = location
        self.showsNight = !flight.archived
        self.progress = progress
        self.open = open
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { timeline in
            let device = location?.position(at: timeline.date)
            let progress = progress(timeline.date)
            canvas(progress: progress, device: device, night: showsNight ? timeline.date : nil)
                .overlay(alignment: .bottomLeading) {
                    if device != nil || progress != nil {
                        Text(LocalizedStringKey(device == nil ? "route.position_estimated" : "route.position_gps"))
                            .font(.caption)
                            .foregroundStyle(Palette.inkSecondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .padding(.leading, 16)
                            .padding(.trailing, 56)
                            .padding(.bottom, 12)
                    }
                }
        }
        .task(id: location != nil) { await location?.track() }
        .frame(height: Self.height)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .contentShape(Rectangle())
        .gesture(HorizontalPan { translation in
            let start = dragStart ?? rotation
            dragStart = start
            rotation = start - translation / projection(in: size).radius
        } onEnd: {
            dragStart = nil
        })
        .onTapGesture(perform: openGlobe)
        .overlay(alignment: .bottomTrailing) { ExpandIcon().padding(12) }
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: [route.from, route.to].map { AirportDirectory.airport($0)?.city ?? $0 }.formatted(.list(type: .and))))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { openGlobe() }
    }

    private func canvas(progress: Double?, device: DeviceLocation.Position?, night: Date?) -> some View {
        Canvas { context, size in
            let projection = projection(in: size)
            GlobeRenderer(data: data, projection: projection, selection: nil, showsLabels: false, progress: progress, device: device, night: night).draw(in: &context)
            var labels = context
            for _ in 0..<2 { labels.addFilter(.shadow(color: Palette.globeLand, radius: 1.5)) }
            let from = projection.rotated(route.fromPoint), to = projection.rotated(route.toPoint)
            for (code, position, isLeft) in [(route.from, from, from.x < to.x), (route.to, to, to.x <= from.x)] where position.z >= 0 {
                let point = projection.screen(position)
                let label = Text(verbatim: code).font(.caption2.weight(.semibold)).foregroundStyle(Palette.accent)
                labels.draw(label, at: CGPoint(x: point.x + (isLeft ? -8 : 8), y: point.y), anchor: isLeft ? .trailing : .leading)
            }
        }
    }

    private func openGlobe() {
        let projection = projection(in: size)
        open(projection.view, projection.radius)
    }

    private func projection(in size: CGSize) -> Projection {
        let sum = route.fromPoint.vector + route.toPoint.vector
        let length = (sum * sum).sum().squareRoot()
        var view = length < 1e-3 ? route.fromPoint : GeoPoint(sum / length)
        // Seen from straight above its midpoint a great circle looks like a straight line, so look from closer to the equator.
        let halfAngle = acos(min(1, length / 2))
        let tilt = max(0, min(abs(view.lat) * 0.5 * min(1, halfAngle / 0.75), 1.35 - halfAngle))
        view.lat -= view.lat < 0 ? -tilt : tilt

        let points = Projection(view: view, center: .zero, radius: 1).arc(from: route.fromPoint, to: route.toPoint).joined()
        let minX = points.map(\.x).min() ?? 0, maxX = points.map(\.x).max() ?? 0
        let minY = points.map(\.y).min() ?? 0, maxY = points.map(\.y).max() ?? 0
        let fitted = min((size.width - 96) / max(maxX - minX, 1e-6), (size.height - Self.insets.top - Self.insets.bottom - 24) / max(maxY - minY, 1e-6))
        let radius = min(fitted, min(size.width, size.height) * 7.5)
        let center = CGPoint(x: size.width / 2 - radius * (minX + maxX) / 2, y: (size.height + Self.insets.top - Self.insets.bottom) / 2 - radius * (minY + maxY) / 2)
        view.lon += rotation
        return Projection(view: view, center: center, radius: radius)
    }
}

private struct ExpandIcon: View {
    var body: some View {
        Image(systemName: "arrow.up.left.and.arrow.down.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Palette.accent)
            .frame(width: 32, height: 32)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: Circle())
    }
}

extension View {
    func globeFullScreen(isPresented: Binding<Bool>, view: GeoPoint?, route: RouteGlobe? = nil, data: @escaping () -> GlobeData) -> some View {
        fullScreenCover(isPresented: isPresented) {
            let data = data()
            GlobeScreen(data: data, initialView: view ?? data.initialView, route: route)
        }
    }
}

private struct HorizontalPan: UIGestureRecognizerRepresentable {
    let onChange: (Double) -> Void
    let onEnd: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .changed: onChange(recognizer.translation(in: recognizer.view).x)
        case .ended, .cancelled, .failed: onEnd()
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }
    }
}

private struct GlobeLegend: View {
    let showsStays: Bool

    var body: some View {
        HStack(spacing: 14) {
            item("past.airports", Circle().fill(Palette.accent))
            if showsStays {
                item("past.stays", Circle().fill(Palette.globeStay))
            }
            item("past.countries", RoundedRectangle(cornerRadius: 2).fill(Palette.globeVisited))
        }
        .font(.caption)
        .foregroundStyle(Palette.inkSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func item(_ title: LocalizedStringKey, _ swatch: some View) -> some View {
        HStack(spacing: 5) {
            swatch.frame(width: 8, height: 8)
            Text(title)
        }
    }
}

private struct GlobeScreen: View {
    let data: GlobeData

    @Environment(\.dismiss) private var dismiss
    @State private var view: GeoPoint
    @State private var zoom = 1.0
    @State private var dragStart: GeoPoint?
    @State private var pinchStart: (zoom: Double, anchor: GeoPoint?)?
    @State private var selection: GlobeSelection?
    @State private var spin: Task<Void, Never>?
    @State private var size = CGSize.zero

    @State private var detail: MapDetail.Contents?
    @State private var scrubbed: Date?
    private let route: RouteGlobe?

    init(data: GlobeData, initialView: GeoPoint, route: RouteGlobe?) {
        self.data = data
        self.route = route
        _view = State(initialValue: initialView)
    }

    private var maxZoom: Double { route == nil ? 10 : 40 }
    private var baseRadius: Double { max(1, min(size.width, size.height) / 2 - 16) }

    private func projection(view: GeoPoint? = nil, zoom: Double? = nil) -> Projection {
        Projection(view: view ?? self.view, center: CGPoint(x: size.width / 2, y: size.height * 0.42), radius: baseRadius * (zoom ?? self.zoom))
    }

    var body: some View {
        let projection = projection()
        GeometryReader { geometry in
            TimelineView(.periodic(from: .now, by: 10)) { timeline in
                let renderer = GlobeRenderer(data: data, projection: projection, selection: selection, progress: progress(at: timeline.date), device: scrubbed == nil ? route?.location?.position(at: timeline.date) : nil, night: route?.showsNight == true ? scrubbed ?? timeline.date : nil, detail: detail, size: size)
                Canvas { context, _ in
                    renderer.draw(in: &context)
                }
            }
            .contentShape(Rectangle())
            .gesture(rotate.simultaneously(with: magnify))
            .simultaneousGesture(SpatialTapGesture().onEnded { value in
                guard route == nil else { return }
                selection = GlobeRenderer(data: data, projection: self.projection(), selection: nil).hit(at: value.location)
            })
            .onChange(of: geometry.size, initial: true) {
                let isFirst = size == .zero
                size = geometry.size
                if isFirst, let route { zoom = max(1, min(maxZoom, route.radius / baseRadius)) }
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .ignoresSafeArea()
        .overlay(alignment: .topLeading) {
            Button("action.close", systemImage: "xmark") { dismiss() }
                .labelStyle(.iconOnly)
                .font(.body.weight(.semibold))
                .foregroundStyle(Palette.accent)
                .frame(width: 44, height: 44)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: Circle())
                .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                .padding(.leading, 16)
        }
        .overlay(alignment: .topTrailing) {
            if currentPosition != nil {
                Button("route.locate", systemImage: "location.fill", action: showCurrentPosition)
                    .labelStyle(.iconOnly)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Palette.accent)
                    .frame(width: 44, height: 44)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: Circle())
                    .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                    .padding(.trailing, 16)
            }
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 10) {
                if scrubbed == nil, currentPosition != nil {
                    Text(LocalizedStringKey(devicePosition == nil ? "route.position_estimated" : "route.position_gps"))
                        .font(.caption)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Palette.inkSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                if let daylight = route?.daylight {
                    DaylightScrubber(daylight: daylight, date: $scrubbed)
                }
            }
            .padding(.horizontal, 16)
        }
        .task { await route?.location?.track() }
        .task {
            guard route != nil else { return }
            detail = await Task.detached { MapDetail.contents }.value
        }
        .sheet(isPresented: Binding(get: { selection != nil }, set: { if !$0 { selection = nil } })) {
            if let selection {
                GlobeSelectionSheet(data: data, selection: selection)
                    .presentationDetents([.fraction(0.4), .large])
                    .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.4)))
            }
        }
        .onDisappear { spin?.cancel() }
    }

    private func progress(at date: Date) -> Double? {
        guard let scrubbed, let flight = route?.daylight?.flight else { return route?.progress(date) }
        return scrubbed.timeIntervalSince(flight.lowerBound) / flight.upperBound.timeIntervalSince(flight.lowerBound)
    }

    private var devicePosition: GeoPoint? { route?.location?.position(at: .now)?.point }

    private var currentPosition: GeoPoint? {
        if let devicePosition { return devicePosition }
        guard let progress = route?.progress(.now), let line = data.routes.first else { return nil }
        let isForward = data.flights.first?.airportCodes.first == line.from
        return line.fromPoint.interpolated(to: line.toPoint, isForward ? progress : 1 - progress)
    }

    private func showCurrentPosition() {
        guard let currentPosition else { return }
        spin?.cancel()
        view = currentPosition
        zoom = max(zoom, 12)
    }

    private var rotate: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard pinchStart == nil else { return }
                spin?.cancel()
                let start = dragStart ?? view
                dragStart = start
                view = rotated(start, by: value.translation)
            }
            .onEnded { value in
                dragStart = nil
                guard pinchStart == nil else { return }
                coast(velocity: value.velocity)
            }
    }

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                spin?.cancel()
                dragStart = nil
                let start = pinchStart ?? (zoom, projection().invert(value.startLocation))
                pinchStart = start
                zoom = max(1, min(maxZoom, start.zoom * value.magnification))
                guard let anchor = start.anchor else { return }
                for _ in 0..<2 {
                    let current = projection()
                    let v = current.rotated(anchor)
                    guard v.z > 0 else { return }
                    let point = current.screen(v)
                    view = rotated(view, by: CGSize(width: value.startLocation.x - point.x, height: value.startLocation.y - point.y))
                }
            }
            .onEnded { _ in pinchStart = nil }
    }

    private func rotated(_ start: GeoPoint, by translation: CGSize) -> GeoPoint {
        let radius = baseRadius * zoom
        return GeoPoint(lat: max(-1.4, min(1.4, start.lat + translation.height / radius)), lon: start.lon - translation.width / radius)
    }

    private func coast(velocity: CGSize) {
        var velocity = velocity
        spin = Task { @MainActor in
            while !Task.isCancelled, hypot(velocity.width, velocity.height) > 20 {
                try? await Task.sleep(for: .milliseconds(16))
                view = rotated(view, by: CGSize(width: velocity.width * 0.016, height: velocity.height * 0.016))
                velocity = CGSize(width: velocity.width * 0.9, height: velocity.height * 0.9)
            }
        }
    }
}

private struct GlobeSelectionSheet: View {
    let data: GlobeData
    let selection: GlobeSelection

    private var content: (title: String, subtitle: String?, flights: [Flight], stays: [Stay]) {
        switch selection {
        case .route(let id):
            guard let route = data.routes.first(where: { $0.id == id }) else { return ("", nil, [], []) }
            let cities = [route.from, route.to].map { AirportDirectory.airport($0)?.city ?? $0 }.joined(separator: " – ")
            return ("\(route.from) – \(route.to)", "\(cities) · \(distance(route.fromPoint.distanceKm(to: route.toPoint)))", route.flights, [])
        case .country(let code):
            let flights = data.flights.filter { $0.airportCodes.contains { AirportDirectory.airport($0)?.cc == code } }
            let stays = data.stays.filter { $0.countryCode == code }
            let years = Set(flights.map { String($0.date.prefix(4)) } + stays.map { String($0.checkIn.prefix(4)) }).sorted()
            let name = Locale.current.localizedString(forRegionCode: code) ?? code
            if flights.isEmpty && stays.isEmpty {
                return (name, String(localized: "past.globe.not_visited"), [], [])
            }
            let nights = stays.reduce(0) { $0 + $1.nights }
            let subtitle = nights > 0
                ? "\(years.joined(separator: ", ")) · \(String(localized: "past.globe.nights \(nights)"))"
                : years.joined(separator: ", ")
            return (name, subtitle, flights, stays)
        case .stops(let ids):
            let stops = data.stops.filter { ids.contains($0.id) }
            let airports = stops.compactMap(\.airport)
            let flights = data.flights.filter { !Set($0.airportCodes).isDisjoint(with: airports) }
            let stays = stops.flatMap(\.stays)
            let cities = Set(airports.compactMap { AirportDirectory.airport($0)?.city } + stays.compactMap(\.city)).sorted()
            let title = airports.isEmpty ? cities.joined(separator: ", ") : airports.joined(separator: ", ")
            return (title, airports.isEmpty ? nil : cities.joined(separator: ", "), flights, stays)
        }
    }

    var body: some View {
        let content = content
        NavigationStack {
            List {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: content.title)
                        .font(.title2.bold())
                    if let subtitle = content.subtitle {
                        Text(verbatim: subtitle)
                            .font(.subheadline)
                            .foregroundStyle(Palette.inkSecondary)
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                if !content.stays.isEmpty {
                    Section("past.stays") {
                        ForEach(content.stays.sorted { $0.checkIn > $1.checkIn }) { stay in
                            NavigationLink(value: StayRoute(id: stay.id)) { StayRow(stay: stay) }
                        }
                    }
                }
                if !content.flights.isEmpty {
                    Section("past.flights") {
                        ForEach(content.flights.sorted { $0.date > $1.date }) { flight in
                            NavigationLink(value: flight.id) { PastFlightRow(flight: flight) }
                        }
                    }
                }
            }
            .listSectionSpacing(.compact)
            .navigationDestination(for: Int.self) { FlightDetailView(flightId: $0) }
            .navigationDestination(for: StayRoute.self) { StayDetailView(stayId: $0.id) }
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}
