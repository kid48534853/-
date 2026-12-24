import Foundation
import CoreLocation
import CoreMotion
import Combine
import UIKit

final class AppState: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var currentLocation: GeoPoint?
    @Published var currentAccuracyM: Double?
    @Published var followMode: Bool = true
    @Published var followReturnCountdownSec: Int = 0
    @Published var isSatelliteMap: Bool = false

    @Published var savedRoutes: [GpxRoute] = []
    @Published var activeRoute: GpxRoute?
    @Published var activityState: ActivityState = .notStarted
    @Published var liveTrackSegments: [[GeoPoint]] = []
    @Published var liveTrack: [GeoPoint] = []
    @Published var distance3dKm: Double = 0
    @Published var ascentM: Double = 0
    @Published var descentM: Double = 0

    @Published var trailSettings: TrailRunSettings = TrailRunSettings()
    @Published var trailSnapshot: TrailRunSnapshot = TrailRunSnapshot()
    @Published var completedLaps: [LapRecord] = []
    @Published var lastLapBannerText: String?
    @Published var liveCadenceSpm: Int?
    @Published var baroAltitudeM: Double?

    @Published var offRouteEval: OffRouteEvaluation = OffRouteEvaluation(
        status: .onRoute, offRouteDistanceM: 0, nearestPoint: nil, returnBearingDeg: nil,
        completedDistKm: 0, remainingDistKm: 0, remainingAscentM: 0,
        shouldAlertNow: false, shouldNotifyRejoined: false
    )
    @Published var offRouteSettings: OffRouteSettings = OffRouteSettings()
    @Published var showOffRouteBanner: Bool = false

    @Published var reportConfig: SafetyReportConfig = SafetyReportConfig()
    @Published var queuedReports: [QueuedSafetyReport] = []
    @Published var nextAutoReportCountdownSec: Int?
    @Published var toastMessage: String?

    let gpxManager = GpxManager()
    let offRouteDetector = OffRouteDetector()
    let reportService = SafetyReportService()
    let trailEngine = TrailRunEngine()
    let bleManager = BleSensorManager()
    let diagLogger = DiagnosticsLogger()

    private let locationManager = CLLocationManager()
    private let altimeter = CMAltimeter()
    private let pedometer = CMPedometer()
    private var heartbeatTimer: Timer?
    private var cancellables = Set<AnyCancellable>()

    private var sessionId: String = UUID().uuidString
    private var baroBaseGpsAltM: Double?
    private var followDragTimestamp: Date?
    private var lastAutoReportSentAt: Date?
    private let offRouteSettingsKey = "peaklink_offroute_settings"
    private let trailSettingsKey = "peaklink_trail_settings"

    override init() {
        super.init()
        savedRoutes = gpxManager.loadSavedRoutes()
        reportConfig = reportService.loadConfig()
        queuedReports = reportService.loadQueue()
        loadOffRouteSettings()
        loadTrailSettings()

        bleManager.onEvent = { [weak self] evt in
            self?.diagLogger.logEvent(evt)
        }
        bleManager.$lowBatteryAlert
            .compactMap { $0 }
            .sink { [weak self] alert in
                self?.toastMessage = alert
            }
            .store(in: &cancellables)
        bleManager.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        // 啟動時自動恢復未完成越野跑 Session
        if let saved = gpxManager.loadActiveSession(), !saved.trackSegments.flatMap({ $0 }).isEmpty {
            sessionId = saved.sessionId
            liveTrackSegments = saved.trackSegments
            liveTrack = saved.trackSegments.flatMap { $0 }
            activityState = saved.activityState
            trailEngine.restore(from: saved)
            syncSnapshotFromEngine()
            toastMessage = "已恢復未完成活動（\(liveTrack.count) 點・\(completedLaps.count) 圈）"
            diagLogger.logEvent("session_restored:\(liveTrack.count)")
        } else {
            let recovered = gpxManager.loadUnfinishedTrack()
            if !recovered.isEmpty {
                liveTrackSegments = [recovered]
                liveTrack = recovered
                activityState = .recording
                let stats = ElevationAndEpEngine.analyze(routeName: "Live", rawPoints: recovered)
                distance3dKm = stats.distance3dKm
                ascentM = stats.ascentM
                descentM = stats.descentM
                toastMessage = "已恢復未完成軌跡（\(recovered.count) 點）"
            }
        }

        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = 2
        locationManager.allowsBackgroundLocationUpdates = true
        locationManager.pausesLocationUpdatesAutomatically = false
        locationManager.requestWhenInUseAuthorization()
        locationManager.startUpdatingLocation()

        startMotionSensors()
        startHeartbeatTimer()
    }

    private func startMotionSensors() {
        if CMAltimeter.isRelativeAltitudeAvailable() {
            altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, _ in
                guard let self = self, let d = data else { return }
                let relM = d.relativeAltitude.doubleValue
                if let base = self.baroBaseGpsAltM {
                    self.baroAltitudeM = base + relM
                } else if let gpsAlt = self.currentLocation?.ele {
                    self.baroBaseGpsAltM = gpsAlt - relM
                    self.baroAltitudeM = gpsAlt
                }
            }
        }

        if CMPedometer.isCadenceAvailable() {
            pedometer.startUpdates(from: Date()) { [weak self] data, _ in
                guard let self = self, let d = data else { return }
                DispatchQueue.main.async {
                    if let cad = d.currentCadence {
                        // iOS 回傳每秒步數，乘以 60 轉為每分鐘步頻 (spm)
                        self.liveCadenceSpm = max(0, Int((cad.doubleValue * 60.0).rounded()))
                    }
                }
            }
        }
    }

    private func startHeartbeatTimer() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.handleOneSecondTick()
        }
    }

    private func handleOneSecondTick() {
        let now = Date()
        let nowSec = now.timeIntervalSince1970

        // 1. BLE 感測器逾時檢查
        bleManager.checkStaleness(now: now)

        // 2. 地圖拖曳後 10 秒自動回歸跟隨模式
        if !followMode, let dragTime = followDragTimestamp {
            let elapsed = now.timeIntervalSince(dragTime)
            let remain = max(0, 10 - Int(elapsed.rounded(.down)))
            followReturnCountdownSec = remain
            if elapsed >= 10.0 {
                followMode = true
                followDragTimestamp = nil
                followReturnCountdownSec = 0
                diagLogger.logEvent("follow_auto_resume_10s")
            }
        } else {
            followReturnCountdownSec = 0
        }

        // 3. 越野跑核心每秒運算
        if activityState == .recording || activityState == .autoPaused || activityState == .paused {
            let altVal = baroAltitudeM ?? currentLocation?.ele
            let altSrc = baroAltitudeM != nil ? "barometer" : "gps"
            let res = trailEngine.tick(
                nowSec: nowSec,
                state: activityState,
                point: currentLocation,
                rawAltM: altVal,
                altSource: altSrc,
                gpsAccuracyM: currentAccuracyM,
                cadenceSpm: liveCadenceSpm,
                heartRateBpm: bleManager.liveHeartRateBpm
            )

            let prevState = activityState
            if res.newState != prevState {
                activityState = res.newState
                if res.newState == .recording && prevState == .autoPaused {
                    liveTrackSegments.append([])
                    toastMessage = "▶ 自動恢復記錄"
                    diagLogger.logEvent("auto_resume")
                } else if res.newState == .autoPaused {
                    toastMessage = "⏸ 自動暫停"
                    diagLogger.logEvent("auto_pause")
                }
            }

            if res.shouldSaveTrack, let pt = currentLocation {
                var savePt = pt
                if let a = altVal { savePt.ele = a }
                if liveTrackSegments.isEmpty { liveTrackSegments.append([]) }
                liveTrackSegments[liveTrackSegments.count - 1].append(savePt)
                liveTrack.append(savePt)
            }

            if let lap = res.triggeredLap {
                showLapBanner(lap, isAuto: true)
                diagLogger.logEvent("auto_lap_\(lap.lapNumber)")
            }

            syncSnapshotFromEngine()
            if res.shouldSaveTrack || res.triggeredLap != nil || res.newState != prevState || (trailSnapshot.elapsedTimeSec % 10 == 0) {
                persistCurrentSession()
            }

            diagLogger.logTick(
                state: activityState,
                point: currentLocation,
                accuracyM: currentAccuracyM,
                snapshot: trailSnapshot,
                heartRate: bleManager.liveHeartRateBpm,
                cadence: liveCadenceSpm,
                temperature: bleManager.liveTemperatureC,
                trackSaved: res.shouldSaveTrack,
                reason: res.reason
            )
        }

        // 4. 定時報平安排程（僅在設定開啟且有設定 LINE 時運作）
        if reportConfig.autoReportEnabled && reportConfig.isConfigured && activityState == .recording {
            let intervalSec = max(60, reportConfig.autoReportIntervalMin * 60)
            if lastAutoReportSentAt == nil {
                lastAutoReportSentAt = now
            }
            let elapsed = Int(now.timeIntervalSince(lastAutoReportSentAt ?? now))
            nextAutoReportCountdownSec = max(0, intervalSec - elapsed)
            if elapsed >= intervalSec {
                lastAutoReportSentAt = now
                triggerScheduledSafetyReport()
            }
        } else {
            nextAutoReportCountdownSec = nil
        }
    }

    private func triggerScheduledSafetyReport() {
        Task {
            let loc = currentLocation
            let weather: WeatherInfo
            if let l = loc {
                weather = await reportService.fetchWeather(lat: l.lat, lon: l.lon)
            } else {
                weather = WeatherInfo()
            }
            let built = reportService.buildMessage(
                template: .safeMoving,
                customText: String(
                    format: "【定時自動回報】3D %.2f km · 爬升 +%.0fm · EP %.2f",
                    distance3dKm, ascentM, trailSnapshot.totalEp
                ),
                location: loc,
                accuracyM: currentAccuracyM,
                weather: weather
            )
            let result = await sendReportToAll(reportId: built.reportId, isEmergency: false, text: built.text)
            await MainActor.run {
                self.toastMessage = "定時回報：\(result)"
                self.diagLogger.logEvent("auto_safety_report:\(result)")
            }
        }
    }

    func onMapManualDrag() {
        if followMode {
            followMode = false
        }
        followDragTimestamp = Date()
        followReturnCountdownSec = 10
    }

    func recenterFollowMode() {
        followMode = true
        followDragTimestamp = nil
        followReturnCountdownSec = 0
    }

    func toggleRecording() {
        let nowSec = Date().timeIntervalSince1970
        let altVal = baroAltitudeM ?? currentLocation?.ele
        if activityState == .recording || activityState == .autoPaused {
            activityState = .paused
            trailEngine.clearRollingWindowsOnPause()
            persistCurrentSession()
            diagLogger.logEvent("manual_pause")
            toastMessage = "已手動暫停"
        } else if activityState == .paused {
            activityState = .recording
            liveTrackSegments.append([])
            trailEngine.onResume(nowSec: nowSec, currentPoint: currentLocation, altM: altVal)
            persistCurrentSession()
            diagLogger.logEvent("manual_resume")
            toastMessage = "繼續記錄（新軌跡段）"
        } else {
            sessionId = UUID().uuidString
            trailEngine.reset()
            liveTrack = []
            liveTrackSegments = [[]]
            distance3dKm = 0; ascentM = 0; descentM = 0
            completedLaps = []
            baroBaseGpsAltM = nil
            lastAutoReportSentAt = Date()
            activityState = .recording
            offRouteDetector.resetSessionDisable()
            if let cur = currentLocation {
                liveTrackSegments[0].append(cur)
                liveTrack.append(cur)
                trailEngine.onResume(nowSec: nowSec, currentPoint: cur, altM: altVal)
            }
            syncSnapshotFromEngine()
            persistCurrentSession()
            diagLogger.logEvent("activity_start")
            toastMessage = "開始越野跑記錄"
        }
    }

    func triggerManualLap() {
        guard activityState == .recording || activityState == .autoPaused || activityState == .paused else {
            toastMessage = "請先開始記錄"
            return
        }
        let lap = trailEngine.finishCurrentLap()
        syncSnapshotFromEngine()
        showLapBanner(lap, isAuto: false)
        persistCurrentSession()
        diagLogger.logEvent("manual_lap_\(lap.lapNumber)")
    }

    private func showLapBanner(_ lap: LapRecord, isAuto: Bool) {
        let prefix = isAuto ? "自動單圈" : "手動單圈"
        let ephStr = lap.eph.map { String(format: "%.1f", $0) } ?? "--"
        lastLapBannerText = String(
            format: "%@ #%d · %.2f km · EP %.2f · EPh %@",
            prefix, lap.lapNumber, lap.distance3dM / 1000.0, lap.ep, ephStr
        )
        toastMessage = lastLapBannerText
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) { [weak self] in
            if self?.lastLapBannerText?.contains("#\(lap.lapNumber)") == true {
                self?.lastLapBannerText = nil
            }
        }
    }

    func stopAndSaveTrack() {
        guard liveTrack.count >= 2 else {
            activityState = .notStarted
            liveTrack = []
            liveTrackSegments = []
            trailEngine.reset()
            syncSnapshotFromEngine()
            gpxManager.saveActiveSession(nil)
            gpxManager.saveUnfinishedTrack([])
            toastMessage = "軌跡點數不足，未儲存"
            return
        }

        // 若最後一圈有進行中資料，一併結算
        if trailEngine.snapshot.currentLapDist3dM >= 10 || trailEngine.snapshot.currentLapMovingSec >= 10 {
            _ = trailEngine.finishCurrentLap()
            syncSnapshotFromEngine()
        }

        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd_HHmm"
        let route = GpxRoute(
            id: sessionId,
            name: "越野跑 \(fmt.string(from: Date()))",
            points: liveTrack,
            distanceKm: distance3dKm,
            ascentM: ascentM,
            descentM: descentM,
            isRecorded: true,
            createdAtMs: Int64(Date().timeIntervalSince1970 * 1000),
            trackSegments: liveTrackSegments.filter { !$0.isEmpty },
            laps: completedLaps.sorted { $0.lapNumber < $1.lapNumber },
            activityType: "trail_run",
            totalEp: trailSnapshot.totalEp,
            totalEph: trailSnapshot.totalEph,
            gapModel: TrailRunEngine.gapModelVersion
        )
        savedRoutes.insert(route, at: 0)
        gpxManager.saveRoutes(savedRoutes)
        liveTrack = []
        liveTrackSegments = []
        trailEngine.reset()
        completedLaps = []
        syncSnapshotFromEngine()
        gpxManager.saveActiveSession(nil)
        gpxManager.saveUnfinishedTrack([])
        activityState = .notStarted
        diagLogger.logEvent("activity_saved:\(route.name)")
        toastMessage = "已儲存越野跑：\(route.name)"
    }

    private func syncSnapshotFromEngine() {
        trailSnapshot = trailEngine.snapshot
        completedLaps = trailEngine.completedLaps
        distance3dKm = trailSnapshot.distance3dM / 1000.0
        ascentM = trailSnapshot.ascentM
        descentM = trailSnapshot.descentM
    }

    private func persistCurrentSession() {
        let s = PersistedTrailSession(
            sessionId: sessionId,
            activityState: activityState,
            trackSegments: liveTrackSegments,
            laps: completedLaps,
            elapsedTimeSec: trailSnapshot.elapsedTimeSec,
            movingTimeSec: trailSnapshot.movingTimeSec,
            pausedTimeSec: trailSnapshot.pausedTimeSec,
            distance2dM: trailSnapshot.distance2dM,
            distance3dM: trailSnapshot.distance3dM,
            equivalentFlatDistanceM: trailSnapshot.equivalentFlatDistanceM,
            ascentM: trailSnapshot.ascentM,
            descentM: trailSnapshot.descentM,
            currentLapNumber: trailSnapshot.currentLapNumber,
            currentLapElapsedSec: trailSnapshot.currentLapElapsedSec,
            currentLapMovingSec: trailSnapshot.currentLapMovingSec,
            currentLapDist2dM: trailSnapshot.currentLapDist2dM,
            currentLapDist3dM: trailSnapshot.currentLapDist3dM,
            currentLapEqFlatDistM: trailSnapshot.currentLapEqFlatDistM,
            currentLapAscentM: trailSnapshot.currentLapAscentM,
            currentLapDescentM: trailSnapshot.currentLapDescentM,
            savedAtMs: Int64(Date().timeIntervalSince1970 * 1000)
        )
        gpxManager.saveActiveSession(s)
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

    func updateTrailSettings(_ s: TrailRunSettings) {
        trailSettings = s
        trailEngine.settings = s
        if let data = try? JSONEncoder().encode(s) {
            UserDefaults.standard.set(data, forKey: trailSettingsKey)
        }
    }

    private func loadTrailSettings() {
        if let data = UserDefaults.standard.data(forKey: trailSettingsKey),
           let s = try? JSONDecoder().decode(TrailRunSettings.self, from: data) {
            trailSettings = s
            trailEngine.settings = s
        } else {
            trailEngine.settings = trailSettings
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
}
