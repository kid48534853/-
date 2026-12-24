import Foundation

final class GpxManager: NSObject, XMLParserDelegate {
    private var parsedName: String = ""
    private var parsedPoints: [GeoPoint] = []
    private var curElement: String = ""
    private var curLat: Double?
    private var curLon: Double?
    private var curEle: Double?
    private var inWpt = false

    private let docsDir: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
    private var routesFileUrl: URL { docsDir.appendingPathComponent("peaklink_routes.json") }
    private var liveTrackFileUrl: URL { docsDir.appendingPathComponent("peaklink_active_track.json") }
    private var activeSessionFileUrl: URL { docsDir.appendingPathComponent("peaklink_active_session.json") }

    func loadSavedRoutes() -> [GpxRoute] {
        guard let data = try? Data(contentsOf: routesFileUrl) else { return [] }
        return (try? JSONDecoder().decode([GpxRoute].self, from: data)) ?? []
    }

    func saveRoutes(_ routes: [GpxRoute]) {
        if let data = try? JSONEncoder().encode(routes) {
            try? data.write(to: routesFileUrl, options: .atomic)
        }
    }

    func loadUnfinishedTrack() -> [GeoPoint] {
        guard let data = try? Data(contentsOf: liveTrackFileUrl) else { return [] }
        return (try? JSONDecoder().decode([GeoPoint].self, from: data)) ?? []
    }

    func saveUnfinishedTrack(_ points: [GeoPoint]) {
        if points.isEmpty {
            try? FileManager.default.removeItem(at: liveTrackFileUrl)
            return
        }
        if let data = try? JSONEncoder().encode(points) {
            try? data.write(to: liveTrackFileUrl, options: .atomic)
        }
    }

    func loadActiveSession() -> PersistedTrailSession? {
        guard let data = try? Data(contentsOf: activeSessionFileUrl) else { return nil }
        return try? JSONDecoder().decode(PersistedTrailSession.self, from: data)
    }

    func saveActiveSession(_ session: PersistedTrailSession?) {
        guard let session = session else {
            try? FileManager.default.removeItem(at: activeSessionFileUrl)
            return
        }
        if let data = try? JSONEncoder().encode(session) {
            try? data.write(to: activeSessionFileUrl, options: .atomic)
        }
    }

    func importGpx(from url: URL) -> GpxRoute? {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return nil }

        parsedName = ""
        parsedPoints = []
        curElement = ""
        curLat = nil; curLon = nil; curEle = nil
        inWpt = false

        let parser = XMLParser(data: data)
        parser.delegate = self
        guard parser.parse(), !parsedPoints.isEmpty else { return nil }

        let title = parsedName.isEmpty ? url.deletingPathExtension().lastPathComponent : parsedName
        let stats = ElevationAndEpEngine.analyze(routeName: title, rawPoints: parsedPoints)
        return GpxRoute(
            id: UUID().uuidString,
            name: title,
            points: parsedPoints,
            distanceKm: stats.distance3dKm,
            ascentM: stats.ascentM,
            descentM: stats.descentM,
            isRecorded: false,
            createdAtMs: Int64(Date().timeIntervalSince1970 * 1000)
        )
    }

    func exportGpxXml(route: GpxRoute) -> String {
        let iso = ISO8601DateFormatter()
        let actType = route.activityType ?? (route.isRecorded ? "trail_run" : "route")
        var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        xml += "<gpx version=\"1.1\" creator=\"PeakLink iOS v0.6.0\" xmlns=\"http://www.topografix.com/GPX/1/1\" xmlns:pl=\"https://peaklink.app/gpx/v1\">\n"
        xml += "  <trk>\n"
        xml += "    <name>\(xmlEscape(route.name))</name>\n"
        xml += "    <type>\(actType)</type>\n"
        if route.totalEp != nil || !(route.laps?.isEmpty ?? true) {
            xml += "    <extensions>\n"
            if let ep = route.totalEp {
                xml += String(format: "      <pl:total_ep>%.2f</pl:total_ep>\n", ep)
            }
            if let eph = route.totalEph {
                xml += String(format: "      <pl:total_eph>%.2f</pl:total_eph>\n", eph)
            }
            if let gm = route.gapModel {
                xml += "      <pl:gap_model>\(gm)</pl:gap_model>\n"
            }
            if let laps = route.laps, !laps.isEmpty {
                xml += "      <pl:laps>\n"
                for lap in laps {
                    xml += String(
                        format: "        <pl:lap num=\"%d\" elapsed_s=\"%d\" moving_s=\"%d\" d2d_m=\"%.1f\" d3d_m=\"%.1f\" asc_m=\"%.1f\" desc_m=\"%.1f\" ep=\"%.2f\" eph=\"%@\"/>\n",
                        lap.lapNumber, lap.elapsedTimeSec, lap.movingTimeSec,
                        lap.distance2dM, lap.distance3dM, lap.ascentM, lap.descentM,
                        lap.ep, lap.eph.map { String(format: "%.2f", $0) } ?? ""
                    )
                }
                xml += "      </pl:laps>\n"
            }
            xml += "    </extensions>\n"
        }

        let segments: [[GeoPoint]]
        if let segs = route.trackSegments, !segs.isEmpty {
            segments = segs.filter { !$0.isEmpty }
        } else {
            segments = [route.points]
        }

        for seg in segments {
            xml += "    <trkseg>\n"
            for pt in seg {
                xml += String(format: "      <trkpt lat=\"%.6f\" lon=\"%.6f\">", pt.lat, pt.lon)
                if let ele = pt.ele {
                    xml += String(format: "<ele>%.1f</ele>", ele)
                }
                let timeStr = iso.string(from: Date(timeIntervalSince1970: Double(pt.timeMs) / 1000.0))
                xml += "<time>\(timeStr)</time>"
                xml += "</trkpt>\n"
            }
            xml += "    </trkseg>\n"
        }
        xml += "  </trk>\n</gpx>\n"
        return xml
    }

    private func xmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: XMLParserDelegate
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let lower = elementName.lowercased()
        curElement = lower
        if lower == "wpt" {
            inWpt = true
        } else if lower == "trkpt" || lower == "rtept" {
            curLat = attributeDict["lat"].flatMap(Double.init)
            curLon = attributeDict["lon"].flatMap(Double.init)
            curEle = nil
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if curElement == "name" && !inWpt && parsedName.isEmpty {
            parsedName += trimmed
        } else if curElement == "ele" {
            curEle = Double(trimmed)
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let lower = elementName.lowercased()
        if lower == "wpt" {
            inWpt = false
        } else if lower == "trkpt" || lower == "rtept" {
            if let lat = curLat, let lon = curLon {
                parsedPoints.append(GeoPoint(lat: lat, lon: lon, ele: curEle))
            }
            curLat = nil; curLon = nil; curEle = nil
        }
        curElement = ""
    }
}
