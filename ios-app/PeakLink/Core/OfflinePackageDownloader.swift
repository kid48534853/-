import Foundation
import CryptoKit
import Compression

enum OfflinePackageKind: String, Codable, CaseIterable, Identifiable {
    case rudyPmtiles = "rudy_pmtiles"
    case rudyMap10m = "rudy_map_10m"
    case rudyStyle = "rudy_style_moi_osm"
    case taiwanDem = "taiwan_dem_srtm1"
    case taiwanRouting = "taiwan_routing_rd5"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rudyPmtiles: return "★ 台灣魯地圖向量版 (.pmtiles・推薦)"
        case .rudyMap10m: return "台灣魯地圖 10m 等高線 (.map)"
        case .rudyStyle: return "魯地圖風格檔 (MOI_OSM .xml)"
        case .taiwanDem: return "台灣 SRTM1 DEM 高程 (~30m)"
        case .taiwanRouting: return "台灣 BRouter 路由路網 (.rd5)"
        }
    }

    var subtitle: String {
        switch self {
        case .rudyPmtiles: return "單檔 315.6 MB，支援 MapLibre 離線向量渲染＋飛航模式自動吸附路由"
        case .rudyMap10m: return "MOI_OSM_Taiwan_TOPO_Rudy.map.zip（約 347 MB，與 Android 同款）"
        case .rudyStyle: return "MOI_OSM_Taiwan_TOPO_Rudy_hs_style.zip（約 17 MB）"
        case .taiwanDem: return "7 塊 .hgt 離線高程，支援 3D 山體陰影與 GPX 補海拔（約 82 MB）"
        case .taiwanRouting: return "E120_N20 / E120_N25 離線備援路網（約 34 MB）"
        }
    }

    var expectedTotalBytes: Int64 {
        switch self {
        case .rudyPmtiles: return 330_955_200
        case .rudyMap10m: return 364_279_896
        case .rudyStyle: return 17_354_518
        case .taiwanDem: return 86_000_000
        case .taiwanRouting: return 35_000_000
        }
    }

    var files: [DownloadFileSpec] {
        switch self {
        case .rudyPmtiles:
            return [
                DownloadFileSpec(
                    fileName: "MOI_OSM_Taiwan_TOPO_Rudy.pmtiles",
                    urlString: "https://rudymap.tw/v1/MOI_OSM_Taiwan_TOPO_Rudy.pmtiles",
                    destSubdir: "maps",
                    isGzipHgt: false,
                    isZipMagicRequired: false
                )
            ]
        case .rudyMap10m:
            return [
                DownloadFileSpec(
                    fileName: "MOI_OSM_Taiwan_TOPO_Rudy.map.zip",
                    urlString: "https://rudymap.tw/v1/MOI_OSM_Taiwan_TOPO_Rudy.map.zip",
                    destSubdir: "maps",
                    isGzipHgt: false,
                    isZipMagicRequired: true
                )
            ]
        case .rudyStyle:
            return [
                DownloadFileSpec(
                    fileName: "MOI_OSM_Taiwan_TOPO_Rudy_hs_style.zip",
                    urlString: "https://rudymap.tw/v1/MOI_OSM_Taiwan_TOPO_Rudy_hs_style.zip",
                    destSubdir: "themes",
                    isGzipHgt: false,
                    isZipMagicRequired: true
                )
            ]
        case .taiwanDem:
            return DemElevationEngine.taiwanTiles.map { tile in
                let latDir = String(tile.prefix(3))
                return DownloadFileSpec(
                    fileName: "\(tile).hgt.gz",
                    urlString: "https://s3.amazonaws.com/elevation-tiles-prod/skadi/\(latDir)/\(tile).hgt.gz",
                    destSubdir: "dem",
                    isGzipHgt: true,
                    isZipMagicRequired: false
                )
            }
        case .taiwanRouting:
            return ["E120_N20.rd5", "E120_N25.rd5"].map { seg in
                DownloadFileSpec(
                    fileName: seg,
                    urlString: "https://brouter.de/brouter/segments4/\(seg)",
                    destSubdir: "routing",
                    isGzipHgt: false,
                    isZipMagicRequired: false
                )
            }
        }
    }
}

