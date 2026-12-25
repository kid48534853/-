import Foundation
import Compression

/**
 * 純 Swift PMTiles v3 離線隨機存取讀取器：
 * - 零外部相依，直接用 FileHandle 讀取 315 MB MOI_OSM_Taiwan_TOPO_Rudy.pmtiles
 * - 支援 Hilbert 曲線 TileID 轉換、gzip 目錄解壓、根／葉目錄快取與併發安全鎖
 * - 同時提供原始 gzipped MVT（供 MapLibre 本機回環伺服器）與解壓後 MVT（供離線自動吸附路由引擎）
 */
final class PmTilesReader {
    struct Header {
        let rootDirOffset: UInt64
        let rootDirLength: UInt64
        let metadataOffset: UInt64
        let metadataLength: UInt64
        let leafDirsOffset: UInt64
        let leafDirsLength: UInt64
        let tileDataOffset: UInt64
        let tileDataLength: UInt64
        let internalCompression: UInt8 // 1=none, 2=gzip
        let tileCompression: UInt8     // 1=none, 2=gzip
        let tileType: UInt8            // 1=MVT
        let minZoom: UInt8
        let maxZoom: UInt8
    }

    struct Entry {
        let tileId: UInt64
        let offset: UInt64
        let length: UInt32
        let runLength: UInt32
    }

    let fileUrl: URL
    let header: Header
    private let fh: FileHandle
    private let lock = NSLock()
    private let rootEntries: [Entry]
    private var leafCache: [UInt64: [Entry]] = [:]

    init?(fileUrl: URL) {
        guard FileManager.default.fileExists(atPath: fileUrl.path),
              let handle = try? FileHandle(forReadingFrom: fileUrl) else {
            return nil
        }
        guard let hdrData = try? handle.read(upToCount: 127), hdrData.count == 127 else {
            try? handle.close()
            return nil
        }
        let magic = String(data: hdrData.subdata(in: 0..<7), encoding: .ascii)
        let version = hdrData[7]
        guard magic == "PMTiles" && version == 3 else {
            try? handle.close()
            return nil
        }

        let header = Header(
            rootDirOffset: Self.readU64LE(hdrData, 8),
            rootDirLength: Self.readU64LE(hdrData, 16),
            metadataOffset: Self.readU64LE(hdrData, 24),
            metadataLength: Self.readU64LE(hdrData, 32),
            leafDirsOffset: Self.readU64LE(hdrData, 40),
            leafDirsLength: Self.readU64LE(hdrData, 48),
            tileDataOffset: Self.readU64LE(hdrData, 56),
            tileDataLength: Self.readU64LE(hdrData, 64),
            internalCompression: hdrData[97],
            tileCompression: hdrData[98],
            tileType: hdrData[99],
            minZoom: hdrData[100],
            maxZoom: hdrData[101]
        )

        guard let rootRaw = Self.readSlice(fh: handle, offset: header.rootDirOffset, length: Int(header.rootDirLength)) else {
            try? handle.close()
            return nil
        }
        let rootDec = (header.internalCompression == 2 ? Self.decompressGzip(rootRaw) : rootRaw) ?? Data()
        let parsedRoot = Self.decodeDirectory(rootDec)
        guard !parsedRoot.isEmpty else {
            try? handle.close()
            return nil
        }

        self.fileUrl = fileUrl
        self.header = header
        self.fh = handle
        self.rootEntries = parsedRoot
    }

    deinit {
        lock.lock()
        try? fh.close()
        lock.unlock()
    }

    /// 讀取原始圖磚資料（PMTiles 若為 gzip 壓縮則直接回傳 gzipped bytes，供 HTTP Content-Encoding: gzip 零複製回應）
    func readTileRaw(z: Int, x: Int, y: Int) -> (data: Data, isGzip: Bool)? {
        guard z >= Int(header.minZoom) && z <= Int(header.maxZoom) else { return nil }
        let maxCoord = 1 << z
        guard x >= 0 && x < maxCoord && y >= 0 && y < maxCoord else { return nil }
        let tileId = Self.zxyToTileId(z: z, x: x, y: y)

        lock.lock()
        defer { lock.unlock() }

        guard let data = lookupTile(tileId: tileId, entries: rootEntries, depth: 0) else {
            return nil
        }
        return (data, header.tileCompression == 2)
    }

