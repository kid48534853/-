import Foundation
import QuartzCore

enum MapCameraMode: String {
    case freeBrowse = "free_browse"
    case following = "following"
    case manualPanPauseFollow = "manual_pan_pause_follow"
    case recentering = "recentering"
}

/**
 * 第 0 階段：地圖手勢、跟隨狀態機、圖磚佇列、FPS 與下載診斷記錄器
 * - 所有圖磚事件皆以 NSLock 保護，支援背景執行緒併發回報
 * - 輸出至 Documents/peaklink_map_diag.csv（上限 5 MB），不記錄任何帳號或 Token
 */
final class MapDiagnosticsMonitor: ObservableObject {
    static let header = "time,kind,mode,gesture,center_lat,center_lon,zoom,heading,animating,loc_lat,loc_lon,loc_source,loc_acc,tile_req,tile_inflight,cache_hit,cache_miss,fps_avg,fps_min,main_hitch_ms,dl_stage,dl_file,dl_bytes,dl_total,error_code,detail\n"
    private let maxBytes: UInt64 = 5 * 1024 * 1024
    private let ioQueue = DispatchQueue(label: "com.peaklink.mapdiag.io", qos: .utility)
    private let lock = NSLock()
    private let iso = ISO8601DateFormatter()

    @Published var currentFpsAvg: Double = 60.0
    @Published var currentFpsMin: Double = 60.0
    @Published var maxMainThreadHitchMs: Double = 0.0
    @Published var tileRequestsCount: Int = 0
    @Published var tileInFlightCount: Int = 0
    @Published var tileCacheHits: Int = 0
    @Published var tileCacheMisses: Int = 0

    private var rawTileReq = 0
    private var rawTileInFlight = 0
    private var rawCacheHits = 0
    private var rawCacheMisses = 0

    private var displayLink: CADisplayLink?
    private var lastFrameTs: CFTimeInterval = 0
    private var fpsSamples: [Double] = []
    private var windowMinFps: Double = 60.0
    private var windowMaxHitchMs: Double = 0.0
    private var lastUiSyncTs: CFTimeInterval = 0