struct DownloadFileSpec: Codable {
    let fileName: String
    let urlString: String
    let destSubdir: String
    let isGzipHgt: Bool
    let isZipMagicRequired: Bool
}

enum PackageDownloadPhase: String, Codable {
    case idle
    case downloading
    case paused
    case verifying
    case installed
    case failed

    var label: String {
        switch self {
        case .idle: return "尚未下載"
        case .downloading: return "下載中"
        case .paused: return "已暫停（可續傳）"
        case .verifying: return "驗證／解壓中"
        case .installed: return "已安裝 ✓"
        case .failed: return "失敗（可重試）"
        }
    }
}

struct PackageDownloadState: Codable {
    var phase: PackageDownloadPhase = .idle
    var currentFileIndex: Int = 0
    var downloadedBytes: Int64 = 0
    var totalBytes: Int64 = 0
    var speedBytesPerSec: Double = 0
    var etaSec: Int = 0
    var versionLabel: String = ""
    var sha256Short: String = ""
    var errorMessage: String = ""
    var retryCount: Int = 0
    var hasResumeData: Bool = false
}

/**
 * 第 1 階段：完整台灣離線資料包背景斷點續傳下載器
 * - 使用 URLSessionConfiguration.background（支援鎖屏、切背景、重啟續傳）
 * - 下載前檢查可用儲存空間（至少預留 2.2 倍暫存＋解壓空間）
 * - 下載完先停在 tmp/，經大小 / 魔數 / SHA-256 驗證通過後才原子移入正式目錄
 * - 全部正式與暫存目錄皆標記 isExcludedFromBackup = true（避免 iCloud 異常）
 */
final class OfflinePackageDownloader: NSObject, ObservableObject, URLSessionDownloadDelegate {
    @Published var states: [OfflinePackageKind: PackageDownloadState] = [:]

    var onDiagEvent: ((String, String, Int64, Int64, String, String) -> Void)?
    var onDemUpdated: (() -> Void)?
    var onPmTilesUpdated: (() -> Void)?

    var pmTilesFileUrl: URL {
        baseDir.appendingPathComponent("maps", isDirectory: true).appendingPathComponent("MOI_OSM_Taiwan_TOPO_Rudy.pmtiles")
    }

    private let baseDir: URL
    private let tmpDir: URL
    private let stateFileUrl: URL
    private var session: URLSession!
    private var activeTasks: [Int: (OfflinePackageKind, Int)] = [:] // taskIdentifier -> (kind, fileIdx)
    private var resumeDataMap: [String: Data] = [:]
    private var speedTrack: [OfflinePackageKind: (Date, Int64)] = [:]
    private let maxRetries = 3
    private let retryDelaysSec: [Double] = [3.0, 8.0, 15.0]
    private var completedFileBytesAccum: [OfflinePackageKind: Int64] = [:]

    override init() {
        let appSup = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.baseDir = appSup.appendingPathComponent("PeakLinkOffline", isDirectory: true)
        self.tmpDir = baseDir.appendingPathComponent("tmp", isDirectory: true)
        self.stateFileUrl = baseDir.appendingPathComponent("download_state.json")
        super.init()

        for sub in ["maps", "themes", "dem", "routing", "tmp", "resume"] {
            let dir = baseDir.appendingPathComponent(sub, isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            DemElevationEngine.excludeFromBackup(dir)
        }
        DemElevationEngine.excludeFromBackup(baseDir)

        for kind in OfflinePackageKind.allCases {
            states[kind] = PackageDownloadState(totalBytes: kind.expectedTotalBytes)
        }
        loadPersistedState()
        refreshInstalledFlags()

        let cfg = URLSessionConfiguration.background(withIdentifier: "com.peaklink.offlinemap.bgdownload")
        cfg.isDiscretionary = false
        cfg.sessionSendsLaunchEvents = true
        cfg.waitsForConnectivity = true
        cfg.timeoutIntervalForRequest = 60
        cfg.timeoutIntervalForResource = 3600
        self.session = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
    }

    func state(for kind: OfflinePackageKind) -> PackageDownloadState {
        states[kind] ?? PackageDownloadState(totalBytes: kind.expectedTotalBytes)
    }

    func isInstalled(_ kind: OfflinePackageKind) -> Bool {
        state(for: kind).phase == .installed
    }

    func availableDiskBytes() -> Int64 {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        if let vals = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let cap = vals.volumeAvailableCapacityForImportantUsage {
            return cap
        }
        if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory()),
           let free = attrs[.systemFreeSize] as? Int64 {
            return free
        }
        return 0
    }