    /// 讀取解壓後之 MVT Protobuf 位元組（供離線自動吸附路由引擎解析山徑與道路）
    func readDecompressedMvt(z: Int, x: Int, y: Int) -> Data? {
        guard let (raw, isGzip) = readTileRaw(z: z, x: x, y: y) else { return nil }
        return isGzip ? Self.decompressGzip(raw) : raw
    }

    private func lookupTile(tileId: UInt64, entries: [Entry], depth: Int) -> Data? {
        guard depth <= 3, let entry = Self.findEntry(tileId: tileId, in: entries) else { return nil }
        if entry.runLength > 0 {
            let offset = header.tileDataOffset + entry.offset
            return Self.readSlice(fh: fh, offset: offset, length: Int(entry.length))
        }
        // leaf directory
        let leafKey = entry.offset
        let leafEntries: [Entry]
        if let cached = leafCache[leafKey] {
            leafEntries = cached
        } else {
            let offset = header.leafDirsOffset + entry.offset
            guard let raw = Self.readSlice(fh: fh, offset: offset, length: Int(entry.length)) else { return nil }
            let dec = (header.internalCompression == 2 ? Self.decompressGzip(raw) : raw) ?? Data()
            leafEntries = Self.decodeDirectory(dec)
            if leafCache.count > 64 { leafCache.removeAll() }
            leafCache[leafKey] = leafEntries
        }
        return lookupTile(tileId: tileId, entries: leafEntries, depth: depth + 1)
    }

    private static func findEntry(tileId: UInt64, in entries: [Entry]) -> Entry? {
        var lo = 0
        var hi = entries.count - 1
        while lo <= hi {
            let mid = (lo + hi) >> 1
            let e = entries[mid]
            if tileId < e.tileId {
                hi = mid - 1
            } else if tileId > e.tileId {
                lo = mid + 1
            } else {
                return e
            }
        }
        if hi >= 0 {
            let e = entries[hi]
            if e.runLength == 0 || tileId < e.tileId + UInt64(e.runLength) {
                return e
            }
        }
        return nil
    }

    private static func decodeDirectory(_ data: Data) -> [Entry] {
        var idx = 0
        guard let countU64 = readVarint(data, &idx) else { return [] }
        let count = Int(countU64)
        guard count > 0 && count < 200_000 else { return [] }

        var tileIds = [UInt64](repeating: 0, count: count)
        var lastId: UInt64 = 0
        for i in 0..<count {
            guard let delta = readVarint(data, &idx) else { return [] }
            lastId += delta
            tileIds[i] = lastId
        }

        var runLengths = [UInt32](repeating: 0, count: count)
        for i in 0..<count {
            guard let rl = readVarint(data, &idx) else { return [] }
            runLengths[i] = UInt32(rl)
        }

        var lengths = [UInt32](repeating: 0, count: count)
        for i in 0..<count {
            guard let l = readVarint(data, &idx) else { return [] }
            lengths[i] = UInt32(l)
        }

        var offsets = [UInt64](repeating: 0, count: count)
        for i in 0..<count {
            guard let val = readVarint(data, &idx) else { return [] }
            if val == 0 && i > 0 {
                offsets[i] = offsets[i - 1] + UInt64(lengths[i - 1])
            } else {
                offsets[i] = val - 1
            }
        }

        return (0..<count).map { i in
            Entry(tileId: tileIds[i], offset: offsets[i], length: lengths[i], runLength: runLengths[i])
        }
    }

