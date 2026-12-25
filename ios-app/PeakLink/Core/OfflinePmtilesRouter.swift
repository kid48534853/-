import Foundation

/**
 * 100% 飛航模式離線自動吸附山徑路由引擎：
 * - 直接從本機 MOI_OSM_Taiwan_TOPO_Rudy.pmtiles 的 Zoom 14 向量圖磚解碼 MVT v2 Protobuf
 * - 取出 transportation / hiking_route 所有真實 OSM 山徑、步道、林道與道路折線
 * - 頂點量子化自動接通跨圖磚交會點，依 PlannerProfile（登山步道 / 越野跑 / 道路步行）套用權重
 * - 起訖點自動吸附 150m 內最近路網節點，並執行 A* 最短路徑搜尋＋DEM 補齊沿線高程
 */
final class OfflinePmtilesRouter {
    private let demEngine: DemElevationEngine
    private var reader: PmTilesReader?

    init(demEngine: DemElevationEngine) {
        self.demEngine = demEngine
    }

    func attachReader(_ reader: PmTilesReader?) {
        self.reader = reader
    }

    var isAvailable: Bool { reader != nil }

    enum RoutingError: LocalizedError {
        case noPmtiles
        case tooFarFromNetwork(String)
        case noPathFound

        var errorDescription: String? {
            switch self {
            case .noPmtiles: return "尚未下載離線向量魯地圖 (.pmtiles)"
            case .tooFarFromNetwork(let msg): return msg
            case .noPathFound: return "離線路網內無法連通此兩點（可能跨越高山地形或無連接山徑）"
            }
        }
    }

    private struct NodeKey: Hashable {
        let qLat: Int
        let qLon: Int
        init(lat: Double, lon: Double) {
            // 約 1.1m 量子化網格，讓相鄰路段與跨圖磚邊界精準接通
            self.qLat = Int((lat * 100_000.0).rounded())
            self.qLon = Int((lon * 100_000.0).rounded())
        }
        var lat: Double { Double(qLat) / 100_000.0 }
        var lon: Double { Double(qLon) / 100_000.0 }
    }

    private struct Edge {
        let to: Int
        let distM: Double
        let cost: Double
    }