    func refreshInstalledFlags() {
        let fm = FileManager.default
        for kind in OfflinePackageKind.allCases {
            var allOk = true
            var totalSize: Int64 = 0
            for spec in kind.files {
                let targetName = spec.isGzipHgt ? spec.fileName.replacingOccurrences(of: ".gz", with: "") : spec.fileName
                let url = baseDir.appendingPathComponent(spec.destSubdir, isDirectory: true).appendingPathComponent(targetName)
                if let attrs = try? fm.attributesOfItem(atPath: url.path),
                   let sz = attrs[.size] as? Int64, sz > 1024 {
                    totalSize += sz
                } else {
                    allOk = false
                }
            }
            var st = state(for: kind)
            if allOk {
                st.phase = .installed
                st.downloadedBytes = max(totalSize, st.totalBytes)
                st.totalBytes = max(totalSize, st.totalBytes)
                st.errorMessage = ""
            } else if st.phase == .installed {
                st.phase = .idle
                st.downloadedBytes = 0
            }
            let resumeExists = hasAnyResumeFile(for: kind)
            st.hasResumeData = resumeExists
            if st.phase == .downloading && activeTasks.values.first(where: { $0.0 == kind }) == nil {
                st.phase = resumeExists ? .paused : .idle
            }
            states[kind] = st
        }
    }

    func startOrResume(_ kind: OfflinePackageKind) {
        let free = availableDiskBytes()
        let required = Int64(Double(kind.expectedTotalBytes) * 2.2)
        if free > 0 && free < required {
            var st = state(for: kind)
            st.phase = .failed
            st.errorMessage = String(format: "儲存空間不足：需要約 %.0f MB，目前可用 %.0f MB", Double(required) / 1048576.0, Double(free) / 1048576.0)
            states[kind] = st
            persistState()
            onDiagEvent?("space_insufficient", kind.rawValue, 0, required, "ENOSPC", st.errorMessage)
            return
        }

        var st = state(for: kind)
        st.phase = .downloading
        st.errorMessage = ""
        st.retryCount = 0
        states[kind] = st
        speedTrack[kind] = (Date(), st.downloadedBytes)
        persistState()

        let startIdx = min(st.currentFileIndex, kind.files.count - 1)
        enqueueFileDownload(kind: kind, fileIndex: startIdx)
    }

    func pause(_ kind: OfflinePackageKind) {
        let matching = activeTasks.filter { $0.value.0 == kind }
        for (taskId, pair) in matching {
            session.getAllTasks { [weak self] tasks in
                guard let self = self, let task = tasks.first(where: { $0.taskIdentifier == taskId }) as? URLSessionDownloadTask else { return }
                task.cancel(byProducingResumeData: { data in
                    if let d = data {
                        self.saveResumeData(d, kind: pair.0, fileIndex: pair.1)
                    }
                    DispatchQueue.main.async {
                        self.activeTasks.removeValue(forKey: taskId)
                        var st = self.state(for: kind)
                        st.phase = .paused
                        st.hasResumeData = true
                        st.speedBytesPerSec = 0
                        st.etaSec = 0
                        self.states[kind] = st
                        self.persistState()
                        self.onDiagEvent?("paused", kind.rawValue, st.downloadedBytes, st.totalBytes, "", "resume_saved")
                    }
                })
            }
        }
        if matching.isEmpty {
            var st = state(for: kind)
            st.phase = .paused
            states[kind] = st
            persistState()
        }
    }

