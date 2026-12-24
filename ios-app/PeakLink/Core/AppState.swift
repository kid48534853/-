import Foundation
import CoreLocation
import CoreBluetooth
import UIKit

final class AppState: NSObject, ObservableObject, CLLocationManagerDelegate, CBCentralManagerDelegate {
    @Published var currentLocation: GeoPoint?
    @Published var currentAccuracyM: Double?
    @Published var followMode: Bool = true
    @Published var isSatelliteMap: Bool = false

    @Published var savedRoutes: [GpxRoute] = []
    @Published var activeRoute: GpxRoute?
    @Published var activityState: ActivityState = .notStarted
    @Published var liveTrack: [GeoPoint] = []
    @Published var distance3dKm: Double = 0
    @Published var ascentM: Double = 0
    @Published var descentM: Double = 0

    @Published var offRouteEval: OffRouteEvaluation = OffRouteEvaluation(
        status: .onRoute, offRouteDistanceM: 0, nearestPoint: nil, returnBearingDeg: nil,
        completedDistKm: 0, remainingDistKm: 0, remainingAscentM: 0,
        shouldAlertNow: false, shouldNotifyRejoined: false
    )
    @Published var offRouteSettings: OffRouteSettings = OffRouteSettings()
    @Published var showOffRouteBanner: Bool = false

    @Published var bleDevices: [DiscoveredBleDevice] = []
    @Published var isScanningBle: Bool = false
    @Published var bleStatusText: String = "尚未掃描藍牙裝置"

    @Published var reportConfig: SafetyReportConfig = SafetyReportConfig()
    @Published var queuedReports: [QueuedSafetyReport] = []
    @Published var toastMessage: String?

    let gpxManager = GpxManager()
    let offRouteDetector = OffRouteDetector()
    let reportService = SafetyReportService()

    private let locationManager = CLLocationManager()
    private var centralManager: CBCentralManager?
    private let offRouteSettingsKey = "peaklink_offroute_settings"

    override init() {
        super.init()
        savedRoutes = gpxManager.loadSavedRoutes()
        reportConfig = reportService.loadConfig()
        queuedReports = reportService.loadQueue()
        loadOffRouteSettings()

        // 啟動時自動恢復未完成軌跡
        let recovered = gpxManager.loadUnfinishedTrack()
        if !recovered.isEmpty {
            liveTrack = recovered
            activityState = .recording
            recomputeLiveStats()
            toastMessage = "已恢復未完成軌跡（\(recovered.count) 點）"
        }

        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = 3
        locationManager.allowsBackgroundLocationUpdates = true
        locationManager.pausesLocationUpdatesAutomatically = false
        locationManager.requestWhenInUseAuthorization()
        locationManager.startUpdatingLocation()
    }

    func toggleRecording() {
        if activityState == .recording {
            activityState = .paused
        } else if activityState == .paused {
            activityState = .recording
        } else {
            liveTrack = []
            distance3dKm = 0; ascentM = 0; descentM = 0
            activityState = .recording
            offRouteDetector.resetSessionDisable()
            if let cur = currentLocation {
                liveTrack.append(cur)
                gpxManager.saveUnfinishedTrack(liveTrack)
            }
        }
    }

    func stopAndSaveTrack() {
        guard liveTrack.count >= 2 else {
            activityState = .notStarted
            liveTrack = []
            gpxManager.saveUnfinishedTrack([])
            toastMessage = "軌跡點數不足，未儲存"
            return
        }
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd_HHmm"
        let stats = ElevationAndEpEngine.analyze(routeName: "PeakLink iOS", rawPoints: liveTrack)
        let route = GpxRoute(
            id: UUID().uuidString,
            name: "iOS 軌跡 \(fmt.string(from: Date()))",
            points: liveTrack,
            distanceKm: stats.distance3dKm,
            ascentM: stats.ascentM,
            descentM: stats.descentM,
            isRecorded: true,
            createdAtMs: Int64(Date().timeIntervalSince1970 * 1000)
        )
        savedRoutes.insert(route, at: 0)
        gpxManager.saveRoutes(savedRoutes)
        liveTrack = []
        gpxManager.saveUnfinishedTrack([])
        activityState = .notStarted
        toastMessage = "已儲存軌跡：\(route.name)"
    }

    func selectActiveRoute(_ route: GpxRoute?) {
        activeRoute = route
        if let r = route {
            offRouteDetector.setRoute(id: r.id, points: r.points)
            offRouteDetector.resetSessionDisable()
        } else {
            offRouteDetector.clearRoute()
            showOffRouteBanner = false
        }
    }

    func importGpx(from url: URL) -> GpxRoute? {
        guard let route = gpxManager.importGpx(from: url) else {
            toastMessage = "無法解析此 GPX 檔案"
            return nil
        }
        savedRoutes.insert(route, at: 0)
        gpxManager.saveRoutes(savedRoutes)
        toastMessage = "已匯入：\(route.name)"
        return route
    }

    func deleteRoute(_ route: GpxRoute) {
        savedRoutes.removeAll { $0.id == route.id }
        if activeRoute?.id == route.id { selectActiveRoute(nil) }
        gpxManager.saveRoutes(savedRoutes)
    }

    func updateOffRouteSettings(_ s: OffRouteSettings) {
        offRouteSettings = s
        offRouteDetector.settings = s
        if let data = try? JSONEncoder().encode(s) {
            UserDefaults.standard.set(data, forKey: offRouteSettingsKey)
        }
        if !s.enabled { showOffRouteBanner = false }
    }

    private func loadOffRouteSettings() {
        if let data = UserDefaults.standard.data(forKey: offRouteSettingsKey),
           let s = try? JSONDecoder().decode(OffRouteSettings.self, from: data) {
            offRouteSettings = s
            offRouteDetector.settings = s
        }
    }