    func route(from: GeoPoint, to: GeoPoint, profile: PlannerProfile) -> Result<[GeoPoint], RoutingError> {
        guard let reader = reader else { return .failure(.noPmtiles) }

        let zoom = 14
        let padDeg = 0.014 // 約 1.5 km 緩衝
        let minLat = min(from.lat, to.lat) - padDeg
        let maxLat = max(from.lat, to.lat) + padDeg
        let minLon = min(from.lon, to.lon) - padDeg
        let maxLon = max(from.lon, to.lon) + padDeg

        let x1 = Self.lonToTileX(minLon, z: zoom)
        let x2 = Self.lonToTileX(maxLon, z: zoom)
        let y1 = Self.latToTileY(maxLat, z: zoom)
        let y2 = Self.latToTileY(minLat, z: zoom)

        // 限制單次搜尋最多 16 張 Z14 圖磚，避免超長距離耗盡記憶體
        let tileCount = (abs(x2 - x1) + 1) * (abs(y2 - y1) + 1)
        guard tileCount <= 16 else {
            return .failure(.tooFarFromNetwork("兩點距離過遠，請先在中間新增途經點"))
        }

        var nodeIndex: [NodeKey: Int] = [:]
        var nodes: [NodeKey] = []
        var adj: [[Edge]] = []

        func getNodeId(_ k: NodeKey) -> Int {
            if let id = nodeIndex[k] { return id }
            let id = nodes.count
            nodeIndex[k] = id
            nodes.append(k)
            adj.append([])
            return id
        }

        for x in min(x1, x2)...max(x1, x2) {
            for y in min(y1, y2)...max(y1, y2) {
                guard let mvt = reader.readDecompressedMvt(z: zoom, x: x, y: y) else { continue }
                let lines = Self.extractRoadLines(mvtData: mvt, z: zoom, x: x, y: y)
                for line in lines {
                    guard let mult = Self.costMultiplier(props: line.props, profile: profile) else { continue }
                    guard line.coords.count >= 2 else { continue }
                    for i in 1..<line.coords.count {
                        let a = line.coords[i - 1]
                        let b = line.coords[i]
                        let ka = NodeKey(lat: a.0, lon: a.1)
                        let kb = NodeKey(lat: b.0, lon: b.1)
                        if ka == kb { continue }
                        let ida = getNodeId(ka)
                        let idb = getNodeId(kb)
                        let dist = Self.haversineM(ka.lat, ka.lon, kb.lat, kb.lon)
                        let cost = dist * mult
                        adj[ida].append(Edge(to: idb, distM: dist, cost: cost))
                        adj[idb].append(Edge(to: ida, distM: dist, cost: cost))
                    }
                }
            }
        }

        guard !nodes.isEmpty else {
            return .failure(.tooFarFromNetwork("此區域無離線向量路網資料"))
        }

        guard let startSnap = findNearestNode(target: from, nodes: nodes, maxMeters: 150.0) else {
            return .failure(.tooFarFromNetwork("起點 150 公尺內無可通行山徑或道路"))
        }
        guard let goalSnap = findNearestNode(target: to, nodes: nodes, maxMeters: 150.0) else {
            return .failure(.tooFarFromNetwork("終點 150 公尺內無可通行山徑或道路"))
        }

        if startSnap == goalSnap {
            let n = nodes[startSnap]
            return .success([GeoPoint(lat: n.lat, lon: n.lon, ele: demEngine.elevation(lat: n.lat, lon: n.lon))])
        }

        // A* 最短路徑搜尋
        let goalNode = nodes[goalSnap]
        var gScore = [Double](repeating: Double.greatestFiniteMagnitude, count: nodes.count)
        var cameFrom = [Int](repeating: -1, count: nodes.count)
        var closed = [Bool](repeating: false, count: nodes.count)
        var heap = MinHeap()

        gScore[startSnap] = 0
        heap.push(id: startSnap, f: Self.haversineM(nodes[startSnap].lat, nodes[startSnap].lon, goalNode.lat, goalNode.lon) * 0.8)

        var found = false
        while let cur = heap.pop() {
            if cur.id == goalSnap {
                found = true
                break
            }
            if closed[cur.id] { continue }
            closed[cur.id] = true

            for e in adj[cur.id] {
                if closed[e.to] { continue }
                let tentative = gScore[cur.id] + e.cost
                if tentative < gScore[e.to] {
                    gScore[e.to] = tentative
                    cameFrom[e.to] = cur.id
                    let h = Self.haversineM(nodes[e.to].lat, nodes[e.to].lon, goalNode.lat, goalNode.lon) * 0.8
                    heap.push(id: e.to, f: tentative + h)
                }
            }
        }

        guard found else { return .failure(.noPathFound) }

        var path: [GeoPoint] = []
        var cur = goalSnap
        while cur != -1 {
            let n = nodes[cur]
            path.append(GeoPoint(lat: n.lat, lon: n.lon, ele: demEngine.elevation(lat: n.lat, lon: n.lon)))
            cur = cameFrom[cur]
        }
        path.reverse()
        return .success(path)
    }

    private func findNearestNode(target: GeoPoint, nodes: [NodeKey], maxMeters: Double) -> Int? {
        var bestId: Int?
        var bestDist = maxMeters
        for i in nodes.indices {
            let n = nodes[i]
            let d = Self.haversineM(target.lat, target.lon, n.lat, n.lon)
            if d < bestDist {
                bestDist = d
                bestId = i
            }
        }
        return bestId
    }

    private static func costMultiplier(props: [String: String], profile: PlannerProfile) -> Double? {
        let cls = (props["class"] ?? "").lowercased()
        let access = (props["access"] ?? "").lowercased()
        let foot = (props["foot"] ?? "").lowercased()
        let sac = (props["sac_scale"] ?? "").lowercased()

        if access == "private" || access == "no" || foot == "no" { return nil }
        if cls == "motorway" || cls == "trunk" || cls == "rail" || cls == "ferry" { return nil }

        switch profile {
        case .hiking:
            switch cls {
            case "path", "footway", "steps", "bridleway": return sac.contains("alpine") ? 1.5 : 1.0
            case "track": return 1.1
            case "unclassified", "service", "minor", "residential": return 1.6
            case "tertiary", "secondary", "primary": return 2.1
            default: return 1.3
            }
        case .trailRun:
            switch cls {
            case "track": return 1.0
            case "path", "footway", "steps":
                if sac.contains("demanding") || sac.contains("alpine") { return 1.8 }
                return 1.05
            case "unclassified", "service", "minor", "residential": return 1.5
            default: return 1.9
            }
        case .walking:
            switch cls {
            case "footway", "residential", "minor", "unclassified", "service": return 1.0
            case "tertiary", "secondary", "primary": return 1.3
            case "track": return 1.5
            case "path", "steps": return 1.8
            default: return 1.4
            }
        case .straightLine:
            return nil
        }
    }

    // MARK: 輕量純 Swift MVT v2 Protobuf 解碼器
    private struct RawRoadLine {
        let coords: [(Double, Double)]
        let props: [String: String]
    }