    let fileUrl: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("peaklink_map_diag.csv")
    }()

    init() {
        ensureHeader()
    }

    func startDisplayLink() {
        guard displayLink == nil else { return }
        let dl = CADisplayLink(target: self, selector: #selector(onFrame(_:)))
        dl.add(to: .main, forMode: .common)
        displayLink = dl
    }

    func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func onFrame(_ link: CADisplayLink) {
        let ts = link.timestamp
        if lastFrameTs > 0 {
            let dt = ts - lastFrameTs
            if dt > 0.001 && dt < 5.0 {
                let fps = min(120.0, 1.0 / dt)
                let hitchMs = max(0.0, (dt - (1.0 / 60.0)) * 1000.0)
                fpsSamples.append(fps)
                if fpsSamples.count > 60 { fpsSamples.removeFirst() }
                if fps < windowMinFps { windowMinFps = fps }
                if hitchMs > windowMaxHitchMs { windowMaxHitchMs = hitchMs }
            }
        }
        lastFrameTs = ts

        if ts - lastUiSyncTs >= 1.0 {
            lastUiSyncTs = ts
            let avg = fpsSamples.isEmpty ? 60.0 : fpsSamples.reduce(0, +) / Double(fpsSamples.count)
            currentFpsAvg = avg
            currentFpsMin = windowMinFps
            maxMainThreadHitchMs = windowMaxHitchMs
            lock.lock()
            tileRequestsCount = rawTileReq
            tileInFlightCount = rawTileInFlight
            tileCacheHits = rawCacheHits
            tileCacheMisses = rawCacheMisses
            lock.unlock()
        }
    }

    var cacheHitRateLabel: String {
        let total = tileCacheHits + tileCacheMisses
        guard total > 0 else { return "--" }
        return String(format: "%.0f%%", Double(tileCacheHits) * 100.0 / Double(total))
    }

    func recordTileStart() {
        lock.lock()
        rawTileReq += 1
        rawTileInFlight += 1
        lock.unlock()
    }

    func recordTileEnd(cacheHit: Bool) {
        lock.lock()
        if rawTileInFlight > 0 { rawTileInFlight -= 1 }
        if cacheHit {
            rawCacheHits += 1
        } else {
            rawCacheMisses += 1
        }
        lock.unlock()
    }

    func logMapSnapshot(
        mode: MapCameraMode,
        gestureState: String,
        centerLat: Double,
        centerLon: Double,
        zoom: Double,
        heading: Double,
        isAnimating: Bool,
        locLat: Double?,
        locLon: Double?,
        locSource: String,
        locAcc: Double?,
        detail: String = ""
    ) {
        lock.lock()
        let req = rawTileReq
        let inf = rawTileInFlight
        let hit = rawCacheHits
        let miss = rawCacheMisses
        lock.unlock()

        let avg = currentFpsAvg
        let minFps = currentFpsMin
        let hitch = maxMainThreadHitchMs
        let line = String(
            format: "%@,map,%@,%@,%.6f,%.6f,%.2f,%.1f,%@,%@,%@,%@,%@,%d,%d,%d,%d,%.1f,%.1f,%.1f,,,,,,%@\n",
            iso.string(from: Date()),
            mode.rawValue,
            gestureState,
            centerLat,
            centerLon,
            zoom,
            heading,
            isAnimating ? "1" : "0",
            locLat.map { String(format: "%.6f", $0) } ?? "",
            locLon.map { String(format: "%.6f", $0) } ?? "",
            locSource,
            locAcc.map { String(format: "%.1f", $0) } ?? "",
            req, inf, hit, miss,
            avg, minFps, hitch,
            csvSafe(detail)
        )
        appendAsync(line)
    }

    func logDownloadEvent(
        stage: String,
        fileName: String,
        downloadedBytes: Int64 = 0,
        totalBytes: Int64 = 0,
        errorCode: String = "",
        detail: String = ""
    ) {
        let line = "\(iso.string(from: Date())),download,,,,,,,,,,,,,,,,,,,\(csvSafe(stage)),\(csvSafe(fileName)),\(downloadedBytes),\(totalBytes),\(csvSafe(errorCode)),\(csvSafe(detail))\n"
        appendAsync(line)
    }

    func resetMetricsWindow() {
        windowMinFps = 60.0
        windowMaxHitchMs = 0.0
        fpsSamples.removeAll()
        lock.lock()
        rawTileReq = 0
        rawTileInFlight = 0
        rawCacheHits = 0
        rawCacheMisses = 0
        lock.unlock()
    }

    func clear() {
        resetMetricsWindow()
        ioQueue.async { [weak self] in
            guard let self = self else { return }
            try? Self.header.data(using: .utf8)?.write(to: self.fileUrl, options: .atomic)
        }
    }

    func fileSizeLabel() -> String {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileUrl.path),
              let size = attrs[.size] as? UInt64 else { return "0 KB" }
        if size < 1024 { return "\(size) B" }
        if size < 1024 * 1024 { return String(format: "%.1f KB", Double(size) / 1024.0) }
        return String(format: "%.2f MB", Double(size) / 1048576.0)
    }

    private func ensureHeader() {
        if !FileManager.default.fileExists(atPath: fileUrl.path) {
            try? Self.header.data(using: .utf8)?.write(to: fileUrl, options: .atomic)
        }
    }

    private func appendAsync(_ line: String) {
        ioQueue.async { [weak self] in
            guard let self = self else { return }
            self.ensureHeader()
            if let attrs = try? FileManager.default.attributesOfItem(atPath: self.fileUrl.path),
               let size = attrs[.size] as? UInt64,
               size > self.maxBytes {
                try? Self.header.data(using: .utf8)?.write(to: self.fileUrl, options: .atomic)
            }
            guard let data = line.data(using: .utf8) else { return }
            if let handle = try? FileHandle(forWritingTo: self.fileUrl) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            }
        }
    }

    private func csvSafe(_ s: String) -> String {
        s.replacingOccurrences(of: ",", with: ";")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }
}
