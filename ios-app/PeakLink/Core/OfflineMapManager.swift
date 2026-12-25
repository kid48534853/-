import Foundation
import MapKit
import SQLite3

enum MapLayerMode: String, CaseIterable, Identifiable, Codable {
    case rudyVector = "rudy_vector"
    case rudyMap = "rudy_map"
    case standard = "standard"
    case satellite = "satellite"
    case mbtiles = "mbtiles"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .rudyVector: return "向量魯"
        case .rudyMap: return "魯地圖"
        case .standard: return "標準"
        case .satellite: return "衛星"
        case .mbtiles: return "離線圖"
        }
    }
}

struct InstalledMbtilesMap: Identifiable, Equatable {
    var id: String { fileName }
    let fileName: String
    let fileUrl: URL
    let sizeBytes: UInt64

    var sizeLabel: String {
        if sizeBytes < 1024 * 1024 {
            return String(format: "%.1f KB", Double(sizeBytes) / 1024.0)
        }
        return String(format: "%.1f MB", Double(sizeBytes) / 1048576.0)
    }
}

/// 台灣魯地圖 MOI_OSM 圖磚快取層（記憶體 LRU + 磁碟快取 + 限流 URLSession，離線飛航模式也可瀏覽已快取區域）
final class RudyTileOverlay: MKTileOverlay {
    private let cacheDir: URL
    private let memCache = NSCache<NSString, NSData>()
    private let tileSession: URLSession
    var onTileStart: (() -> Void)?
    var onTileEnd: ((Bool) -> Void)?

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        self.cacheDir = caches.appendingPathComponent("rudy_tiles", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        self.memCache.countLimit = 120
        let cfg = URLSessionConfiguration.default
        cfg.httpMaximumConnectionsPerHost = 4
        cfg.timeoutIntervalForRequest = 8.0
        self.tileSession = URLSession(configuration: cfg)
        super.init(urlTemplate: "https://tile.happyman.idv.tw/map/moi_osm/{z}/{x}/{y}.png")
        self.canReplaceMapContent = true
        self.minimumZ = 6
        self.maximumZ = 17 // happyman 魯地圖最高提供 Z17，超過時讓 MKMapView 自動平滑放大不再變黑格
    }

    func clearMemoryCache() {
        memCache.removeAllObjects()
    }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        onTileStart?()
        let key = "\(path.z)/\(path.x)/\(path.y)" as NSString
        if let mem = memCache.object(forKey: key) {
            onTileEnd?(true)
            result(mem as Data, nil)
            return
        }

        let localUrl = cacheDir
            .appendingPathComponent("\(path.z)", isDirectory: true)
            .appendingPathComponent("\(path.x)", isDirectory: true)
            .appendingPathComponent("\(path.y).png")

        if let cached = try? Data(contentsOf: localUrl), !cached.isEmpty {
            memCache.setObject(cached as NSData, forKey: key)
            onTileEnd?(true)
            result(cached, nil)
            return
        }

        let remoteUrl = url(forTilePath: path)
        var req = URLRequest(url: remoteUrl)
        req.timeoutInterval = 8.0
        req.setValue("PeakLink-iOS/1.2", forHTTPHeaderField: "User-Agent")

        tileSession.dataTask(with: req) { [weak self] data, resp, err in
            if let d = data, !d.isEmpty,
               let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                self?.memCache.setObject(d as NSData, forKey: key)
                try? FileManager.default.createDirectory(at: localUrl.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? d.write(to: localUrl, options: .atomic)
                self?.onTileEnd?(false)
                result(d, nil)
            } else {
                self?.onTileEnd?(false)
                result(nil, err)
            }
        }.resume()
    }
}

/// 本機 SQLite .mbtiles 離線圖磚層（100% 飛航模式離線讀取，自動相容 TMS 與 XYZ Y 軸）
final class MbtilesTileOverlay: MKTileOverlay {
    private var db: OpaquePointer?
    private let dbLock = NSLock()
    var onTileStart: (() -> Void)?
    var onTileEnd: ((Bool) -> Void)?

    init?(fileUrl: URL) {
        var handle: OpaquePointer?
        if sqlite3_open_v2(fileUrl.path, &handle, SQLITE_OPEN_READONLY, nil) != SQLITE_OK {
            if let h = handle { sqlite3_close(h) }
            return nil
        }
        self.db = handle
        super.init(urlTemplate: nil)
        self.canReplaceMapContent = true
        self.minimumZ = 4
        self.maximumZ = 18
    }