    private static func extractRoadLines(mvtData: Data, z: Int, x: Int, y: Int) -> [RawRoadLine] {
        var out: [RawRoadLine] = []
        var idx = 0
        while idx < mvtData.count {
            guard let tag = readVarint(mvtData, &idx) else { break }
            let field = tag >> 3
            let wire = tag & 7
            if field == 3 && wire == 2 {
                guard let len = readVarint(mvtData, &idx), idx + Int(len) <= mvtData.count else { break }
                let sub = mvtData.subdata(in: idx..<(idx + Int(len)))
                idx += Int(len)
                out.append(contentsOf: decodeLayer(sub, z: z, x: x, y: y))
            } else {
                skipField(mvtData, &idx, wire: wire)
            }
        }
        return out
    }

    private static func decodeLayer(_ data: Data, z: Int, x: Int, y: Int) -> [RawRoadLine] {
        var name = ""
        var extent: Double = 4096.0
        var keys: [String] = []
        var values: [String] = []
        var featuresData: [Data] = []

        var idx = 0
        while idx < data.count {
            guard let tag = readVarint(data, &idx) else { break }
            let field = tag >> 3
            let wire = tag & 7
            if field == 1 && wire == 2 {
                guard let s = readString(data, &idx) else { break }
                name = s
            } else if field == 2 && wire == 2 {
                guard let len = readVarint(data, &idx), idx + Int(len) <= data.count else { break }
                featuresData.append(data.subdata(in: idx..<(idx + Int(len))))
                idx += Int(len)
            } else if field == 3 && wire == 2 {
                guard let s = readString(data, &idx) else { break }
                keys.append(s)
            } else if field == 4 && wire == 2 {
                guard let len = readVarint(data, &idx), idx + Int(len) <= data.count else { break }
                values.append(decodeValue(data.subdata(in: idx..<(idx + Int(len)))))
                idx += Int(len)
            } else if field == 5 && wire == 0 {
                if let v = readVarint(data, &idx) { extent = Double(v) }
            } else {
                skipField(data, &idx, wire: wire)
            }
        }

        guard name == "transportation" || name == "hiking_route" else { return [] }

        var lines: [RawRoadLine] = []
        for fData in featuresData {
            var geomType: UInt64 = 0
            var tags: [Int] = []
            var geom: [UInt32] = []
            var fIdx = 0
            while fIdx < fData.count {
                guard let tag = readVarint(fData, &fIdx) else { break }
                let field = tag >> 3
                let wire = tag & 7
                if field == 2 && wire == 2 {
                    guard let len = readVarint(fData, &fIdx) else { break }
                    let end = min(fData.count, fIdx + Int(len))
                    while fIdx < end {
                        if let tv = readVarint(fData, &fIdx) { tags.append(Int(tv)) }
                    }
                } else if field == 3 && wire == 0 {
                    geomType = readVarint(fData, &fIdx) ?? 0
                } else if field == 4 && wire == 2 {
                    guard let len = readVarint(fData, &fIdx) else { break }
                    let end = min(fData.count, fIdx + Int(len))
                    while fIdx < end {
                        if let gv = readVarint(fData, &fIdx) { geom.append(UInt32(gv)) }
                    }
                } else {
                    skipField(fData, &fIdx, wire: wire)
                }
            }
            guard geomType == 2 else { continue } // LineString only

            var props: [String: String] = [:]
            var ti = 0
            while ti + 1 < tags.count {
                let ki = tags[ti]; let vi = tags[ti + 1]
                if ki < keys.count && vi < values.count { props[keys[ki]] = values[vi] }
                ti += 2
            }
            if name == "hiking_route" && props["class"] == nil {
                props["class"] = "path"
            }

            let polylines = decodeLineGeoms(geom, z: z, x: x, y: y, extent: extent)
            for pl in polylines where pl.count >= 2 {
                lines.append(RawRoadLine(coords: pl, props: props))
            }
        }
        return lines
    }

    private static func decodeLineGeoms(_ geom: [UInt32], z: Int, x: Int, y: Int, extent: Double) -> [[(Double, Double)]] {
        var result: [[(Double, Double)]] = []
        var cur: [(Double, Double)] = []
        var px: Int64 = 0
        var py: Int64 = 0
        var i = 0
        let n = pow(2.0, Double(z))

        while i < geom.count {
            let cmdInt = geom[i]; i += 1
            let cmd = cmdInt & 0x07
            let count = Int(cmdInt >> 3)
            if cmd == 1 { // MoveTo
                if !cur.isEmpty { result.append(cur); cur = [] }
                for _ in 0..<count {
                    guard i + 1 < geom.count else { break }
                    px += zigZag(geom[i]); py += zigZag(geom[i + 1]); i += 2
                    cur.append(tilePixelToLatLon(px: Double(px), py: Double(py), z: n, x: x, y: y, extent: extent))
                }
            } else if cmd == 2 { // LineTo
                for _ in 0..<count {
                    guard i + 1 < geom.count else { break }
                    px += zigZag(geom[i]); py += zigZag(geom[i + 1]); i += 2
                    cur.append(tilePixelToLatLon(px: Double(px), py: Double(py), z: n, x: x, y: y, extent: extent))
                }
            } else {
                break
            }
        }
        if !cur.isEmpty { result.append(cur) }
        return result
    }

