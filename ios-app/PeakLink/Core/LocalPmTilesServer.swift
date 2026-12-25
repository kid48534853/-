import Foundation
import Network

/**
 * 僅綁定 127.0.0.1 的輕量本機回環向量圖磚伺服器：
 * - GET /tiles/{z}/{x}/{y}.pbf -> 直接從本機 MOI_OSM_Taiwan_TOPO_Rudy.pmtiles 讀取並回傳 gzipped MVT
 * - GET /style-dark.json / /style-light.json -> 內建 MOI_OSM 台灣百岳深色／淺色向量 Style JSON（零外部依賴，100% 離線可用）
 */
final class LocalPmTilesServer: ObservableObject {
    @Published var isRunning: Bool = false
    @Published var port: UInt16 = 0
    @Published var reader: PmTilesReader?

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.peaklink.pmtiles.server", qos: .userInitiated)

    var darkStyleUrl: URL? {
        guard isRunning && port > 0 else { return nil }
        return URL(string: "http://127.0.0.1:\(port)/style-dark.json")
    }

    var lightStyleUrl: URL? {
        guard isRunning && port > 0 else { return nil }
        return URL(string: "http://127.0.0.1:\(port)/style-light.json")
    }

    func start(pmTilesUrl: URL) {
        stop()
        guard let newReader = PmTilesReader(fileUrl: pmTilesUrl) else {
            return
        }
        self.reader = newReader

        do {
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
            let nw = try NWListener(using: params)
            nw.stateUpdateHandler = { [weak self] state in
                guard let self = self else { return }
                if case .ready = state, let p = nw.port?.rawValue {
                    DispatchQueue.main.async {
                        self.port = p
                        self.isRunning = true
                    }
                }
            }
            nw.newConnectionHandler = { [weak self] conn in
                self?.handleConnection(conn)
            }
            nw.start(queue: queue)
            self.listener = nw
        } catch {
            self.isRunning = false
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        DispatchQueue.main.async {
            self.isRunning = false
            self.port = 0
        }
    }

    private func handleConnection(_ conn: NWConnection) {
        conn.start(queue: queue)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, _, err in
            guard let self = self, let reqData = data, err == nil,
                  let reqStr = String(data: reqData, encoding: .utf8),
                  let firstLine = reqStr.split(separator: "\r\n").first else {
                conn.cancel()
                return
            }
            let parts = firstLine.split(separator: " ")
            guard parts.count >= 2 else {
                self.sendResponse(conn, status: "400 Bad Request", contentType: "text/plain", body: Data())
                return
            }
            let path = String(parts[1]).split(separator: "?").first.map(String.init) ?? ""

            if path == "/style-dark.json" {
                let json = Self.buildStyleJson(port: self.port, dark: true)
                self.sendResponse(conn, status: "200 OK", contentType: "application/json; charset=utf-8", body: json.data(using: .utf8) ?? Data())
            } else if path == "/style-light.json" {
                let json = Self.buildStyleJson(port: self.port, dark: false)
                self.sendResponse(conn, status: "200 OK", contentType: "application/json; charset=utf-8", body: json.data(using: .utf8) ?? Data())
            } else if path.hasPrefix("/tiles/") && path.hasSuffix(".pbf") {
                let trimmed = path.replacingOccurrences(of: "/tiles/", with: "").replacingOccurrences(of: ".pbf", with: "")
                let comps = trimmed.split(separator: "/").compactMap { Int($0) }
                guard comps.count == 3,
                      let tile = self.reader?.readTileRaw(z: comps[0], x: comps[1], y: comps[2]) else {
                    self.sendResponse(conn, status: "204 No Content", contentType: "application/x-protobuf", body: Data())
                    return
                }
                self.sendResponse(
                    conn,
                    status: "200 OK",
                    contentType: "application/x-protobuf",
                    body: tile.data,
                    extraHeaders: tile.isGzip ? "Content-Encoding: gzip\r\n" : ""
                )
            } else {
                self.sendResponse(conn, status: "404 Not Found", contentType: "text/plain", body: Data())
            }
        }
    }

    private func sendResponse(_ conn: NWConnection, status: String, contentType: String, body: Data, extraHeaders: String = "") {
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\n\(extraHeaders)Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var payload = header.data(using: .utf8) ?? Data()
        payload.append(body)
        conn.send(content: payload, completion: .contentProcessed { _ in
            conn.cancel()
        })
    }