    deinit {
        if let h = db { sqlite3_close(h) }
    }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        onTileStart?()
        let tmsY = (1 << path.z) - 1 - path.y
        dbLock.lock()
        defer { dbLock.unlock() }
        if let d = queryTile(z: path.z, x: path.x, y: tmsY) ?? queryTile(z: path.z, x: path.x, y: path.y) {
            onTileEnd?(true)
            result(d, nil)
        } else {
            onTileEnd?(false)
            result(nil, NSError(domain: "MbtilesTileOverlay", code: 404))
        }
    }

    private func queryTile(z: Int, x: Int, y: Int) -> Data? {
        guard let handle = db else { return nil }
        let sql = "SELECT tile_data FROM tiles WHERE zoom_level = ? AND tile_column = ? AND tile_row = ? LIMIT 1;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, Int32(z))
        sqlite3_bind_int(stmt, 2, Int32(x))
        sqlite3_bind_int(stmt, 3, Int32(y))
        if sqlite3_step(stmt) == SQLITE_ROW, let blob = sqlite3_column_blob(stmt, 0) {
            let count = Int(sqlite3_column_bytes(stmt, 0))
            if count > 0 {
                return Data(bytes: blob, count: count)
            }
        }
        return nil
    }
}

final class OfflineMapManager: ObservableObject {
    @Published var layerMode: MapLayerMode = .rudyMap
    @Published var installedMaps: [InstalledMbtilesMap] = []
    @Published var activeMbtilesName: String?
    @Published var cacheSizeLabel: String = "0 MB"
    @Published var isPreloading: Bool = false
    @Published var preloadProgressText: String = ""
    var onDownloadEvent: ((String, String, Int64, Int64, String, String) -> Void)?

    private let mapsDir: URL
    private let rudyCacheDir: URL
    private let layerKey = "peaklink_map_layer_mode"
    private let activeMbtilesKey = "peaklink_active_mbtiles"
    private var preloadTask: Task<Void, Never>?

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        self.mapsDir = docs.appendingPathComponent("offline_maps", isDirectory: true)
        self.rudyCacheDir = caches.appendingPathComponent("rudy_tiles", isDirectory: true)
        try? FileManager.default.createDirectory(at: mapsDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: rudyCacheDir, withIntermediateDirectories: true)