    private static func tilePixelToLatLon(px: Double, py: Double, z: Double, x: Int, y: Int, extent: Double) -> (Double, Double) {
        let lon = (Double(x) + px / extent) / z * 360.0 - 180.0
        let latRad = atan(sinh(.pi * (1.0 - 2.0 * (Double(y) + py / extent) / z)))
        let lat = latRad * 180.0 / .pi
        return (lat, lon)
    }

    private static func zigZag(_ v: UInt32) -> Int64 {
        Int64(v >> 1) ^ -Int64(v & 1)
    }

    private static func decodeValue(_ data: Data) -> String {
        var idx = 0
        guard let tag = readVarint(data, &idx) else { return "" }
        let field = tag >> 3
        let wire = tag & 7
        if field == 1 && wire == 2 {
            return readString(data, &idx) ?? ""
        }
        return ""
    }

    private static func readString(_ data: Data, _ idx: inout Int) -> String? {
        guard let len = readVarint(data, &idx), idx + Int(len) <= data.count else { return nil }
        let s = String(data: data.subdata(in: idx..<(idx + Int(len))), encoding: .utf8) ?? ""
        idx += Int(len)
        return s
    }

    private static func readVarint(_ data: Data, _ idx: inout Int) -> UInt64? {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while idx < data.count && shift < 64 {
            let b = data[idx]; idx += 1
            result |= UInt64(b & 0x7F) << shift
            if (b & 0x80) == 0 { return result }
            shift += 7
        }
        return nil
    }

    private static func skipField(_ data: Data, _ idx: inout Int, wire: UInt64) {
        switch wire {
        case 0: _ = readVarint(data, &idx)
        case 1: idx = min(data.count, idx + 8)
        case 2:
            if let len = readVarint(data, &idx) { idx = min(data.count, idx + Int(len)) }
        case 5: idx = min(data.count, idx + 4)
        default: idx = data.count
        }
    }

    private static func lonToTileX(_ lon: Double, z: Int) -> Int {
        Int(floor((lon + 180.0) / 360.0 * pow(2.0, Double(z))))
    }

    private static func latToTileY(_ lat: Double, z: Int) -> Int {
        let clamped = max(-85.0511, min(85.0511, lat))
        let rad = clamped * .pi / 180.0
        return Int(floor((1.0 - log(tan(rad) + 1.0 / cos(rad)) / .pi) / 2.0 * pow(2.0, Double(z))))
    }

    private static func haversineM(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let r = 6_371_000.0
        let dLat = (lat2 - lat1) * .pi / 180.0
        let dLon = (lon2 - lon1) * .pi / 180.0
        let a = sin(dLat / 2) * sin(dLat / 2) + cos(lat1 * .pi / 180.0) * cos(lat2 * .pi / 180.0) * sin(dLon / 2) * sin(dLon / 2)
        return r * 2.0 * atan2(sqrt(a), sqrt(max(0.0, 1.0 - a)))
    }

    private struct HeapItem { let id: Int; let f: Double }
    private struct MinHeap {
        private var arr: [HeapItem] = []
        mutating func push(id: Int, f: Double) {
            arr.append(HeapItem(id: id, f: f))
            var i = arr.count - 1
            while i > 0 {
                let p = (i - 1) >> 1
                if arr[i].f < arr[p].f { arr.swapAt(i, p); i = p } else { break }
            }
        }
        mutating func pop() -> HeapItem? {
            guard !arr.isEmpty else { return nil }
            let top = arr[0]
            let last = arr.removeLast()
            if !arr.isEmpty {
                arr[0] = last
                var i = 0
                while true {
                    let l = 2 * i + 1; let r = l + 1; var smallest = i
                    if l < arr.count && arr[l].f < arr[smallest].f { smallest = l }
                    if r < arr.count && arr[r].f < arr[smallest].f { smallest = r }
                    if smallest != i { arr.swapAt(i, smallest); i = smallest } else { break }
                }
            }
            return top
        }
    }
}