    /// 對應 MOI_OSM_Taiwan_TOPO_Rudy.pmtiles 實際向量圖層的離線 MOI_OSM 風格（深色護眼 / 淺色山岳）
    static func buildStyleJson(port: UInt16, dark: Bool) -> String {
        let bg = dark ? "#0B0F19" : "#F1F5EC"
        let forest = dark ? "#12211C" : "#D9E8CB"
        let water = dark ? "#0D2B45" : "#8CC4E8"
        let waterway = dark ? "#1E6091" : "#4A9FD8"
        let contourMinor = dark ? "#2C3A34" : "#C9A87C"
        let contourMajor = dark ? "#4B6358" : "#A67C4E"
        let roadMajor = dark ? "#64748B" : "#E5C17B"
        let roadMinor = dark ? "#475569" : "#FFFFFF"
        let trackColor = dark ? "#D97706" : "#9A5B25"
        let pathColor = dark ? "#F59E0B" : "#C0392B"
        let hikingRoute = dark ? "#22C55E" : "#E11D48"
        let buildingColor = dark ? "#1E293B" : "#D4D8D0"
        let boundaryColor = dark ? "#6366F1" : "#7C3AED"

        return """
        {
          "version": 8,
          "name": "PeakLink MOI_OSM Taiwan TOPO",
          "sources": {
            "rudy": {
              "type": "vector",
              "tiles": ["http://127.0.0.1:\(port)/tiles/{z}/{x}/{y}.pbf"],
              "minzoom": 4,
              "maxzoom": 14
            }
          },
          "layers": [
            { "id": "bg", "type": "background", "paint": { "background-color": "\(bg)" } },
            { "id": "landcover", "type": "fill", "source": "rudy", "source-layer": "landcover",
              "paint": { "fill-color": "\(forest)", "fill-opacity": 0.72 } },
            { "id": "water", "type": "fill", "source": "rudy", "source-layer": "water",
              "paint": { "fill-color": "\(water)" } },
            { "id": "waterway", "type": "line", "source": "rudy", "source-layer": "waterway",
              "paint": { "line-color": "\(waterway)", "line-width": 1.2 } },
            { "id": "contour-minor", "type": "line", "source": "rudy", "source-layer": "contour",
              "minzoom": 12,
              "filter": ["!=", ["get", "interval"], 50],
              "paint": { "line-color": "\(contourMinor)", "line-width": 0.5, "line-opacity": 0.65 } },
            { "id": "contour-major", "type": "line", "source": "rudy", "source-layer": "contour",
              "minzoom": 10,
              "paint": { "line-color": "\(contourMajor)", "line-width": 1.0, "line-opacity": 0.85 } },
            { "id": "boundary", "type": "line", "source": "rudy", "source-layer": "boundary",
              "paint": { "line-color": "\(boundaryColor)", "line-width": 1.0, "line-dasharray": [4, 2], "line-opacity": 0.5 } },
            { "id": "building", "type": "fill", "source": "rudy", "source-layer": "building",
              "minzoom": 13,
              "paint": { "fill-color": "\(buildingColor)", "fill-opacity": 0.85 } },
            { "id": "roads-minor", "type": "line", "source": "rudy", "source-layer": "transportation",
              "minzoom": 11,
              "filter": ["in", ["get", "class"], ["literal", ["minor", "service", "unclassified", "residential"]]],
              "paint": { "line-color": "\(roadMinor)", "line-width": 1.4 } },
            { "id": "roads-major", "type": "line", "source": "rudy", "source-layer": "transportation",
              "filter": ["in", ["get", "class"], ["literal", ["motorway", "trunk", "primary", "secondary", "tertiary"]]],
              "paint": { "line-color": "\(roadMajor)", "line-width": 2.4 } },
            { "id": "tracks", "type": "line", "source": "rudy", "source-layer": "transportation",
              "minzoom": 11,
              "filter": ["==", ["get", "class"], "track"],
              "paint": { "line-color": "\(trackColor)", "line-width": 1.9, "line-dasharray": [3, 1.5] } },
            { "id": "paths-trails", "type": "line", "source": "rudy", "source-layer": "transportation",
              "minzoom": 11,
              "filter": ["in", ["get", "class"], ["literal", ["path", "footway", "steps", "bridleway"]]],
              "paint": { "line-color": "\(pathColor)", "line-width": 1.8, "line-dasharray": [2, 1.2] } },
            { "id": "hiking-routes", "type": "line", "source": "rudy", "source-layer": "hiking_route",
              "minzoom": 9,
              "paint": { "line-color": "\(hikingRoute)", "line-width": 2.2, "line-opacity": 0.85 } }
          ]
        }
        """
    }
}