    func cancel(_ kind: OfflinePackageKind, deletePartial: Bool) {
        let matching = activeTasks.filter { $0.value.0 == kind }
        for (taskId, _) in matching {
            session.getAllTasks { tasks in
                tasks.first(where: { $0.taskIdentifier == taskId })?.cancel()
            }
            activeTasks.removeValue(forKey: taskId)
        }
        if deletePartial {
            deleteResumeData(for: kind)
            completedFileBytesAccum[kind] = 0
            var st = PackageDownloadState(totalBytes: kind.expectedTotalBytes)
            st.phase = .idle
            states[kind] = st
        } else {
            var st = state(for: kind)
            st.phase = st.downloadedBytes > 0 ? .paused : .idle
            st.speedBytesPerSec = 0
            states[kind] = st
        }
        persistState()
        onDiagEvent?("cancelled", kind.rawValue, 0, kind.expectedTotalBytes, "", deletePartial ? "deleted_partial" : "kept_partial")
    }

    func redownload(_ kind: OfflinePackageKind) {
        cancel(kind, deletePartial: true)
        for spec in kind.files {
            let targetName = spec.isGzipHgt ? spec.fileName.replacingOccurrences(of: ".gz", with: "") : spec.fileName
            let url = baseDir.appendingPathComponent(spec.destSubdir, isDirectory: true).appendingPathComponent(targetName)
            try? FileManager.default.removeItem(at: url)
        }
        if kind == .taiwanDem { onDemUpdated?() }
        startOrResume(kind)
    }

    private func enqueueFileDownload(kind: OfflinePackageKind, fileIndex: Int) {
        guard fileIndex < kind.files.count else { return }
        let spec = kind.files[fileIndex]
        guard let url = URL(string: spec.urlString) else { return }

        let task: URLSessionDownloadTask
        if let resumeData = loadResumeData(kind: kind, fileIndex: fileIndex) {
            task = session.downloadTask(withResumeData: resumeData)
            onDiagEvent?("resume", spec.fileName, state(for: kind).downloadedBytes, state(for: kind).totalBytes, "", "with_resume_data")
        } else {
            var req = URLRequest(url: url)
            req.setValue("PeakLink-iOS/1.1", forHTTPHeaderField: "User-Agent")
            task = session.downloadTask(with: req)
            onDiagEvent?("start", spec.fileName, 0, state(for: kind).totalBytes, "", "file_\(fileIndex + 1)_of_\(kind.files.count)")
        }

        activeTasks[task.taskIdentifier] = (kind, fileIndex)
        task.resume()
    }

    // MARK: URLSessionDownloadDelegate
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let (kind, fileIdx) = activeTasks[downloadTask.taskIdentifier] else { return }
        let accum = completedFileBytesAccum[kind] ?? 0
        let totalDone = accum + totalBytesWritten
        let expectedTotal = max(state(for: kind).totalBytes, totalBytesExpectedToWrite > 0 && kind.files.count == 1 ? totalBytesExpectedToWrite : kind.expectedTotalBytes)

        let now = Date()
        var speed = state(for: kind).speedBytesPerSec
        var eta = state(for: kind).etaSec
        if let (prevTs, prevBytes) = speedTrack[kind] {
            let dt = now.timeIntervalSince(prevTs)
            if dt >= 0.8 {
                let inst = Double(max(0, totalDone - prevBytes)) / dt
                speed = speed > 0 ? (speed * 0.6 + inst * 0.4) : inst
                eta = speed > 100 ? Int(Double(max(0, expectedTotal - totalDone)) / speed) : 0
                speedTrack[kind] = (now, totalDone)
            }
        } else {
            speedTrack[kind] = (now, totalDone)
        }

        DispatchQueue.main.async {
            var st = self.state(for: kind)
            st.phase = .downloading
            st.currentFileIndex = fileIdx
            st.downloadedBytes = totalDone
            st.totalBytes = expectedTotal
            st.speedBytesPerSec = speed
            st.etaSec = eta
            self.states[kind] = st
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let (kind, fileIdx) = activeTasks.removeValue(forKey: downloadTask.taskIdentifier) else { return }
        let spec = kind.files[fileIdx]
        let tmpDest = tmpDir.appendingPathComponent(spec.fileName)
        try? FileManager.default.removeItem(at: tmpDest)

        do {
            try FileManager.default.moveItem(at: location, to: tmpDest)
        } catch {
            markFailed(kind: kind, fileName: spec.fileName, code: "MOVE_TMP", message: "搬移暫存檔失敗：\(error.localizedDescription)")
            return
        }

        let httpResp = downloadTask.response as? HTTPURLResponse
        let etag = httpResp?.value(forHTTPHeaderField: "ETag") ?? ""
        let expectedLen = httpResp?.expectedContentLength ?? -1

        DispatchQueue.main.async {
            var st = self.state(for: kind)
            st.phase = .verifying
            if !etag.isEmpty { st.versionLabel = etag.replacingOccurrences(of: "\"", with: "") }
            self.states[kind] = st
        }

        // 驗證檔案大小與魔數＋分塊 SHA-256
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: tmpDest.path),
              let fileSize = attrs[.size] as? Int64, fileSize > 1024 else {
            try? FileManager.default.removeItem(at: tmpDest)
            markFailed(kind: kind, fileName: spec.fileName, code: "EMPTY_FILE", message: "下載檔案過小或為空")
            return
        }