    private static func readVarint(_ data: Data, _ idx: inout Int) -> UInt64? {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while idx < data.count && shift < 64 {
            let b = data[idx]
            idx += 1
            result |= UInt64(b & 0x7F) << shift
            if (b & 0x80) == 0 { return result }
            shift += 7
        }
        return nil
    }

    private static func zxyToTileId(z: Int, x: Int, y: Int) -> UInt64 {
        if z == 0 { return 0 }
        var acc: UInt64 = 0
        for level in 0..<z {
            let side = UInt64(1) << UInt64(level)
            acc += side * side
        }
        let n = 1 << z
        var tx = x
        var ty = y
        var d: UInt64 = 0
        var s = n >> 1
        while s > 0 {
            let rx = (tx & s) > 0 ? 1 : 0
            let ry = (ty & s) > 0 ? 1 : 0
            d += UInt64(s) * UInt64(s) * UInt64((3 * rx) ^ ry)
            rotate(n: s, x: &tx, y: &ty, rx: rx, ry: ry)
            s >>= 1
        }
        return acc + d
    }

    private static func rotate(n: Int, x: inout Int, y: inout Int, rx: Int, ry: Int) {
        if ry == 0 {
            if rx == 1 {
                x = n - 1 - x
                y = n - 1 - y
            }
            let t = x
            x = y
            y = t
        }
    }

    private static func readSlice(fh: FileHandle, offset: UInt64, length: Int) -> Data? {
        guard length >= 0 else { return nil }
        do {
            try fh.seek(toOffset: offset)
            return try fh.read(upToCount: length)
        } catch {
            return nil
        }
    }

    private static func readU64LE(_ data: Data, _ offset: Int) -> UInt64 {
        var val: UInt64 = 0
        for i in 0..<8 {
            val |= UInt64(data[offset + i]) << UInt64(i * 8)
        }
        return val
    }

    /// 依 RFC 1952 解壓 gzip 區塊（使用 iOS 內建 Compression COMPRESSION_ZLIB）
    static func decompressGzip(_ raw: Data) -> Data? {
        guard raw.count > 18, raw[0] == 0x1F, raw[1] == 0x8B, raw[2] == 0x08 else { return nil }
        let flags = raw[3]
        var offset = 10
        if (flags & 0x04) != 0 {
            guard offset + 2 <= raw.count else { return nil }
            let xlen = Int(raw[offset]) | (Int(raw[offset + 1]) << 8)
            offset += 2 + xlen
        }
        if (flags & 0x08) != 0 {
            while offset < raw.count && raw[offset] != 0 { offset += 1 }
            offset += 1
        }
        if (flags & 0x10) != 0 {
            while offset < raw.count && raw[offset] != 0 { offset += 1 }
            offset += 1
        }
        if (flags & 0x02) != 0 { offset += 2 }
        guard offset < raw.count - 8 else { return nil }
        let payload = raw.subdata(in: offset..<(raw.count - 8))

        let dstCap = 64 * 1024
        let dstBuf = UnsafeMutablePointer<UInt8>.allocate(capacity: dstCap)
        defer { dstBuf.deallocate() }

        var stream = compression_stream(dst_ptr: dstBuf, dst_size: 0, src_ptr: dstBuf, src_size: 0, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) != COMPRESSION_STATUS_ERROR else {
            return nil
        }
        defer { compression_stream_destroy(&stream) }

        var output = Data()
        let ok = payload.withUnsafeBytes { rawBuf -> Bool in
            guard let basePtr = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return false }
            stream.src_ptr = basePtr
            stream.src_size = payload.count
            while true {
                stream.dst_ptr = dstBuf
                stream.dst_size = dstCap
                let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = dstCap - stream.dst_size
                if produced > 0 { output.append(dstBuf, count: produced) }
                if status == COMPRESSION_STATUS_END { return true }
                if status == COMPRESSION_STATUS_ERROR { return false }
                if produced == 0 && stream.src_size == 0 { return false }
            }
        }
        return ok ? output : nil
    }
}