    func saveReportConfig(_ cfg: SafetyReportConfig) {
        reportConfig = cfg
        reportService.saveConfig(cfg)
    }

    func sendReportToAll(reportId: String, isEmergency: Bool, text: String) async -> String {
        let targets = reportConfig.activeRecipients
        guard reportConfig.isConfigured else { return "請先設定 LINE 中繼網址與收件者" }
        var ok = 0
        var queued = 0
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

        for r in targets {
            let (success, _) = await reportService.sendToRelay(
                config: reportConfig, to: r.targetId, reportId: reportId, isEmergency: isEmergency, text: text
            )
            if success {
                ok += 1
            } else {
                let item = QueuedSafetyReport(
                    reportId: reportId, targetId: r.targetId, targetName: r.name,
                    isEmergency: isEmergency, originalText: text, originalCreatedAtMs: nowMs
                )
                await MainActor.run {
                    if !self.queuedReports.contains(where: { $0.id == item.id }) {
                        self.queuedReports.append(item)
                        self.reportService.saveQueue(self.queuedReports)
                    }
                }
                queued += 1
            }
        }
        return queued == 0 ? "已送達全部 \(ok) 個目標" : "已送達 \(ok) 個、排入離線補送 \(queued) 個"
    }

    func flushQueue() async -> String {
        let items = queuedReports
        guard !items.isEmpty else { return "沒有待補送的訊息" }
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var sent = 0
        var remaining: [QueuedSafetyReport] = []

        for var item in items {
            let origDate = fmt.string(from: Date(timeIntervalSince1970: Double(item.originalCreatedAtMs) / 1000))
            let nowDate = fmt.string(from: Date())
            let delayed = "⏳【離線補送】\n原回報時間：\(origDate)\n補送時間：\(nowDate)\n\n\(item.originalText)"
            let (ok, _) = await reportService.sendToRelay(
                config: reportConfig, to: item.targetId, reportId: item.reportId,
                isEmergency: item.isEmergency, text: delayed
            )
            if ok {
                sent += 1
            } else {
                item.retryCount += 1
                remaining.append(item)
            }
        }
        await MainActor.run {
            self.queuedReports = remaining
            self.reportService.saveQueue(remaining)
        }
        return "補送成功 \(sent) 筆，尚待補送 \(remaining.count) 筆"
    }

    private func recomputeLiveStats() {
        let stats = ElevationAndEpEngine.analyze(routeName: "Live", rawPoints: liveTrack)
        distance3dKm = stats.distance3dKm
        ascentM = stats.ascentM
        descentM = stats.descentM
    }

    // MARK: CLLocationManagerDelegate
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last, loc.horizontalAccuracy >= 0 else { return }
        let gp = GeoPoint(
            lat: loc.coordinate.latitude,
            lon: loc.coordinate.longitude,
            ele: loc.verticalAccuracy >= 0 ? loc.altitude : nil,
            timeMs: Int64(loc.timestamp.timeIntervalSince1970 * 1000)
        )
        currentLocation = gp
        currentAccuracyM = loc.horizontalAccuracy

        if activityState == .recording {
            if let last = liveTrack.last {
                if last.distanceMeters(to: gp) >= 4.0 {
                    liveTrack.append(gp)
                    gpxManager.saveUnfinishedTrack(liveTrack)
                    recomputeLiveStats()
                }
            } else {
                liveTrack.append(gp)
                gpxManager.saveUnfinishedTrack(liveTrack)
            }
        }

        if activeRoute != nil {
            let eval = offRouteDetector.evaluate(curPos: gp, accuracyMeters: loc.horizontalAccuracy, activityState: activityState)
            offRouteEval = eval
            if eval.status == .confirmed || eval.status == .returning {
                showOffRouteBanner = true
                if eval.shouldAlertNow && offRouteSettings.phoneVibrate {
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                }
            } else if eval.status == .rejoined && eval.shouldNotifyRejoined {
                showOffRouteBanner = false
                toastMessage = "✓ 已回到規劃路徑"
            } else if eval.status == .onRoute || eval.status == .disabled {
                showOffRouteBanner = false
            }
        }
    }

    // MARK: BLE 掃描（尋找附近 Garmin fēnix 手錶與感測器）
    func toggleBleScan() {
        if centralManager == nil {
            centralManager = CBCentralManager(delegate: self, queue: nil)
            bleStatusText = "正在初始化藍牙..."
            return
        }
        guard let cm = centralManager, cm.state == .poweredOn else {
            bleStatusText = "請先開啟 iPhone 藍牙"
            return
        }
        if isScanningBle {
            cm.stopScan()
            isScanningBle = false
            bleStatusText = "已停止掃描（共 \(bleDevices.count) 個裝置）"
        } else {
            bleDevices = []
            isScanningBle = true
            bleStatusText = "正在掃描 Garmin 手錶與 BLE 感測器..."
            cm.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn {
            bleStatusText = "藍牙已就緒，可點選開始掃描"
        } else {
            bleStatusText = "藍牙未開啟或未授權"
            isScanningBle = false
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = peripheral.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? "未知裝置"
        let isGarmin = name.lowercased().contains("garmin") || name.lowercased().contains("fenix") || name.lowercased().contains("hrm")
        let item = DiscoveredBleDevice(id: peripheral.identifier, name: name, rssi: RSSI.intValue, isGarminLikely: isGarmin)
        if let idx = bleDevices.firstIndex(where: { $0.id == item.id }) {
            bleDevices[idx] = item
        } else {
            bleDevices.append(item)
            bleDevices.sort { ($0.isGarminLikely ? 0 : 1) < ($1.isGarminLikely ? 0 : 1) }
        }
    }
}