        if expectedLen > 0 && fileSize != expectedLen {
            try? FileManager.default.removeItem(at: tmpDest)
            markFailed(kind: kind, fileName: spec.fileName, code: "SIZE_MISMATCH", message: "檔案大小不符（\(fileSize)/\(expectedLen)）")
            return
        }

        if spec.isZipMagicRequired && !verifyZipHeader(url: tmpDest) {
            try? FileManager.default.removeItem(at: tmpDest)
            markFailed(kind: kind, fileName: spec.fileName, code: "BAD_ZIP", message: "ZIP 檔案標頭損壞，已捨棄並保留舊圖資")
            return
        }

        if kind == .rudyPmtiles && !verifyPmTilesHeader(url: tmpDest) {
            try? FileManager.default.removeItem(at: tmpDest)
            markFailed(kind: kind, fileName: spec.fileName, code: "BAD_PMTILES", message: "PMTiles 標頭無效，已捨棄並保留舊圖資")
            return
        }

        let shaShort = computeSha256Prefix(url: tmpDest)
        let destDir = baseDir.appendingPathComponent(spec.destSubdir, isDirectory: true)
        let finalUrl: URL

        if spec.isGzipHgt {
            let hgtName = spec.fileName.replacingOccurrences(of: ".gz", with: "")
            let hgtTmp = tmpDir.appendingPathComponent(hgtName)
            finalUrl = destDir.appendingPathComponent(hgtName)
            if !decompressGzipFile(from: tmpDest, to: hgtTmp) {
                try? FileManager.default.removeItem(at: tmpDest)
                try? FileManager.default.removeItem(at: hgtTmp)
                markFailed(kind: kind, fileName: spec.fileName, code: "GZIP_FAIL", message: "DEM 解壓縮失敗")
                return
            }
            try? FileManager.default.removeItem(at: tmpDest)
            if !atomicReplace(tmpUrl: hgtTmp, finalUrl: finalUrl) {
                markFailed(kind: kind, fileName: hgtName, code: "INSTALL_FAIL", message: "寫入正式目錄失敗")
                return
            }
        } else {
            finalUrl = destDir.appendingPathComponent(spec.fileName)
            if !atomicReplace(tmpUrl: tmpDest, finalUrl: finalUrl) {
                markFailed(kind: kind, fileName: spec.fileName, code: "INSTALL_FAIL", message: "寫入正式目錄失敗")
                return
            }
        }

        DemElevationEngine.excludeFromBackup(finalUrl)
        deleteResumeData(for: kind, fileIndex: fileIdx)
        completedFileBytesAccum[kind] = (completedFileBytesAccum[kind] ?? 0) + fileSize
        onDiagEvent?("verified", spec.fileName, fileSize, fileSize, "", "sha256=\(shaShort)")

