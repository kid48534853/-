import Foundation

/**
 * 純 Swift 本機離線 SRTM1 / SRTM3 (.hgt) DEM 高程引擎：
 * - 儲存於 Application Support/PeakLinkOffline/dem/（已排除 iCloud 備份）
 * - 隨機存取雙線性內插，不將 25MB 單塊 .hgt 全部載入記憶體
 * - 自動識別 SRTM1 (3601x3601, ~30m) 與 SRTM3 (1201x1201, ~90m)
 */
final class DemElevationEngine {
    static let sourceLabel = "AWS SRTM1 DEM (~30m)"
    static let taiwanTiles: [String] = [
        "N22E120", "N22E121", "N23E120", "N23E121", "N24E120", "N24E121", "N25E121"
    ]

    let demDir: URL
    private let lock = NSLock()
    private var handles: [String: (FileHandle, Int)] = [:] // (fileHandle, samplesPerSide)

    init() {
        let appSup = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let baseDir = appSup.appendingPathComponent("PeakLinkOffline", isDirectory: true)
        self.demDir = baseDir.appendingPathComponent("dem", isDirectory: true)
        try? FileManager.default.createDirectory(at: demDir, withIntermediateDirectories: true)
        Self.excludeFromBackup(baseDir)
        Self.excludeFromBackup(demDir)
    }

    deinit {
        lock.lock()
        for (_, pair) in handles {
            try? pair.0.close()
        }
        handles.removeAll()
        lock.unlock()
    }

    static func excludeFromBackup(_ url: URL) {
        var u = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? u.setResourceValues(values)
    }

    func tileName(forLat lat: Double, lon: Double) -> String {
        let latFloor = Int(floor(lat))
        let lonFloor = Int(floor(lon))
        let ns = latFloor >= 0 ? "N" : "S"
        let ew = lonFloor >= 0 ? "E" : "W"
        return String(format: "%@%02d%@%03d", ns, abs(latFloor), ew, abs(lonFloor))
    }

    func installedTileCount() -> Int {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: demDir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.filter { url in
            guard url.pathExtension.lowercased() == "hgt" else { return false }
            let sz = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return sz >= 2_884_802 // >= SRTM3 大小
        }.count
    }

    func installedTaiwanTileCount() -> Int {
        Self.taiwanTiles.filter { tile in
            let u = demDir.appendingPathComponent("\(tile).hgt")
            let sz = (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return sz >= 2_884_802
        }.count
    }

    func hasTaiwanDem() -> Bool {
        installedTaiwanTileCount() > 0
    }

    func invalidateCache() {
        lock.lock()
        for (_, pair) in handles {
            try? pair.0.close()
        }
        handles.removeAll()
        lock.unlock()
    }

    func elevation(lat: Double, lon: Double) -> Double? {
        let name = tileName(forLat: lat, lon: lon)
        lock.lock()
        defer { lock.unlock() }

        let pair: (FileHandle, Int)
        if let existing = handles[name] {
            pair = existing
        } else {
            let url = demDir.appendingPathComponent("\(name).hgt")
            guard FileManager.default.fileExists(atPath: url.path),
                  let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let fileSize = attrs[.size] as? Int,
                  let fh = try? FileHandle(forReadingFrom: url) else {
                return nil
            }
            let side: Int
            if fileSize == 3601 * 3601 * 2 {
                side = 3601
            } else if fileSize == 1201 * 1201 * 2 {
                side = 1201
            } else {
                try? fh.close()
                return nil
            }
            handles[name] = (fh, side)
            pair = (fh, side)
        }

        let fh = pair.0
        let side = pair.1
        let maxIdx = side - 1

        let latFrac = lat - floor(lat)
        let lonFrac = lon - floor(lon)
        let rowF = (1.0 - latFrac) * Double(maxIdx)
        let colF = lonFrac * Double(maxIdx)

        let r0 = max(0, min(maxIdx, Int(floor(rowF))))
        let c0 = max(0, min(maxIdx, Int(floor(colF))))
        let r1 = min(maxIdx, r0 + 1)
        let c1 = min(maxIdx, c0 + 1)

        guard let h00 = readSample(fh: fh, side: side, row: r0, col: c0),
              let h10 = readSample(fh: fh, side: side, row: r0, col: c1),
              let h01 = readSample(fh: fh, side: side, row: r1, col: c0),
              let h11 = readSample(fh: fh, side: side, row: r1, col: c1) else {
            return readSample(fh: fh, side: side, row: r0, col: c0)
        }

        let dr = rowF - Double(r0)
        let dc = colF - Double(c0)
        let top = h00 + (h10 - h00) * dc
        let bot = h01 + (h11 - h01) * dc
        return top + (bot - top) * dr
    }

    func enrichMissingElevations(_ points: [GeoPoint]) -> (points: [GeoPoint], filledCount: Int) {
        var filled = 0
        let updated = points.map { pt -> GeoPoint in
            if pt.ele != nil { return pt }
            if let demEle = elevation(lat: pt.lat, lon: pt.lon) {
                filled += 1
                return GeoPoint(lat: pt.lat, lon: pt.lon, ele: demEle, timeMs: pt.timeMs)
            }
            return pt
        }
        return (updated, filled)
    }

    private func readSample(fh: FileHandle, side: Int, row: Int, col: Int) -> Double? {
        let offset = UInt64((row * side + col) * 2)
        do {
            try fh.seek(toOffset: offset)
            guard let data = try fh.read(upToCount: 2), data.count == 2 else { return nil }
            let raw = Int16(bitPattern: (UInt16(data[0]) << 8) | UInt16(data[1]))
            if raw == -32768 { return nil }
            return Double(raw)
        } catch {
            return nil
        }
    }
}