        if let raw = UserDefaults.standard.string(forKey: layerKey),
           let mode = MapLayerMode(rawValue: raw) {
            layerMode = mode
        }
        activeMbtilesName = UserDefaults.standard.string(forKey: activeMbtilesKey)
        refreshInstalledMaps()
        refreshCacheSize()
    }

    func setLayerMode(_ mode: MapLayerMode) {
        layerMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: layerKey)
    }

    func cycleLayerMode() {
        let modes: [MapLayerMode] = installedMaps.isEmpty
            ? [.rudyVector, .rudyMap, .standard, .satellite]
            : [.rudyVector, .rudyMap, .standard, .satellite, .mbtiles]
        if let idx = modes.firstIndex(of: layerMode) {
            setLayerMode(modes[(idx + 1) % modes.count])
        } else {
            setLayerMode(.rudyVector)
        }
    }

    func refreshInstalledMaps() {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: mapsDir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        installedMaps = files
            .filter { $0.pathExtension.lowercased() == "mbtiles" }
            .map { url in
                let sz = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                return InstalledMbtilesMap(fileName: url.lastPathComponent, fileUrl: url, sizeBytes: UInt64(max(0, sz)))
            }
            .sorted { $0.fileName < $1.fileName }
        if let act = activeMbtilesName, !installedMaps.contains(where: { $0.fileName == act }) {
            activeMbtilesName = installedMaps.first?.fileName
        } else if activeMbtilesName == nil {
            activeMbtilesName = installedMaps.first?.fileName
        }
    }

    func importMbtiles(from sourceUrl: URL) -> Bool {
        let accessed = sourceUrl.startAccessingSecurityScopedResource()
        defer { if accessed { sourceUrl.stopAccessingSecurityScopedResource() } }
        let dest = mapsDir.appendingPathComponent(sourceUrl.lastPathComponent)
        do {
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: sourceUrl, to: dest)
            refreshInstalledMaps()
            activeMbtilesName = dest.lastPathComponent
            UserDefaults.standard.set(activeMbtilesName, forKey: activeMbtilesKey)
            setLayerMode(.mbtiles)
            return true
        } catch {
            return false
        }
    }

    func activateMbtiles(_ name: String) {
        activeMbtilesName = name
        UserDefaults.standard.set(name, forKey: activeMbtilesKey)
        setLayerMode(.mbtiles)
    }

    func deleteMbtiles(_ map: InstalledMbtilesMap) {
        try? FileManager.default.removeItem(at: map.fileUrl)
        refreshInstalledMaps()
        if installedMaps.isEmpty && layerMode == .mbtiles {
            setLayerMode(.rudyMap)
        }
    }

    func activeMbtilesUrl() -> URL? {
        guard let name = activeMbtilesName else { return nil }
        return installedMaps.first(where: { $0.fileName == name })?.fileUrl
    }

    func refreshCacheSize() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            let total = Self.directorySize(url: self.rudyCacheDir)
            let label = total < 1024 * 1024
                ? String(format: "%.1f KB", Double(total) / 1024.0)
                : String(format: "%.1f MB", Double(total) / 1048576.0)
            DispatchQueue.main.async { self.cacheSizeLabel = label }
        }
    }

    func clearRudyCache() {
        try? FileManager.default.removeItem(at: rudyCacheDir)
        try? FileManager.default.createDirectory(at: rudyCacheDir, withIntermediateDirectories: true)
        refreshCacheSize()
    }

    func cancelPreload() {
        preloadTask?.cancel()
        preloadTask = nil
        isPreloading = false
        preloadProgressText = "已取消預載"
        onDownloadEvent?("cancelled", "rudy_tiles_preload", 0, 0, "", "user_cancelled")
    }

    func preloadRudyTiles(region: MKCoordinateRegion, minZoom: Int = 12, maxZoom: Int = 15) {
        preloadTask?.cancel()
        isPreloading = true
        preloadProgressText = "正在計算圖磚清單..."
        onDownloadEvent?("start", "rudy_tiles_preload", 0, 0, "", "z\(minZoom)-z\(maxZoom)")

        let minLat = region.center.latitude - region.span.latitudeDelta / 2.0
        let maxLat = region.center.latitude + region.span.latitudeDelta / 2.0
        let minLon = region.center.longitude - region.span.longitudeDelta / 2.0
        let maxLon = region.center.longitude + region.span.longitudeDelta / 2.0

        preloadTask = Task {
            var coords: [(Int, Int, Int)] = []
            for z in minZoom...maxZoom {
                let x1 = Self.lonToTileX(minLon, zoom: z)
                let x2 = Self.lonToTileX(maxLon, zoom: z)
                let y1 = Self.latToTileY(maxLat, zoom: z)
                let y2 = Self.latToTileY(minLat, zoom: z)
                for x in min(x1, x2)...max(x1, x2) {
                    for y in min(y1, y2)...max(y1, y2) {
                        coords.append((z, x, y))
                        if coords.count >= 400 { break }
                    }
                    if coords.count >= 400 { break }
                }
                if coords.count >= 400 { break }
            }

            let total = coords.count
            var done = 0
            for (z, x, y) in coords {
                if Task.isCancelled { break }
                let localUrl = rudyCacheDir
                    .appendingPathComponent("\(z)", isDirectory: true)
                    .appendingPathComponent("\(x)", isDirectory: true)
                    .appendingPathComponent("\(y).png")
                if !FileManager.default.fileExists(atPath: localUrl.path),
                   let url = URL(string: "https://tile.happyman.idv.tw/map/moi_osm/\(z)/\(x)/\(y).png") {
                    var req = URLRequest(url: url)
                    req.timeoutInterval = 8.0
                    req.setValue("PeakLink-iOS/1.0", forHTTPHeaderField: "User-Agent")
                    if let (data, resp) = try? await URLSession.shared.data(for: req),
                       let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                       !data.isEmpty {
                        try? FileManager.default.createDirectory(at: localUrl.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try? data.write(to: localUrl, options: .atomic)
                    }
                }
                done += 1
                if done % 10 == 0 || done == total {
                    let doneCount = done
                    await MainActor.run {
                        self.preloadProgressText = "預載進度：\(doneCount) / \(total) 張"
                    }
                }
            }

            let finalCount = done
            self.onDownloadEvent?(Task.isCancelled ? "cancelled" : "completed", "rudy_tiles_preload", Int64(finalCount), Int64(total), "", "tile_cap=400")
            await MainActor.run {
                self.isPreloading = false
                if !Task.isCancelled {
                    self.preloadProgressText = "完成預載 \(finalCount) 張魯地圖圖磚"
                }
                self.refreshCacheSize()
            }
        }
    }

    private static func lonToTileX(_ lon: Double, zoom: Int) -> Int {
        Int(floor((lon + 180.0) / 360.0 * pow(2.0, Double(zoom))))
    }

    private static func latToTileY(_ lat: Double, zoom: Int) -> Int {
        let clamped = max(-85.0511, min(85.0511, lat))
        let rad = clamped * .pi / 180.0
        return Int(floor((1.0 - log(tan(rad) + 1.0 / cos(rad)) / .pi) / 2.0 * pow(2.0, Double(zoom))))
    }

    private static func directorySize(url: URL) -> UInt64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: UInt64 = 0
        for case let fileUrl as URL in enumerator {
            if let sz = try? fileUrl.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += UInt64(max(0, sz))
            }
        }
        return total
    }
}