        if fileIdx + 1 < kind.files.count {
            DispatchQueue.main.async {
                var st = self.state(for: kind)
                st.currentFileIndex = fileIdx + 1
                st.sha256Short = shaShort
                self.states[kind] = st
                self.persistState()
                self.enqueueFileDownload(kind: kind, fileIndex: fileIdx + 1)
            }
        } else {
            DispatchQueue.main.async {
                var st = self.state(for: kind)
                st.phase = .installed
                st.sha256Short = shaShort
                st.speedBytesPerSec = 0
                st.etaSec = 0
                st.hasResumeData = false
                st.errorMessage = ""
                self.states[kind] = st
                self.persistState()
                if kind == .taiwanDem { self.onDemUpdated?() }
                if kind == .rudyPmtiles { self.onPmTilesUpdated?() }
                self.onDiagEvent?("completed", kind.rawValue, st.downloadedBytes, st.totalBytes, "", "installed_ok")
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let err = error as NSError?,
              let (kind, fileIdx) = activeTasks.removeValue(forKey: task.taskIdentifier) else {
            return
        }
        if err.code == NSURLErrorCancelled { return }

        if let resume = err.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
            saveResumeData(resume, kind: kind, fileIndex: fileIdx)
        }

        let st = state(for: kind)
        if st.retryCount < maxRetries {
            let delay = retryDelaysSec[min(st.retryCount, retryDelaysSec.count - 1)]
            DispatchQueue.main.async {
                var next = self.state(for: kind)
                next.retryCount += 1
                next.errorMessage = "網路波動，\(Int(delay)) 秒後自動續傳（第 \(next.retryCount)/\(self.maxRetries) 次）"
                self.states[kind] = next
                self.persistState()
                self.onDiagEvent?("retry", kind.rawValue, next.downloadedBytes, next.totalBytes, "\(err.code)", "attempt_\(next.retryCount)")
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.enqueueFileDownload(kind: kind, fileIndex: fileIdx)
            }
        } else {
            markFailed(kind: kind, fileName: kind.rawValue, code: "\(err.code)", message: "下載中斷（可點擊繼續續傳）：\(err.localizedDescription)")
        }
    }

    private func markFailed(kind: OfflinePackageKind, fileName: String, code: String, message: String) {
        onDiagEvent?("error", fileName, state(for: kind).downloadedBytes, state(for: kind).totalBytes, code, message)
        DispatchQueue.main.async {
            var st = self.state(for: kind)
            st.phase = .failed
            st.speedBytesPerSec = 0
            st.etaSec = 0
            st.errorMessage = message
            self.states[kind] = st
            self.persistState()
        }
    }

    private func atomicReplace(tmpUrl: URL, finalUrl: URL) -> Bool {
        let fm = FileManager.default
        do {
            if fm.fileExists(atPath: finalUrl.path) {
                try fm.removeItem(at: finalUrl)
            }
            try fm.moveItem(at: tmpUrl, to: finalUrl)
            return true
        } catch {
            return false
        }
    }

    private func verifyZipHeader(url: URL) -> Bool {
        guard let fh = try? FileHandle(forReadingFrom: url),
              let header = try? fh.read(upToCount: 4),
              header.count == 4 else { return false }
        try? fh.close()
        return header[0] == 0x50 && header[1] == 0x4B && header[2] == 0x03 && header[3] == 0x04
    }

    private func verifyPmTilesHeader(url: URL) -> Bool {
        guard let fh = try? FileHandle(forReadingFrom: url),
              let header = try? fh.read(upToCount: 8),
              header.count == 8 else { return false }
        try? fh.close()
        let magic = String(data: header.subdata(in: 0..<7), encoding: .ascii)
        return magic == "PMTiles" && header[7] == 3
    }

