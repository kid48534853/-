import Foundation
import CoreLocation
import CoreMotion
import MapKit
import Combine
import AudioToolbox
import UIKit

final class AppState: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var currentLocation: GeoPoint?
    @Published var currentAccuracyM: Double?
    @Published var followMode: Bool = true
    @Published var followReturnCountdownSec: Int = 0
    @Published var recenterTrigger: Int = 0
    @Published var mapCameraMode: MapCameraMode = .following
    @Published var is3DMapMode: Bool = false
    @Published var showHillshade3D: Bool = true
    @Published var baiyueSettings: BaiyueStyleSettings = BaiyueStyleSettings()
    @Published var routeVisualSettings: RouteVisualSettings = RouteVisualSettings()
    @Published var mapOrientationMode: MapOrientationMode = .northUp
    @Published var currentMapHeadingDeg: Double = 0
    @Published var smoothedHeadingDeg: Double?
    @Published var headingSource: HeadingSource = .none
    @Published var isLocationUncertain: Bool = true
    @Published var memoryWarningTick: Int = 0
    // 刻意不設為 @Published，避免 regionDidChangeAnimated → SwiftUI 重繪 → updateUIView 的無限回饋迴圈
    var latestMapRegion: MKCoordinateRegion = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 23.85, longitude: 121.05),
        span: MKCoordinateSpan(latitudeDelta: 0.4, longitudeDelta: 0.4)
    )

    @Published var activityMode: AppActivityMode = .trailRun
    @Published var savedRoutes: [GpxRoute] = []
    @Published var activeRoute: GpxRoute?
    @Published var activityState: ActivityState = .notStarted
    @Published var liveTrackSegments: [[GeoPoint]] = []
    @Published var liveTrack: [GeoPoint] = []
    @Published var distance3dKm: Double = 0
    @Published var ascentM: Double = 0
    @Published var descentM: Double = 0

    @Published var trailSettings: TrailRunSettings = AppActivityMode.trailRun.defaultSettings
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
    let offlineMapManager = OfflineMapManager()
    let routePlanner = RoutePlannerEngine()
    let watchBridge = GarminWatchBridge()
    let mapDiag = MapDiagnosticsMonitor()
    let demEngine = DemElevationEngine()
    let packageDownloader = OfflinePackageDownloader()
    let pmTilesServer = LocalPmTilesServer()
    lazy var offlineRouter = OfflinePmtilesRouter(demEngine: demEngine)
    let headingEngine = HeadingEngine()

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
    private let activityModeKey = "peaklink_activity_mode"
    private let showHillshadeKey = "peaklink_show_hillshade_3d"
    private let baiyueSettingsKey = "peaklink_baiyue_settings"
    private let routeVisualSettingsKey = "peaklink_route_visual_settings"
    private let orientationModeKey = "peaklink_map_orientation_mode"

    override init() {
        super.init()
        savedRoutes = gpxManager.loadSavedRoutes()
        reportConfig = reportService.loadConfig()
        queuedReports = reportService.loadQueue()
        loadOffRouteSettings()

        if let raw = UserDefaults.standard.string(forKey: activityModeKey),
           let mode = AppActivityMode(rawValue: raw) {
            activityMode = mode
        }
        loadModeSettings(for: activityMode)
        routePlanner.profile = activityMode == .trailRun ? .trailRun : .hiking

        bleManager.onEvent = { [weak self] evt in
            self?.diagLogger.logEvent(evt)
        }
        watchBridge.onEvent = { [weak self] evt in
            self?.diagLogger.logEvent(evt)
        }
        watchBridge.onTelemetryReceived = { [weak self] pkt in
            self?.applyWatchPacketIfActive(pkt)
        }
        if UserDefaults.standard.object(forKey: showHillshadeKey) != nil {
            showHillshade3D = UserDefaults.standard.bool(forKey: showHillshadeKey)
        }
        if let data = UserDefaults.standard.data(forKey: baiyueSettingsKey),
           let s = try? JSONDecoder().decode(BaiyueStyleSettings.self, from: data) {
            baiyueSettings = s
        }
        if let data = UserDefaults.standard.data(forKey: routeVisualSettingsKey),
           let s = try? JSONDecoder().decode(RouteVisualSettings.self, from: data) {
            routeVisualSettings = s
        }
        if let raw = UserDefaults.standard.string(forKey: orientationModeKey),
           let om = MapOrientationMode(rawValue: raw) {
            mapOrientationMode = om
        }
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.memoryWarningTick += 1
            self?.mapDiag.logDownloadEvent(stage: "memory_warning", fileName: "tile_cache", detail: "released_rebuildable_cache")
        }
        offlineMapManager.onDownloadEvent = { [weak self] stage, file, doneBytes, totalBytes, errCode, detail in
            self?.mapDiag.logDownloadEvent(stage: stage, fileName: file, downloadedBytes: doneBytes, totalBytes: totalBytes, errorCode: errCode, detail: detail)
        }
        packageDownloader.onDiagEvent = { [weak self] stage, file, doneBytes, totalBytes, errCode, detail in
            self?.mapDiag.logDownloadEvent(stage: stage, fileName: file, downloadedBytes: doneBytes, totalBytes: totalBytes, errorCode: errCode, detail: detail)
        }
        packageDownloader.onDemUpdated = { [weak self] in
            self?.demEngine.invalidateCache()
            self?.objectWillChange.send()
        }
        packageDownloader.onPmTilesUpdated = { [weak self] in
            self?.startPmTilesIfInstalled()
        }
        routePlanner.offlineRouter = offlineRouter
        startPmTilesIfInstalled()
        mapDiag.startDisplayLink()
        bleManager.$lowBatteryAlert
            .compactMap { $0 }
            .sink { [weak self] alert in
                self?.toastMessage = alert
            }
            .store(in: &cancellables)

        Publishers.MergeMany(
            bleManager.objectWillChange.eraseToAnyPublisher(),
            offlineMapManager.objectWillChange.eraseToAnyPublisher(),
            routePlanner.objectWillChange.eraseToAnyPublisher(),
            watchBridge.objectWillChange.eraseToAnyPublisher(),
            mapDiag.objectWillChange.eraseToAnyPublisher(),
            packageDownloader.objectWillChange.eraseToAnyPublisher(),
            pmTilesServer.objectWillChange.eraseToAnyPublisher()
        )
        .sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        .store(in: &cancellables)

        // 啟動時自動恢復未完成 Session
        if let saved = gpxManager.loadActiveSession(), !saved.trackSegments.flatMap({ $0 }).isEmpty {
            sessionId = saved.sessionId
            activityMode = saved.activityMode ?? .trailRun
            loadModeSettings(for: activityMode)
            liveTrackSegments = saved.trackSegments
            liveTrack = saved.trackSegments.flatMap { $0 }
            activityState = saved.activityState
            trailEngine.restore(from: saved)
            syncSnapshotFromEngine()
            toastMessage = "已恢復未完成\(activityMode.label)（\(liveTrack.count) 點・\(completedLaps.count) 圈）"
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
        if CLLocationManager.headingAvailable() {
            locationManager.headingFilter = 2
            locationManager.startUpdatingHeading()
        }

        startMotionSensors()
        startHeartbeatTimer()
    }

    // MARK: 雙模式切換（各自獨立保存設定）
    func switchActivityMode(_ mode: AppActivityMode) {
        if activityState == .recording || activityState.isPausedState {
            toastMessage = "⚠ 記錄進行中不可混用模式，請先存檔結束"
            return
        }
        activityMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: activityModeKey)
        loadModeSettings(for: mode)
        routePlanner.profile = mode == .trailRun ? .trailRun : .hiking
        diagLogger.logEvent("mode_switch:\(mode.rawValue)")
        toastMessage = "已切換為「\(mode.label)」模式"
    }

    func startPmTilesIfInstalled() {
        let url = packageDownloader.pmTilesFileUrl
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        pmTilesServer.start(pmTilesUrl: url)
        offlineRouter.attachReader(pmTilesServer.reader)
        if offlineMapManager.layerMode == .rudyMap {
            offlineMapManager.setLayerMode(.rudyVector)
        }
        mapDiag.logDownloadEvent(stage: "pmtiles_ready", fileName: url.lastPathComponent, detail: "offline_vector_and_router_active")
    }

    func setShowHillshade3D(_ enabled: Bool) {
        showHillshade3D = enabled
        UserDefaults.standard.set(enabled, forKey: showHillshadeKey)
    }

    func updateBaiyueSettings(_ s: BaiyueStyleSettings) {
        baiyueSettings = s
        if let data = try? JSONEncoder().encode(s) {
            UserDefaults.standard.set(data, forKey: baiyueSettingsKey)
        }
    }

    func updateRouteVisualSettings(_ s: RouteVisualSettings) {
        routeVisualSettings = s
        if let data = try? JSONEncoder().encode(s) {
            UserDefaults.standard.set(data, forKey: routeVisualSettingsKey)
        }
    }

    func setMapOrientationMode(_ mode: MapOrientationMode) {
        mapOrientationMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: orientationModeKey)
        if mode == .courseUp {
            followMode = true
            recenterTrigger += 1
        } else if mode == .northUp {
            recenterTrigger += 1
        }
        diagLogger.logEvent("orientation_mode:\(mode.rawValue)")
    }

    func cycleMapOrientationMode() {
        switch mapOrientationMode {
        case .northUp: setMapOrientationMode(.courseUp)
        case .courseUp: setMapOrientationMode(.freeRotate)
        case .freeRotate: setMapOrientationMode(.northUp)
        }
    }

    func updateObservedMapHeading(_ deg: Double) {
        let norm = HeadingEngine.normalize(deg)
        if abs(HeadingEngine.shortestAngleDelta(from: currentMapHeadingDeg, to: norm)) >= 3.0 {
            DispatchQueue.main.async {
                self.currentMapHeadingDeg = norm
            }
        }
    }

    func handleIncomingUrl(_ url: URL) {
        watchBridge.handleOpenUrl(url)
    }

    private func applyWatchPacketIfActive(_ pkt: WatchPacketPayload) {
        if let lat = pkt.lat, let lon = pkt.lon, (lat != 0 || lon != 0) {
            let gp = GeoPoint(lat: lat, lon: lon, ele: pkt.alt)
            currentLocation = gp
            currentAccuracyM = pkt.gps_accuracy ?? 5.0
            if activityState == .recording {
                if liveTrackSegments.isEmpty { liveTrackSegments = [[]] }
                if let last = liveTrack.last {
                    if last.distanceMeters(to: gp) >= 4.0 {
                        liveTrackSegments[liveTrackSegments.count - 1].append(gp)
                        liveTrack.append(gp)
                    }
                } else {
                    liveTrackSegments[liveTrackSegments.count - 1].append(gp)
                    liveTrack.append(gp)
                }
            }
            if activeRoute != nil {
                let eval = offRouteDetector.evaluate(curPos: gp, accuracyMeters: currentAccuracyM, activityState: activityState)
                offRouteEval = eval
                if eval.status == .confirmed || eval.status == .returning {
                    showOffRouteBanner = true
                    if eval.shouldAlertNow {
                        if offRouteSettings.phoneVibrate { UINotificationFeedbackGenerator().notificationOccurred(.error) }
                        if offRouteSettings.phoneSound { AudioServicesPlaySystemSound(1005) }
                    }
                } else if eval.status == .rejoined && eval.shouldNotifyRejoined {
                    showOffRouteBanner = false
                    toastMessage = "✓ 已回到規劃路徑"
                } else if eval.status == .onRoute || eval.status == .disabled {
                    showOffRouteBanner = false
                }
            }
        }
        // 以手錶回傳的 3D 權威數據直接更新顯示（不重複用手機公式覆蓋）
        if let d3 = pkt.distance_3d { trailSnapshot.distance3dM = d3; distance3dKm = d3 / 1000.0 }
        if let d2 = pkt.distance_2d { trailSnapshot.distance2dM = d2 }
        if let asc = pkt.ascent { trailSnapshot.ascentM = asc; ascentM = asc }
        if let dsc = pkt.descent { trailSnapshot.descentM = dsc; descentM = dsc }
        if let alt = pkt.alt {
            trailSnapshot.altitudeM = alt
            if pkt.altitude_source == "barometer" { baroAltitudeM = alt }
        }
        if let s3 = pkt.speed_3d { trailSnapshot.speed3dMps = s3 }
        if let p3 = pkt.pace_3d_current_sec_per_km { trailSnapshot.pace3dCurrentSecPerKm = p3 }
        if let pa3 = pkt.pace_3d_average_sec_per_km { trailSnapshot.pace3dAverageSecPerKm = pa3 }
        if let g = pkt.gap_current_sec_per_km { trailSnapshot.gapCurrentSecPerKm = g }
        if let gr = pkt.gap_rolling_sec_per_km { trailSnapshot.gapRollingSecPerKm = gr }
        if let ga = pkt.gap_average_sec_per_km { trailSnapshot.gapAverageSecPerKm = ga }
        if let grd = pkt.grade_percent { trailSnapshot.gradePercent = grd }
        if let ep = pkt.total_EP { trailSnapshot.totalEp = ep }
        if let eph = pkt.total_Eph { trailSnapshot.totalEph = eph }
        if let et = pkt.elapsed_time { trailSnapshot.elapsedTimeSec = et }
        if let mt = pkt.moving_time { trailSnapshot.movingTimeSec = mt }
        if let pt = pkt.paused_time { trailSnapshot.pausedTimeSec = pt }
        if let ln = pkt.lap_number { trailSnapshot.currentLapNumber = ln }
        if let lep = pkt.lap_EP { trailSnapshot.currentLapEp = lep }
        if let leph = pkt.lap_Eph { trailSnapshot.currentLapEph = leph }
        if let cad = pkt.cadence { liveCadenceSpm = cad }
        if let hr = pkt.heart_rate, bleManager.liveHeartRateBpm == nil {
            bleManager.liveHeartRateBpm = hr
            bleManager.hrSourceLabel = "Garmin 手錶"
        }
        if let tmp = pkt.temperature, bleManager.liveTemperatureC == nil {
            bleManager.liveTemperatureC = tmp
            bleManager.tempSourceLabel = "Garmin 手錶"
        }
        if let st = pkt.state {
            if st == "recording" { activityState = .recording }
            else if st == "auto_paused" { activityState = .autoPaused }
            else if st == "manual_paused" { activityState = .paused }
        }
        diagLogger.logEvent("watch_pkt:\(pkt.seq)")
    }

    private func modeSettingsKey(_ mode: AppActivityMode) -> String {
        "peaklink_mode_settings_\(mode.rawValue)"
    }

    private func loadModeSettings(for mode: AppActivityMode) {
        if let data = UserDefaults.standard.data(forKey: modeSettingsKey(mode)),
           let s = try? JSONDecoder().decode(TrailRunSettings.self, from: data) {
            trailSettings = s
            trailEngine.settings = s
        } else {
            let def = mode.defaultSettings
            trailSettings = def
            trailEngine.settings = def
        }
    }

    func updateTrailSettings(_ s: TrailRunSettings) {
        trailSettings = s
        trailEngine.settings = s
        if let data = try? JSONEncoder().encode(s) {
            UserDefaults.standard.set(data, forKey: modeSettingsKey(activityMode))
        }
    }

    // MARK: 感測器與 1 秒心跳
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

        bleManager.checkStaleness(now: now)
        watchBridge.checkTimeout(now: now)
        let uncertainNow = headingEngine.isUncertain(now: now)
        if isLocationUncertain != uncertainNow {
            isLocationUncertain = uncertainNow
        }

        // 地圖拖曳後 10 秒自動回歸（規劃路線模式時暫停自動回歸）
        if !routePlanner.isPlanning && !followMode, let dragTime = followDragTimestamp {
            let elapsed = now.timeIntervalSince(dragTime)
            let remain = max(0, 10 - Int(elapsed.rounded(.down)))
            followReturnCountdownSec = remain
            if elapsed >= 10.0 {
                followMode = true
                mapCameraMode = .recentering
                recenterTrigger += 1
                followDragTimestamp = nil
                followReturnCountdownSec = 0
                diagLogger.logEvent("follow_auto_resume_10s")
            }
        } else {
            followReturnCountdownSec = 0
        }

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

        // 定時自動報平安
        if reportConfig.autoReportEnabled && reportConfig.isConfigured && activityState == .recording {
            let intervalSec = max(60, reportConfig.autoReportIntervalMin * 60)
            if lastAutoReportSentAt == nil { lastAutoReportSentAt = now }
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
                    format: "【定時自動回報・%@】3D %.2f km · 爬升 +%.0fm · EP %.2f",
                    activityMode.label, distance3dKm, ascentM, trailSnapshot.totalEp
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
            mapCameraMode = .manualPanPauseFollow
        } else {
            mapCameraMode = .freeBrowse
        }
        if !routePlanner.isPlanning {
            followDragTimestamp = Date()
            followReturnCountdownSec = 10
        }
    }

    func recenterFollowMode() {
        followMode = true
        mapCameraMode = .recentering
        recenterTrigger += 1
        followDragTimestamp = nil
        followReturnCountdownSec = 0
    }

    func estimatedRemainingTimeLabel() -> String {
        guard activeRoute != nil else { return "--" }
        let remEp = offRouteEval.remainingDistKm + (offRouteEval.remainingAscentM / 100.0)
        guard remEp > 0.05 else { return "已接近終點" }
        let eph = (trailSnapshot.totalEph ?? 0) >= 2.0 ? (trailSnapshot.totalEph ?? 6.0) : 6.0
        let totalMin = Int((remEp / eph) * 60.0)
        if totalMin >= 60 {
            return String(format: "約 %dh %dm", totalMin / 60, totalMin % 60)
        }
        return "約 \(totalMin) 分"
    }

    func toggleRecording() {
        let nowSec = Date().timeIntervalSince1970
        let altVal = baroAltitudeM ?? currentLocation?.ele
        if activityState == .recording || activityState == .autoPaused {
            activityState = .paused
            trailEngine.clearRollingWindowsOnPause()
            watchBridge.sendControlCommand(action: "pause")
            persistCurrentSession()
            diagLogger.logEvent("manual_pause")
            toastMessage = "已手動暫停"
        } else if activityState == .paused {
            activityState = .recording
            liveTrackSegments.append([])
            trailEngine.onResume(nowSec: nowSec, currentPoint: currentLocation, altM: altVal)
            watchBridge.sendControlCommand(action: "resume")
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
            diagLogger.logEvent("activity_start:\(activityMode.rawValue)")
            toastMessage = "開始\(activityMode.label)記錄"
        }
    }

    func triggerManualLap() {
        guard activityState == .recording || activityState.isPausedState else {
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

        if trailEngine.snapshot.currentLapDist3dM >= 10 || trailEngine.snapshot.currentLapMovingSec >= 10 {
            _ = trailEngine.finishCurrentLap()
            syncSnapshotFromEngine()
        }

        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd_HHmm"
        let route = GpxRoute(
            id: sessionId,
            name: "\(activityMode.label) \(fmt.string(from: Date()))",
            points: liveTrack,
            distanceKm: distance3dKm,
            ascentM: ascentM,
            descentM: descentM,
            isRecorded: true,
            createdAtMs: Int64(Date().timeIntervalSince1970 * 1000),
            trackSegments: liveTrackSegments.filter { !$0.isEmpty },
            laps: completedLaps.sorted { $0.lapNumber < $1.lapNumber },
            activityType: activityMode.rawValue,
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
        toastMessage = "已儲存：\(route.name)"
    }

    func savePlannedRoute(customName: String) -> GpxRoute? {
        guard let route = routePlanner.buildRoute(customName: customName) else {
            toastMessage = "路線點數不足，無法儲存"
            return nil
        }
        savedRoutes.insert(route, at: 0)
        gpxManager.saveRoutes(savedRoutes)
        selectActiveRoute(route)
        routePlanner.isPlanning = false
        routePlanner.clearAll()
        toastMessage = "已儲存規劃路線：\(route.name)"
        return route
    }

    func exportGpxTempUrl(route: GpxRoute) -> URL {
        let safeName = route.name
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeName).gpx")
        let xml = gpxManager.exportGpxXml(route: route)
        try? xml.data(using: .utf8)?.write(to: url, options: .atomic)
        return url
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
            savedAtMs: Int64(Date().timeIntervalSince1970 * 1000),
            activityMode: activityMode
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
        watchBridge.sendOffRouteConfig(enabled: s.enabled, thresholdM: s.thresholdMeters)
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

    // MARK: CLLocationManagerDelegate
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last, loc.horizontalAccuracy >= 0 else { return }
        if watchBridge.isUsingWatchSource { return }
        let gp = GeoPoint(
            lat: loc.coordinate.latitude,
            lon: loc.coordinate.longitude,
            ele: loc.verticalAccuracy >= 0 ? loc.altitude : nil,
            timeMs: Int64(loc.timestamp.timeIntervalSince1970 * 1000)
        )
        currentLocation = gp
        currentAccuracyM = loc.horizontalAccuracy
        headingEngine.updateLocation(
            speedMps: loc.speed >= 0 ? loc.speed : nil,
            courseDeg: loc.course >= 0 ? loc.course : nil,
            accuracyM: loc.horizontalAccuracy,
            timestamp: loc.timestamp
        )
        smoothedHeadingDeg = headingEngine.smoothedHeadingDeg
        headingSource = headingEngine.currentSource
        isLocationUncertain = headingEngine.isUncertain()

        if activeRoute != nil {
            let eval = offRouteDetector.evaluate(curPos: gp, accuracyMeters: loc.horizontalAccuracy, activityState: activityState)
            offRouteEval = eval
            if eval.status == .confirmed || eval.status == .returning {
                showOffRouteBanner = true
                if eval.shouldAlertNow {
                    if offRouteSettings.phoneVibrate {
                        UINotificationFeedbackGenerator().notificationOccurred(.error)
                    }
                    if offRouteSettings.phoneSound {
                        AudioServicesPlaySystemSound(1005)
                    }
                }
            } else if eval.status == .rejoined && eval.shouldNotifyRejoined {
                showOffRouteBanner = false
                toastMessage = "✓ 已回到規劃路徑"
            } else if eval.status == .onRoute || eval.status == .disabled {
                showOffRouteBanner = false
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        let deg = newHeading.trueHeading >= 0 ? newHeading.trueHeading : newHeading.magneticHeading
        headingEngine.updateCompass(trueOrMagneticHeadingDeg: deg)
        smoothedHeadingDeg = headingEngine.smoothedHeadingDeg
        headingSource = headingEngine.currentSource
    }
}