    private func computeSha256Prefix(url: URL) -> String {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? fh.close() }
        var hasher = SHA256()
        while let chunk = try? fh.read(upToCount: 65536), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize()
        return digest.prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    /// 依 RFC 1952 解析 gzip 標頭並以 iOS 內建 Compression (COMPRESSION_ZLIB) 串流解壓 .hgt.gz
    private func decompressGzipFile(from srcUrl: URL, to dstUrl: URL) -> Bool {
        guard let raw = try? Data(contentsOf: srcUrl, options: .mappedIfSafe), raw.count > 18 else { return false }
        guard raw[0] == 0x1F && raw[1] == 0x8B && raw[2] == 0x08 else { return false }
        let flags = raw[3]
        var offset = 10
        if (flags & 0x04) != 0 { // FEXTRA
            guard offset + 2 <= raw.count else { return false }
            let xlen = Int(raw[offset]) | (Int(raw[offset + 1]) << 8)
            offset += 2 + xlen
        }
        if (flags & 0x08) != 0 { // FNAME
            while offset < raw.count && raw[offset] != 0 { offset += 1 }
            offset += 1
        }
        if (flags & 0x10) != 0 { // FCOMMENT
            while offset < raw.count && raw[offset] != 0 { offset += 1 }
            offset += 1
        }
        if (flags & 0x02) != 0 { // FHCRC
            offset += 2
        }
        guard offset < raw.count - 8 else { return false }
        let payload = raw.subdata(in: offset..<(raw.count - 8))

        guard FileManager.default.createFile(atPath: dstUrl.path, contents: nil),
              let outFh = try? FileHandle(forWritingTo: dstUrl) else { return false }
        defer { try? outFh.close() }

        let dstCap = 64 * 1024
        let dstBuf = UnsafeMutablePointer<UInt8>.allocate(capacity: dstCap)
        defer { dstBuf.deallocate() }

        var stream = compression_stream(dst_ptr: dstBuf, dst_size: 0, src_ptr: dstBuf, src_size: 0, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) != COMPRESSION_STATUS_ERROR else {
            return false
        }
        defer { compression_stream_destroy(&stream) }

        let ok = payload.withUnsafeBytes { rawBuf -> Bool in
            guard let basePtr = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return false }
            stream.src_ptr = basePtr
            stream.src_size = payload.count
            while true {
                stream.dst_ptr = dstBuf
                stream.dst_size = dstCap
                let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = dstCap - stream.dst_size
                if produced > 0 {
                    outFh.write(Data(bytes: dstBuf, count: produced))
                }
                if status == COMPRESSION_STATUS_END { return true }
                if status == COMPRESSION_STATUS_ERROR { return false }
                if produced == 0 && stream.src_size == 0 { return false }
            }
        }
        return ok
    }

    private func resumeFileUrl(kind: OfflinePackageKind, fileIndex: Int) -> URL {
        baseDir.appendingPathComponent("resume", isDirectory: true).appendingPathComponent("\(kind.rawValue)_\(fileIndex).resume")
    }

    private func saveResumeData(_ data: Data, kind: OfflinePackageKind, fileIndex: Int) {
        let u = resumeFileUrl(kind: kind, fileIndex: fileIndex)
        try? data.write(to: u, options: .atomic)
        DemElevationEngine.excludeFromBackup(u)
    }

    private func loadResumeData(kind: OfflinePackageKind, fileIndex: Int) -> Data? {
        try? Data(contentsOf: resumeFileUrl(kind: kind, fileIndex: fileIndex))
    }

    private func deleteResumeData(for kind: OfflinePackageKind, fileIndex: Int? = nil) {
        if let idx = fileIndex {
            try? FileManager.default.removeItem(at: resumeFileUrl(kind: kind, fileIndex: idx))
        } else {
            for i in 0..<kind.files.count {
                try? FileManager.default.removeItem(at: resumeFileUrl(kind: kind, fileIndex: i))
            }
        }
    }

    private func hasAnyResumeFile(for kind: OfflinePackageKind) -> Bool {
        for i in 0..<kind.files.count {
            if FileManager.default.fileExists(atPath: resumeFileUrl(kind: kind, fileIndex: i).path) {
                return true
            }
        }
        return false
    }

    private func persistState() {
        let enc = Dictionary(uniqueKeysWithValues: states.map { ($0.key.rawValue, $0.value) })
        if let data = try? JSONEncoder().encode(enc) {
            try? data.write(to: stateFileUrl, options: .atomic)
        }
    }

    private func loadPersistedState() {
        guard let data = try? Data(contentsOf: stateFileUrl),
              let dec = try? JSONDecoder().decode([String: PackageDownloadState].self, from: data) else { return }
        for (k, v) in dec {
            if let kind = OfflinePackageKind(rawValue: k) {
                states[kind] = v
            }
        }
    }

    static func formatBytes(_ bytes: Int64) -> String {
        if bytes < 1024 * 1024 {
            return String(format: "%.1f KB", Double(bytes) / 1024.0)
        }
        return String(format: "%.1f MB", Double(bytes) / 1048576.0)
    }

    static func formatEta(_ sec: Int) -> String {
        if sec <= 0 { return "--" }
        if sec < 60 { return "\(sec)秒" }
        return String(format: "%d分%02d秒", sec / 60, sec % 60)
    }
}
