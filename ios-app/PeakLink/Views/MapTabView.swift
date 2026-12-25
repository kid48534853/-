import SwiftUI
import MapKit

struct MapTabView: View {
    @EnvironmentObject var appState: AppState
    @State private var showReportSheet = false
    @State private var showPreviewSheet = false
    @State private var showSavePlannerAlert = false
    @State private var plannedNameInput: String = ""
    @State private var plannerPreviewRoute: GpxRoute?
    @State private var selectedPoi: MountainPoi?
    @State private var showUserLocDetail = false

    var body: some View {
        ZStack {
            if appState.offlineMapManager.layerMode == .rudyVector, let styleUrl = appState.pmTilesServer.darkStyleUrl {
                MapLibreVectorView(
                    styleUrl: styleUrl,
                    userLocation: appState.currentLocation,
                    userHeadingDeg: appState.smoothedHeadingDeg,
                    headingSource: appState.headingSource,
                    orientationMode: appState.mapOrientationMode,
                    isLocationUncertain: appState.isLocationUncertain,
                    routeVisualSettings: appState.routeVisualSettings,
                    activeRoute: appState.activeRoute,
                    liveTrackSegments: appState.liveTrackSegments,
                    nearestPoint: appState.offRouteEval.nearestPoint,
                    showReturnLine: appState.showOffRouteBanner,
                    plannedSegments: appState.routePlanner.segments,
                    plannedWaypoints: appState.routePlanner.waypoints,
                    isPlanning: appState.routePlanner.isPlanning,
                    followMode: $appState.followMode,
                    recenterTrigger: appState.recenterTrigger,
                    is3DMode: appState.is3DMapMode,
                    baiyueSettings: appState.baiyueSettings,
                    onManualDrag: { appState.onMapManualDrag() },
                    onTapCoordinate: { coord in
                        if appState.routePlanner.isPlanning {
                            appState.routePlanner.addWaypoint(GeoPoint(lat: coord.latitude, lon: coord.longitude))
                        }
                    },
                    onRegionChanged: { center, _ in
                        appState.latestMapRegion.center = center
                    },
                    onMapHeadingChanged: { deg in
                        appState.updateObservedMapHeading(deg)
                    },
                    onSelectPoi: { poi in
                        selectedPoi = poi
                    },
                    onSelectUserLocation: {
                        showUserLocDetail = true
                    },
                    mapDiag: appState.mapDiag
                )
                .ignoresSafeArea(edges: .top)
            } else {
                PeakLinkMapViewRepresentable(
                    userLocation: appState.currentLocation,
                    userHeadingDeg: appState.smoothedHeadingDeg,
                    headingSource: appState.headingSource,
                    orientationMode: appState.mapOrientationMode,
                    isLocationUncertain: appState.isLocationUncertain,
                    routeVisualSettings: appState.routeVisualSettings,
                    activeRoute: appState.activeRoute,
                    liveTrackSegments: appState.liveTrackSegments,
                    nearestPoint: appState.offRouteEval.nearestPoint,
                    showReturnLine: appState.showOffRouteBanner,
                    plannedSegments: appState.routePlanner.segments,
                    plannedWaypoints: appState.routePlanner.waypoints,
                    isPlanning: appState.routePlanner.isPlanning,
                    followMode: $appState.followMode,
                    recenterTrigger: appState.recenterTrigger,
                    layerMode: appState.offlineMapManager.layerMode,
                    activeMbtilesUrl: appState.offlineMapManager.activeMbtilesUrl(),
                    is3DMode: appState.is3DMapMode,
                    showHillshade3D: appState.showHillshade3D,
                    demEngine: appState.demEngine,
                    baiyueSettings: appState.baiyueSettings,
                    memoryWarningTick: appState.memoryWarningTick,
                    onManualDrag: { appState.onMapManualDrag() },
                    onTapCoordinate: { coord in
                        if appState.routePlanner.isPlanning {
                            appState.routePlanner.addWaypoint(GeoPoint(lat: coord.latitude, lon: coord.longitude))
                        }
                    },
                    onRegionChanged: { region in
                        appState.latestMapRegion = region
                    },
                    onMapHeadingChanged: { deg in
                        appState.updateObservedMapHeading(deg)
                    },
                    onSelectPoi: { poi in
                        selectedPoi = poi
                    },
                    onSelectUserLocation: {
                        showUserLocDetail = true
                    },
                    mapDiag: appState.mapDiag,
                    locSource: appState.watchBridge.isUsingWatchSource ? "watch" : "phone",
                    locAccuracyM: appState.currentAccuracyM
                )
                .ignoresSafeArea(edges: .top)
            }

            VStack(spacing: 8) {
                // 頂部狀態與圖層控制列
                HStack(spacing: 5) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(appState.currentLocation != nil ? PeakLinkTheme.accentBlue : PeakLinkTheme.accentRed)
                                .frame(width: 8, height: 8)
                            Text("\(appState.watchBridge.isUsingWatchSource ? "WATCH" : "iPhone") GPS · \(appState.activityMode.label)")
                                .font(.caption2.bold())
                                .foregroundColor(PeakLinkTheme.textPrimary)
                        }
                        if appState.activeRoute != nil {
                            Text(String(format: "剩餘 %.2f km · ↑%.0fm · %@", appState.offRouteEval.remainingDistKm, appState.offRouteEval.remainingAscentM, appState.estimatedRemainingTimeLabel()))
                                .font(.caption2)
                                .foregroundColor(PeakLinkTheme.accentOrange)
                        } else if let acc = appState.currentAccuracyM {
                            Text(String(format: "精度 ±%.0fm · %@", acc, appState.followMode ? "跟隨中" : "自由瀏覽"))
                                .font(.caption2)
                                .foregroundColor(PeakLinkTheme.textSecondary)
                        } else {
                            Text("搜尋衛星定位中...")
                                .font(.caption2)
                                .foregroundColor(PeakLinkTheme.textSecondary)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(PeakLinkTheme.bgSurface.opacity(0.92))
                    .cornerRadius(12)

                    Spacer()

                    Button {
                        appState.offlineMapManager.cycleLayerMode()
                    } label: {
                        Text(appState.offlineMapManager.layerMode.shortLabel)
                            .font(.caption2.bold())
                            .foregroundColor(PeakLinkTheme.textPrimary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 7)
                            .background(PeakLinkTheme.bgSurface.opacity(0.92))
                            .cornerRadius(10)
                    }

                    Button {
                        var s = appState.baiyueSettings
                        s.enabled.toggle()
                        appState.updateBaiyueSettings(s)
                    } label: {
                        Text("百岳")
                            .font(.caption2.bold())
                            .foregroundColor(appState.baiyueSettings.enabled ? PeakLinkTheme.bgPrimary : PeakLinkTheme.textPrimary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 7)
                            .background(appState.baiyueSettings.enabled ? PeakLinkTheme.accentGreen : PeakLinkTheme.bgSurface.opacity(0.92))
                            .cornerRadius(10)
                    }

                    Button {
                        appState.is3DMapMode.toggle()
                    } label: {
                        Text(appState.is3DMapMode ? "3D" : "2D")
                            .font(.caption2.bold())
                            .foregroundColor(appState.is3DMapMode ? PeakLinkTheme.bgPrimary : PeakLinkTheme.textPrimary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 7)
                            .background(appState.is3DMapMode ? PeakLinkTheme.accentBlue : PeakLinkTheme.bgSurface.opacity(0.92))
                            .cornerRadius(10)
                    }

                    Button {
                        appState.routePlanner.isPlanning.toggle()
                        if appState.routePlanner.isPlanning {
                            appState.followMode = false
                        }
                    } label: {
                        Text(appState.routePlanner.isPlanning ? "結束" : "規劃")
                            .font(.caption2.bold())
                            .foregroundColor(appState.routePlanner.isPlanning ? PeakLinkTheme.bgPrimary : PeakLinkTheme.textPrimary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 7)
                            .background(appState.routePlanner.isPlanning ? PeakLinkTheme.accentOrange : PeakLinkTheme.bgSurface.opacity(0.92))
                            .cornerRadius(10)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 8)

                // 偏離路徑深紅警告卡
                if appState.showOffRouteBanner {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("⚠ 已偏離路徑 \(Int(appState.offRouteEval.offRouteDistanceM)) m")
                            .font(.subheadline.bold())
                            .foregroundColor(PeakLinkTheme.accentRed)
                        let dir = appState.offRouteEval.returnBearingDeg.map { OffRouteDetector.compassText(for: $0) } ?? "—"
                        Text(String(format: "返回：%@ · 剩餘 %.2f km · 方向提示不保證可直接通行", dir, appState.offRouteEval.remainingDistKm))
                            .font(.caption2)
                            .foregroundColor(PeakLinkTheme.textPrimary)
                        HStack(spacing: 8) {
                            Button("知道了") {
                                appState.offRouteDetector.acknowledge()
                                appState.showOffRouteBanner = false
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(PeakLinkTheme.accentRed)
                            .font(.caption2)

                            Button("靜音10分") {
                                appState.offRouteDetector.snooze(minutes: 10)
                                appState.showOffRouteBanner = false
                            }
                            .buttonStyle(.bordered)
                            .tint(PeakLinkTheme.accentOrange)
                            .font(.caption2)

                            Button("本次關閉") {
                                appState.offRouteDetector.disableForSession()
                                appState.showOffRouteBanner = false
                            }
                            .buttonStyle(.bordered)
                            .tint(PeakLinkTheme.textSecondary)
                            .font(.caption2)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(hex: 0x2A1215).opacity(0.95))
                    .cornerRadius(12)
                    .padding(.horizontal, 10)
                }

                Spacer()

                // 右側懸浮操作按鈕
                HStack {
                    Spacer()
                    VStack(spacing: 9) {
                        Button { appState.cycleMapOrientationMode() } label: {
                            VStack(spacing: 1) {
                                Text("▲N")
                                    .font(.caption2.bold())
                                    .foregroundColor(appState.mapOrientationMode == .courseUp ? PeakLinkTheme.accentRed : PeakLinkTheme.textPrimary)
                                    .rotationEffect(.degrees(-appState.currentMapHeadingDeg))
                                Text(appState.mapOrientationMode.shortLabel)
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundColor(appState.mapOrientationMode == .courseUp ? PeakLinkTheme.accentOrange : PeakLinkTheme.textSecondary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(PeakLinkTheme.bgSurface.opacity(0.94))
                            .cornerRadius(12)
                        }

                        Button { showReportSheet = true } label: {
                            Text("報平安")
                                .font(.caption2.bold())
                                .foregroundColor(PeakLinkTheme.bgPrimary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(PeakLinkTheme.accentGreen)
                                .clipShape(Capsule())
                        }

                        if appState.activeRoute != nil {
                            Button { showPreviewSheet = true } label: {
                                Text("預覽")
                                    .font(.caption2.bold())
                                    .foregroundColor(PeakLinkTheme.bgPrimary)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(PeakLinkTheme.accentBlue)
                                    .clipShape(Capsule())
                            }
                        }

                        Button { appState.recenterFollowMode() } label: {
                            HStack(spacing: 4) {
                                Image(systemName: appState.followMode ? "location.fill" : "location")
                                if !appState.followMode && appState.followReturnCountdownSec > 0 {
                                    Text("回到定位 \(appState.followReturnCountdownSec)s")
                                        .font(.caption2.bold().monospacedDigit())
                                }
                            }
                            .foregroundColor(appState.followMode ? PeakLinkTheme.accentOrange : PeakLinkTheme.textPrimary)
                            .padding(10)
                            .background(PeakLinkTheme.bgSurface.opacity(0.92))
                            .clipShape(Capsule())
                        }

                        if appState.activityState == .recording || appState.activityState.isPausedState {
                            Button { appState.triggerManualLap() } label: {
                                Text("計圈")
                                    .font(.caption2.bold())
                                    .foregroundColor(PeakLinkTheme.textPrimary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(PeakLinkTheme.bgElevated.opacity(0.94))
                                    .clipShape(Capsule())
                            }
                        }

                        Button { appState.toggleRecording() } label: {
                            Image(systemName: appState.activityState == .recording ? "pause.fill" : "record.circle")
                                .foregroundColor(appState.activityState == .recording ? PeakLinkTheme.accentRed : PeakLinkTheme.accentBlue)
                                .padding(10)
                                .background(PeakLinkTheme.bgSurface.opacity(0.92))
                                .clipShape(Circle())
                        }
                    }
                    .padding(.trailing, 10)
                }

                if appState.routePlanner.isPlanning {
                    plannerToolbar
                } else {
                    metricsBar
                }
            }
        }
        .sheet(isPresented: $showReportSheet) {
            SafetyReportSheet(isEmbeddedTab: false).environmentObject(appState)
        }
        .sheet(isPresented: $showPreviewSheet) {
            if let route = appState.activeRoute {
                RoutePreviewSheet(route: route).environmentObject(appState)
            }
        }
        .sheet(item: $plannerPreviewRoute) { r in
            RoutePreviewSheet(route: r).environmentObject(appState)
        }
        .sheet(item: $selectedPoi) { poi in
            MountainPoiDetailSheet(poi: poi, userLocation: appState.currentLocation)
                .presentationDetents([.height(260)])
        }
        .sheet(isPresented: $showUserLocDetail) {
            UserLocationDetailSheet(
                location: appState.currentLocation,
                accuracyM: appState.currentAccuracyM,
                sourceLabel: appState.watchBridge.isUsingWatchSource ? "Garmin 手錶 GPS" : "iPhone GPS",
                headingDeg: appState.smoothedHeadingDeg,
                headingSource: appState.headingSource,
                isUncertain: appState.isLocationUncertain
            )
            .presentationDetents([.height(260)])
        }
        .alert("儲存規劃路線", isPresented: $showSavePlannerAlert) {
            TextField("輸入自訂路線名稱", text: $plannedNameInput)
            Button("儲存並設為導航") {
                _ = appState.savePlannedRoute(customName: plannedNameInput)
                plannedNameInput = ""
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("儲存後將自動同步至「已儲存」清單並可匯出至 Garmin Connect。")
        }
    }

    private var plannerToolbar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(appState.routePlanner.statusText)
                    .font(.caption2)
                    .foregroundColor(appState.routePlanner.statusText.contains("⚠") ? PeakLinkTheme.accentRed : PeakLinkTheme.textPrimary)
                    .lineLimit(2)
                if appState.routePlanner.isRouting {
                    ProgressView().scaleEffect(0.75)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(PlannerProfile.allCases) { p in
                        Button(p.label) {
                            appState.routePlanner.profile = p
                        }
                        .font(.caption2.bold())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(appState.routePlanner.profile == p ? PeakLinkTheme.accentOrange : PeakLinkTheme.bgElevated)
                        .foregroundColor(appState.routePlanner.profile == p ? PeakLinkTheme.bgPrimary : PeakLinkTheme.textPrimary)
                        .cornerRadius(8)
                    }
                }
            }

            HStack(spacing: 8) {
                Button("復原") { appState.routePlanner.undo() }
                    .disabled(!appState.routePlanner.canUndo)
                Button("反轉") { appState.routePlanner.reverseRoute() }
                    .disabled(appState.routePlanner.waypoints.count < 2)
                Button("環線") { appState.routePlanner.closeLoop() }
                    .disabled(appState.routePlanner.waypoints.count < 2)
                Button("清除") { appState.routePlanner.clearAll() }
                    .foregroundColor(PeakLinkTheme.accentRed)
                Spacer()
                Button("預覽") {
                    if let r = appState.routePlanner.buildRoute(customName: "規劃草稿預覽") {
                        plannerPreviewRoute = r
                    }
                }
                .disabled(appState.routePlanner.allPoints.count < 2)
                .foregroundColor(PeakLinkTheme.accentBlue)

                Button("存檔") {
                    plannedNameInput = ""
                    showSavePlannerAlert = true
                }
                .disabled(appState.routePlanner.allPoints.count < 2)
                .font(.caption.bold())
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(PeakLinkTheme.accentGreen)
                .foregroundColor(PeakLinkTheme.bgPrimary)
                .cornerRadius(8)
            }
            .font(.caption2.bold())
            .foregroundColor(PeakLinkTheme.textPrimary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(PeakLinkTheme.bgSurface.opacity(0.97))
    }

    private var metricsBar: some View {
        HStack {
            metricItem(title: "3D距離", value: String(format: "%.2f km", appState.distance3dKm))
            Spacer()
            metricItem(title: "3D配速", value: TrailRunEngine.formatPace(appState.trailSnapshot.pace3dCurrentSecPerKm), color: PeakLinkTheme.accentGreen)
            Spacer()
            metricItem(title: "GAP", value: TrailRunEngine.formatPace(appState.trailSnapshot.gapCurrentSecPerKm), color: PeakLinkTheme.accentPurple)
            Spacer()
            metricItem(title: "爬升", value: String(format: "+%.0fm", appState.ascentM), color: PeakLinkTheme.accentBlue)
            Spacer()
            if appState.activityState == .recording || appState.activityState.isPausedState {
                Button("存檔") { appState.stopAndSaveTrack() }
                    .font(.caption.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(PeakLinkTheme.accentOrange)
                    .foregroundColor(PeakLinkTheme.bgPrimary)
                    .cornerRadius(8)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(PeakLinkTheme.bgSurface.opacity(0.96))
    }

    private func metricItem(title: String, value: String, color: Color = PeakLinkTheme.textPrimary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundColor(PeakLinkTheme.textSecondary)
            Text(value).font(.subheadline.bold()).foregroundColor(color)
        }
    }
}

struct UserLocationDetailSheet: View {
    let location: GeoPoint?
    let accuracyM: Double?
    let sourceLabel: String
    let headingDeg: Double?
    let headingSource: HeadingSource
    let isUncertain: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("自身定位資訊")
                    .font(.headline)
                    .foregroundColor(PeakLinkTheme.textPrimary)
                Spacer()
                Text(isUncertain ? "定位不確定／逾時" : "定位正常")
                    .font(.caption.bold())
                    .foregroundColor(PeakLinkTheme.bgPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(isUncertain ? PeakLinkTheme.accentOrange : PeakLinkTheme.accentGreen)
                    .cornerRadius(6)
            }
            if let loc = location {
                Text(String(format: "座標：%.6f, %.6f (WGS84)", loc.lat, loc.lon))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(PeakLinkTheme.textPrimary)
                Text("海拔：\(loc.ele.map { String(format: "%.0f m", $0) } ?? "--")")
                    .font(.subheadline)
                    .foregroundColor(PeakLinkTheme.textSecondary)
            } else {
                Text("尚未取得定位座標")
                    .font(.subheadline)
                    .foregroundColor(PeakLinkTheme.textSecondary)
            }
            Text("定位來源：\(sourceLabel) · 精度 \(accuracyM.map { String(format: "±%.0f m", $0) } ?? "--")")
                .font(.subheadline)
                .foregroundColor(PeakLinkTheme.accentBlue)
            Text("方向角：\(headingDeg.map { String(format: "%.0f° (%@)", $0, OffRouteDetector.compassText(for: $0)) } ?? "--")")
                .font(.subheadline.bold())
                .foregroundColor(PeakLinkTheme.accentOrange)
            Text("方向來源：\(headingSource.label)（圓形平均 EMA 平滑）")
                .font(.caption2)
                .foregroundColor(PeakLinkTheme.textSecondary)
            Spacer()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PeakLinkTheme.bgPrimary)
    }
}

struct MountainPoiDetailSheet: View {
    let poi: MountainPoi
    let userLocation: GeoPoint?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(poi.kind.label)
                    .font(.caption.bold())
                    .foregroundColor(PeakLinkTheme.bgPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(poi.kind == .baiyue ? PeakLinkTheme.accentOrange : PeakLinkTheme.accentBlue)
                    .cornerRadius(6)
                if let num = poi.baiyueNumber {
                    Text("百岳 #\(num)")
                        .font(.caption.bold())
                        .foregroundColor(PeakLinkTheme.accentGreen)
                }
                Spacer()
                Text("\(poi.elevationM) m")
                    .font(.title3.bold())
                    .foregroundColor(PeakLinkTheme.textPrimary)
            }

            Text(poi.name)
                .font(.title2.bold())
                .foregroundColor(PeakLinkTheme.textPrimary)

            Text("所屬山脈：\(poi.rangeName)")
                .font(.subheadline)
                .foregroundColor(PeakLinkTheme.textSecondary)

            Text(String(format: "座標：%.5f, %.5f (WGS84)", poi.lat, poi.lon))
                .font(.caption.monospacedDigit())
                .foregroundColor(PeakLinkTheme.textSecondary)

            if let u = userLocation {
                let target = GeoPoint(lat: poi.lat, lon: poi.lon)
                let distKm = u.distanceMeters(to: target) / 1000.0
                let brg = OffRouteDetector.bearingDeg(lat1: u.lat, lon1: u.lon, lat2: poi.lat, lon2: poi.lon)
                Text(String(format: "直線距離：%.2f km · 方位 %@", distKm, OffRouteDetector.compassText(for: brg)))
                    .font(.subheadline.bold())
                    .foregroundColor(PeakLinkTheme.accentBlue)
            }

            Text("離線資料來源：\(TaiwanBaiyueData.sourceInfo) (\(TaiwanBaiyueData.version))")
                .font(.caption2)
                .foregroundColor(PeakLinkTheme.textSecondary)
            Spacer()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PeakLinkTheme.bgPrimary)
    }
}

final class BaiyueAnnotation: MKPointAnnotation {
    let poi: MountainPoi
    init(poi: MountainPoi) {
        self.poi = poi
        super.init()
        self.coordinate = poi.coordinate
        self.title = poi.shortTitle
    }
}

final class RouteArrowAnnotation: MKPointAnnotation {
    let bearingDeg: Double
    init(point: RouteArrowPoint) {
        self.bearingDeg = point.bearingDeg
        super.init()
        self.coordinate = CLLocationCoordinate2D(latitude: point.lat, longitude: point.lon)
    }
}

final class WaypointBadgeAnnotation: MKPointAnnotation {
    let label: String
    let fillColor: UIColor
    init(coord: CLLocationCoordinate2D, label: String, fillColor: UIColor) {
        self.label = label
        self.fillColor = fillColor
        super.init()
        self.coordinate = coord
        self.title = label
    }
}

final class UserTriangleAnnotation: MKPointAnnotation {
    override init() {
        super.init()
        self.title = "目前位置"
    }
}

enum MapMarkerRenderer {
    /// 28x28 pt 高對比自身定位三角形（中心對齊座標，尖端朝上 0°）
    static func renderUserTriangle(uncertain: Bool) -> UIImage {
        let size = CGSize(width: 28, height: 28)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            let path = UIBezierPath()
            path.move(to: CGPoint(x: 14, y: 2))    // 頂端尖角
            path.addLine(to: CGPoint(x: 24, y: 24))
            path.addLine(to: CGPoint(x: 14, y: 19)) // 尾端凹口，清楚與路線 chevron 區分
            path.addLine(to: CGPoint(x: 4, y: 24))
            path.close()

            if uncertain {
                UIColor(red: 0.55, green: 0.60, blue: 0.68, alpha: 0.35).setFill()
                path.fill()
                UIColor(red: 0.78, green: 0.82, blue: 0.88, alpha: 0.95).setStroke()
                path.lineWidth = 2.2
                path.stroke()
            } else {
                UIColor(red: 0.0, green: 0.52, blue: 1.0, alpha: 1.0).setFill() // 電光藍，與洋紅/橘/綠路線清楚區分
                path.fill()
                UIColor.white.setStroke()
                path.lineWidth = 2.4
                path.stroke()
            }
        }
    }

    /// 沿規劃路徑的方向箭頭（chevron，尺寸較小不遮擋路徑細節）
    static func renderRouteChevron(color: UIColor) -> UIImage {
        let size = CGSize(width: 16, height: 16)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            let casing = UIBezierPath()
            casing.move(to: CGPoint(x: 4, y: 11))
            casing.addLine(to: CGPoint(x: 8, y: 4.5))
            casing.addLine(to: CGPoint(x: 12, y: 11))
            casing.lineJoinStyle = .round
            casing.lineCapStyle = .round
            UIColor(red: 0.04, green: 0.06, blue: 0.10, alpha: 0.95).setStroke()
            casing.lineWidth = 4.6
            casing.stroke()

            UIColor.white.setStroke()
            casing.lineWidth = 2.2
            casing.stroke()
        }
    }

    static func renderWaypointBadge(label: String, fillColor: UIColor) -> UIImage {
        let size = CGSize(width: 24, height: 24)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            let rect = CGRect(x: 2, y: 2, width: 20, height: 20)
            let oval = UIBezierPath(ovalIn: rect)
            fillColor.setFill()
            oval.fill()
            UIColor.white.setStroke()
            oval.lineWidth = 2.0
            oval.stroke()

            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 10, weight: .bold),
                .foregroundColor: UIColor.white
            ]
            let s = (label as NSString).size(withAttributes: attrs)
            (label as NSString).draw(at: CGPoint(x: (24 - s.width) / 2, y: (24 - s.height) / 2), withAttributes: attrs)
        }
    }
}

struct PeakLinkMapViewRepresentable: UIViewRepresentable {
    var userLocation: GeoPoint?
    var userHeadingDeg: Double?
    var headingSource: HeadingSource
    var orientationMode: MapOrientationMode
    var isLocationUncertain: Bool
    var routeVisualSettings: RouteVisualSettings
    var activeRoute: GpxRoute?
    var liveTrackSegments: [[GeoPoint]]
    var nearestPoint: GeoPoint?
    var showReturnLine: Bool
    var plannedSegments: [PlannedSegment]
    var plannedWaypoints: [GeoPoint]
    var isPlanning: Bool
    @Binding var followMode: Bool
    var recenterTrigger: Int
    var layerMode: MapLayerMode
    var activeMbtilesUrl: URL?
    var is3DMode: Bool
    var showHillshade3D: Bool
    var demEngine: DemElevationEngine
    var baiyueSettings: BaiyueStyleSettings
    var memoryWarningTick: Int
    var onManualDrag: () -> Void
    var onTapCoordinate: (CLLocationCoordinate2D) -> Void
    var onRegionChanged: (MKCoordinateRegion) -> Void
    var onMapHeadingChanged: (Double) -> Void
    var onSelectPoi: (MountainPoi) -> Void
    var onSelectUserLocation: () -> Void
    var mapDiag: MapDiagnosticsMonitor
    var locSource: String
    var locAccuracyM: Double?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = false // 改由自訂高對比三角形定位點取代系統藍點
        map.showsCompass = true
        map.showsScale = false // 改用自訂位置 MKScaleView，避免被左上角 GPS 狀態欄遮擋
        map.isUserInteractionEnabled = true
        map.isScrollEnabled = true
        map.isZoomEnabled = true
        map.isRotateEnabled = true
        map.isPitchEnabled = true
        map.overrideUserInterfaceStyle = .dark

        let scaleView = MKScaleView(mapView: map)
        scaleView.scaleVisibility = .visible
        scaleView.legendAlignment = .leading
        scaleView.translatesAutoresizingMaskIntoConstraints = false
        map.addSubview(scaleView)
        NSLayoutConstraint.activate([
            scaleView.leadingAnchor.constraint(equalTo: map.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            scaleView.topAnchor.constraint(equalTo: map.safeAreaLayoutGuide.topAnchor, constant: 56)
        ])

        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleUserGesture(_:)))
        pan.delegate = context.coordinator
        pan.cancelsTouchesInView = false
        pan.delaysTouchesBegan = false
        map.addGestureRecognizer(pan)

        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleUserGesture(_:)))
        pinch.delegate = context.coordinator
        pinch.cancelsTouchesInView = false
        map.addGestureRecognizer(pinch)

        let rot = UIRotationGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleUserGesture(_:)))
        rot.delegate = context.coordinator
        rot.cancelsTouchesInView = false
        map.addGestureRecognizer(rot)

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.cancelsTouchesInView = false
        tap.isEnabled = isPlanning
        context.coordinator.planTapGesture = tap
        map.addGestureRecognizer(tap)

        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 23.85, longitude: 121.05),
            span: MKCoordinateSpan(latitudeDelta: 0.4, longitudeDelta: 0.4)
        )
        map.setRegion(region, animated: false)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let coord = context.coordinator
        coord.parent = self
        coord.planTapGesture?.isEnabled = isPlanning

        if coord.lastMemoryWarningTick != memoryWarningTick {
            coord.lastMemoryWarningTick = memoryWarningTick
            coord.rudyOverlay?.clearMemoryCache()
            coord.hillshadeOverlay?.clearCache()
        }

        // 1. 底圖與 3D 山體陰影 Overlay 差異更新
        let hasDem = demEngine.hasTaiwanDem()
        let layerKey = "\(layerMode.rawValue)|\(activeMbtilesUrl?.lastPathComponent ?? "")|\(showHillshade3D && hasDem)"
        if coord.currentLayerKey != layerKey {
            coord.currentLayerKey = layerKey
            map.removeOverlays(map.overlays.filter { $0 is MKTileOverlay })
            coord.rudyOverlay = nil
            coord.hillshadeOverlay = nil
            switch layerMode {
            case .standard:
                map.mapType = .standard
            case .satellite:
                map.mapType = .hybrid
            case .rudyMap, .rudyVector:
                map.mapType = .standard
                let rudy = RudyTileOverlay()
                rudy.onTileStart = { [weak mapDiag] in mapDiag?.recordTileStart() }
                rudy.onTileEnd = { [weak mapDiag] hit in mapDiag?.recordTileEnd(cacheHit: hit) }
                coord.rudyOverlay = rudy
                map.addOverlay(rudy, level: .aboveRoads)
            case .mbtiles:
                map.mapType = .standard
                if let url = activeMbtilesUrl, let mb = MbtilesTileOverlay(fileUrl: url) {
                    mb.onTileStart = { [weak mapDiag] in mapDiag?.recordTileStart() }
                    mb.onTileEnd = { [weak mapDiag] hit in mapDiag?.recordTileEnd(cacheHit: hit) }
                    map.addOverlay(mb, level: .aboveRoads)
                }
            }
            if showHillshade3D && hasDem {
                let hs = HillshadeTileOverlay(demEngine: demEngine)
                coord.hillshadeOverlay = hs
                map.addOverlay(hs, level: .aboveRoads)
            }
        }

        let zoom = Self.approxZoom(map.region.span.longitudeDelta)

        // 2. Polyline／描邊／方向箭頭／起終點／精度圈 差異更新
        let routeSig = "\(activeRoute?.id ?? "")|\(activeRoute?.points.count ?? 0)|\(routeVisualSettings.colorPreset.rawValue)|\(routeVisualSettings.widthPreset.rawValue)|\(routeVisualSettings.showDirectionArrows)"
        let trackCount = liveTrackSegments.reduce(0) { $0 + $1.count }
        let trackSig = "\(liveTrackSegments.count)|\(trackCount)"
        let nearSig = (showReturnLine ? "1" : "0") + (nearestPoint.map { String(format: "%.4f,%.4f", $0.lat, $0.lon) } ?? "")
        let planSig = "\(plannedSegments.count)|\(plannedWaypoints.count)|\(isPlanning)"

        if coord.lastRouteSig != routeSig || coord.lastTrackSig != trackSig || coord.lastNearSig != nearSig || coord.lastPlanSig != planSig {
            coord.lastRouteSig = routeSig
            coord.lastTrackSig = trackSig
            coord.lastNearSig = nearSig
            coord.lastPlanSig = planSig

            map.removeOverlays(map.overlays.filter { $0 is TaggedPolyline })
            map.removeAnnotations(map.annotations.filter { $0 is RouteArrowAnnotation || $0 is WaypointBadgeAnnotation })

            // 圖層順序（全部置於 .aboveLabels，確保任何倍率都浮於魯地圖與陰影之上）
            if let route = activeRoute, route.points.count >= 2 {
                let split = RouteArrowSampler.splitRoute(points: route.points, nearestPoint: nearestPoint)
                if split.completed.count >= 2 {
                    let cCase = TaggedPolyline(coordinates: split.completed.map { $0.coordinate }, count: split.completed.count)
                    cCase.tag = "route_casing_done"
                    map.addOverlay(cCase, level: .aboveLabels)
                    let cLine = TaggedPolyline(coordinates: split.completed.map { $0.coordinate }, count: split.completed.count)
                    cLine.tag = "route_done"
                    map.addOverlay(cLine, level: .aboveLabels)
                }
                if split.remaining.count >= 2 {
                    let rCase = TaggedPolyline(coordinates: split.remaining.map { $0.coordinate }, count: split.remaining.count)
                    rCase.tag = "route_casing"
                    map.addOverlay(rCase, level: .aboveLabels)
                    let rLine = TaggedPolyline(coordinates: split.remaining.map { $0.coordinate }, count: split.remaining.count)
                    rLine.tag = "route_main"
                    map.addOverlay(rLine, level: .aboveLabels)
                }
                if routeVisualSettings.showDirectionArrows {
                    let arrows = RouteArrowSampler.sampleArrows(points: route.points)
                    map.addAnnotations(arrows.map { RouteArrowAnnotation(point: $0) })
                }
                if let first = route.points.first {
                    map.addAnnotation(WaypointBadgeAnnotation(coord: first.coordinate, label: "起", fillColor: UIColor(red: 0.13, green: 0.77, blue: 0.37, alpha: 1.0)))
                }
                if let last = route.points.last {
                    map.addAnnotation(WaypointBadgeAnnotation(coord: last.coordinate, label: "終", fillColor: UIColor(red: 0.94, green: 0.27, blue: 0.27, alpha: 1.0)))
                }
            }

            // 規劃草稿線（自動吸附路線套用顯眼主色＋描邊）
            for seg in plannedSegments where seg.points.count >= 2 {
                let coords = seg.points.map { $0.coordinate }
                if !seg.isStraightLine {
                    let casing = TaggedPolyline(coordinates: coords, count: coords.count)
                    casing.tag = "route_casing"
                    map.addOverlay(casing, level: .aboveLabels)
                    let main = TaggedPolyline(coordinates: coords, count: coords.count)
                    main.tag = "route_main"
                    map.addOverlay(main, level: .aboveLabels)
                } else {
                    let straight = TaggedPolyline(coordinates: coords, count: coords.count)
                    straight.tag = "plan_straight"
                    map.addOverlay(straight, level: .aboveLabels)
                }
            }
            if isPlanning {
                for (i, wp) in plannedWaypoints.enumerated() {
                    let label = i == 0 ? "起" : (i == plannedWaypoints.count - 1 ? "終" : "\(i)")
                    let color = i == 0
                        ? UIColor(red: 0.13, green: 0.77, blue: 0.37, alpha: 1.0)
                        : (i == plannedWaypoints.count - 1 ? UIColor(red: 0.94, green: 0.27, blue: 0.27, alpha: 1.0) : UIColor(red: 0.96, green: 0.62, blue: 0.04, alpha: 1.0))
                    map.addAnnotation(WaypointBadgeAnnotation(coord: wp.coordinate, label: label, fillColor: color))
                }
            }

            // 實際記錄軌跡（水藍色，與規劃路徑清楚區分）
            for seg in liveTrackSegments where seg.count >= 2 {
                let poly = TaggedPolyline(coordinates: seg.map { $0.coordinate }, count: seg.count)
                poly.tag = "track"
                map.addOverlay(poly, level: .aboveLabels)
            }

            // 偏離返回提示線（黃虛線）
            if showReturnLine, let u = userLocation, let n = nearestPoint {
                let poly = TaggedPolyline(coordinates: [u.coordinate, n.coordinate], count: 2)
                poly.tag = "return"
                map.addOverlay(poly, level: .aboveLabels)
            }
        }

        // 3. 更新自訂三角形自身定位點與獨立精度圈
        if let loc = userLocation {
            if let ua = coord.userAnnotation {
                ua.coordinate = loc.coordinate
            } else {
                let ua = UserTriangleAnnotation()
                ua.coordinate = loc.coordinate
                coord.userAnnotation = ua
                map.addAnnotation(ua)
            }
            if let uv = map.view(for: coord.userAnnotation!) {
                uv.image = MapMarkerRenderer.renderUserTriangle(uncertain: isLocationUncertain)
                let relDeg = (userHeadingDeg ?? 0) - map.camera.heading
                uv.transform = CGAffineTransform(rotationAngle: CGFloat(relDeg * .pi / 180.0))
                uv.zPriority = .max
            }
            if let acc = locAccuracyM, acc >= 5.0 {
                if let oldC = coord.accuracyCircle { map.removeOverlay(oldC) }
                let c = MKCircle(center: loc.coordinate, radius: min(200.0, acc))
                coord.accuracyCircle = c
                map.addOverlay(c, level: .aboveLabels)
            }
        }

        // 4. 百岳／山屋分級標註
        let tier = TaiwanBaiyueData.zoomTier(for: zoom)
        let baiyueKey = "\(baiyueSettings.enabled)|\(baiyueSettings.showPeaks)|\(baiyueSettings.showHutsAndWater)|\(baiyueSettings.darkContrastLabels)|\(tier)"
        if coord.lastBaiyueKey != baiyueKey {
            coord.lastBaiyueKey = baiyueKey
            map.removeAnnotations(map.annotations.filter { $0 is BaiyueAnnotation })
            let pois = TaiwanBaiyueData.visiblePois(forZoom: zoom, settings: baiyueSettings)
            map.addAnnotations(pois.map { BaiyueAnnotation(poi: $0) })
        }

        // 5. 2D/3D 傾角 + 跟隨模式 + 前進方向向上 合併為單一 MKMapCamera 更新（避免雙動畫衝突）
        let modeChanged = coord.lastOrientationMode != orientationMode
        if modeChanged { coord.lastOrientationMode = orientationMode }

        let pitchChanged = coord.last3DMode != is3DMode
        if pitchChanged { coord.last3DMode = is3DMode }

        let shouldForceRecenter = coord.lastRecenterTrigger != recenterTrigger
        if shouldForceRecenter { coord.lastRecenterTrigger = recenterTrigger }

        if !coord.isUserInteracting {
            let now = Date()
            var targetCenter = map.centerCoordinate
            var targetHeading = map.camera.heading
            var shouldUpdateCamera = false

            if followMode && !isPlanning, let loc = userLocation {
                let movedM = coord.lastFollowedLocation?.distanceMeters(to: loc) ?? Double.greatestFiniteMagnitude
                let elapsed = now.timeIntervalSince(coord.lastFollowMoveAt)
                if shouldForceRecenter || movedM >= 5.0 || (elapsed >= 1.5 && movedM >= 2.0) {
                    targetCenter = loc.coordinate
                    coord.lastFollowedLocation = loc
                    coord.lastFollowMoveAt = now
                    shouldUpdateCamera = true
                }
            }

            if orientationMode == .northUp && (modeChanged || shouldForceRecenter) {
                if abs(HeadingEngine.shortestAngleDelta(from: map.camera.heading, to: 0)) >= 1.0 {
                    targetHeading = 0
                    shouldUpdateCamera = true
                }
            } else if orientationMode == .courseUp && followMode && !isPlanning, let hdg = userHeadingDeg {
                let hdgDelta = abs(HeadingEngine.shortestAngleDelta(from: map.camera.heading, to: hdg))
                if modeChanged || shouldForceRecenter || (hdgDelta >= 3.5 && now.timeIntervalSince(coord.lastHeadingUpdateAt) >= 0.4) {
                    targetHeading = hdg
                    coord.lastHeadingUpdateAt = now
                    shouldUpdateCamera = true
                }
            }

            if pitchChanged {
                shouldUpdateCamera = true
            }

            if shouldUpdateCamera {
                let cam = map.camera.copy() as! MKMapCamera
                cam.centerCoordinate = targetCenter
                cam.heading = targetHeading
                cam.pitch = is3DMode ? 60 : 0
                map.setCamera(cam, animated: true)
            }
        }
    }

    static func approxZoom(_ lonDelta: Double) -> Double {
        let clamped = max(0.0001, lonDelta)
        return max(1.0, min(20.0, log2(360.0 / clamped)))
    }

    final class TaggedPolyline: MKPolyline {
        var tag: String = "route_main"
    }

    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var parent: PeakLinkMapViewRepresentable
        var currentLayerKey: String = ""
        var lastRouteSig: String = ""
        var lastTrackSig: String = ""
        var lastNearSig: String = ""
        var lastPlanSig: String = ""
        var lastBaiyueKey: String = ""
        var last3DMode: Bool = false
        var lastOrientationMode: MapOrientationMode = .northUp
        var lastHeadingUpdateAt: Date = .distantPast
        var lastRecenterTrigger: Int = 0
        var lastMemoryWarningTick: Int = 0
        var isUserInteracting: Bool = false
        var lastFollowedLocation: GeoPoint?
        var lastFollowMoveAt: Date = .distantPast
        weak var rudyOverlay: RudyTileOverlay?
        weak var hillshadeOverlay: HillshadeTileOverlay?
        weak var planTapGesture: UITapGestureRecognizer?
        var userAnnotation: UserTriangleAnnotation?
        var accuracyCircle: MKCircle?

        init(_ parent: PeakLinkMapViewRepresentable) { self.parent = parent }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }

        @objc func handleUserGesture(_ gesture: UIGestureRecognizer) {
            switch gesture.state {
            case .began:
                isUserInteracting = true
                DispatchQueue.main.async { self.parent.onManualDrag() }
            case .ended, .cancelled, .failed:
                isUserInteracting = false
            default:
                break
            }
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard parent.isPlanning, let mapView = gesture.view as? MKMapView else { return }
            let pt = gesture.location(in: mapView)
            let coord = mapView.convert(pt, toCoordinateFrom: mapView)
            parent.onTapCoordinate(coord)
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            if let ba = view.annotation as? BaiyueAnnotation {
                DispatchQueue.main.async { self.parent.onSelectPoi(ba.poi) }
                mapView.deselectAnnotation(ba, animated: false)
            } else if view.annotation is UserTriangleAnnotation {
                DispatchQueue.main.async { self.parent.onSelectUserLocation() }
                mapView.deselectAnnotation(view.annotation, animated: false)
            }
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            let zoom = PeakLinkMapViewRepresentable.approxZoom(mapView.region.span.longitudeDelta)
            let tier = TaiwanBaiyueData.zoomTier(for: zoom)
            let expectedKey = "\(parent.baiyueSettings.enabled)|\(parent.baiyueSettings.showPeaks)|\(parent.baiyueSettings.showHutsAndWater)|\(parent.baiyueSettings.darkContrastLabels)|\(tier)"
            if lastBaiyueKey != expectedKey {
                lastBaiyueKey = expectedKey
                mapView.removeAnnotations(mapView.annotations.filter { $0 is BaiyueAnnotation })
                let pois = TaiwanBaiyueData.visiblePois(forZoom: zoom, settings: parent.baiyueSettings)
                mapView.addAnnotations(pois.map { BaiyueAnnotation(poi: $0) })
            }

            // 地圖旋轉或縮放後同步修正三角形與路線箭頭相對畫面角度
            if let ua = userAnnotation, let uv = mapView.view(for: ua) {
                let relDeg = (parent.userHeadingDeg ?? 0) - mapView.camera.heading
                uv.transform = CGAffineTransform(rotationAngle: CGFloat(relDeg * .pi / 180.0))
            }
            for ann in mapView.annotations {
                if let aa = ann as? RouteArrowAnnotation, let av = mapView.view(for: aa) {
                    let rel = aa.bearingDeg - mapView.camera.heading
                    av.transform = CGAffineTransform(rotationAngle: CGFloat(rel * .pi / 180.0))
                }
            }

            let mode: MapCameraMode = isUserInteracting ? .manualPanPauseFollow : (parent.followMode ? .following : .freeBrowse)
            parent.mapDiag.logMapSnapshot(
                mode: mode,
                gestureState: "ended",
                centerLat: mapView.region.center.latitude,
                centerLon: mapView.region.center.longitude,
                zoom: zoom,
                heading: mapView.camera.heading,
                isAnimating: animated,
                locLat: parent.userLocation?.lat,
                locLon: parent.userLocation?.lon,
                locSource: parent.locSource,
                locAcc: parent.locAccuracyM,
                detail: "mode=\(parent.orientationMode.rawValue);hdgSrc=\(parent.headingSource.rawValue);tier=\(tier)"
            )
            parent.onMapHeadingChanged(mapView.camera.heading)
            parent.onRegionChanged(mapView.region)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if let ua = annotation as? UserTriangleAnnotation {
                let id = "user_triangle_view"
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: id) ?? MKAnnotationView(annotation: ua, reuseIdentifier: id)
                view.annotation = ua
                view.canShowCallout = false
                view.centerOffset = .zero
                view.image = MapMarkerRenderer.renderUserTriangle(uncertain: parent.isLocationUncertain)
                let relDeg = (parent.userHeadingDeg ?? 0) - mapView.camera.heading
                view.transform = CGAffineTransform(rotationAngle: CGFloat(relDeg * .pi / 180.0))
                view.zPriority = .max
                return view
            }
            if let aa = annotation as? RouteArrowAnnotation {
                let id = "route_arrow_view"
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: id) ?? MKAnnotationView(annotation: aa, reuseIdentifier: id)
                view.annotation = aa
                view.canShowCallout = false
                view.centerOffset = .zero
                view.image = MapMarkerRenderer.renderRouteChevron(color: parent.routeVisualSettings.colorPreset.primaryUIColor)
                let rel = aa.bearingDeg - mapView.camera.heading
                view.transform = CGAffineTransform(rotationAngle: CGFloat(rel * .pi / 180.0))
                return view
            }
            if let wp = annotation as? WaypointBadgeAnnotation {
                let id = "waypoint_badge_view"
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: id) ?? MKAnnotationView(annotation: wp, reuseIdentifier: id)
                view.annotation = wp
                view.canShowCallout = false
                view.centerOffset = .zero
                view.image = MapMarkerRenderer.renderWaypointBadge(label: wp.label, fillColor: wp.fillColor)
                return view
            }
            guard let ba = annotation as? BaiyueAnnotation else { return nil }
            let id = "baiyue_poi_view"
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: id) ?? MKAnnotationView(annotation: ba, reuseIdentifier: id)
            view.annotation = ba
            view.canShowCallout = false
            view.image = Self.renderPoiBadge(poi: ba.poi, darkContrast: parent.baiyueSettings.darkContrastLabels)
            return view
        }

        private static func renderPoiBadge(poi: MountainPoi, darkContrast: Bool) -> UIImage {
            let text = poi.kind == .baiyue ? "▲ \(poi.shortTitle)" : (poi.kind == .hut ? "⌂ \(poi.name)" : "⚑ \(poi.name)")
            let font = UIFont.systemFont(ofSize: poi.kind == .baiyue ? 11 : 10, weight: .bold)
            let attrs: [NSAttributedString.Key: Any] = [.font: font]
            let textSize = (text as NSString).size(withAttributes: attrs)
            let padH: CGFloat = 6
            let padV: CGFloat = 3
            let size = CGSize(width: ceil(textSize.width + padH * 2), height: ceil(textSize.height + padV * 2))

            let renderer = UIGraphicsImageRenderer(size: size)
            return renderer.image { _ in
                let rect = CGRect(origin: .zero, size: size)
                let path = UIBezierPath(roundedRect: rect, cornerRadius: 6)
                if poi.kind == .baiyue {
                    (darkContrast ? UIColor(red: 0.07, green: 0.09, blue: 0.15, alpha: 0.88) : UIColor.white.withAlphaComponent(0.9)).setFill()
                    path.fill()
                    UIColor(red: 0.96, green: 0.62, blue: 0.04, alpha: 0.95).setStroke()
                    path.lineWidth = 1.2
                    path.stroke()
                } else {
                    UIColor(red: 0.07, green: 0.15, blue: 0.25, alpha: 0.88).setFill()
                    path.fill()
                    UIColor(red: 0.22, green: 0.74, blue: 0.97, alpha: 0.9).setStroke()
                    path.lineWidth = 1.0
                    path.stroke()
                }

                let textColor: UIColor = poi.kind == .baiyue
                    ? (darkContrast ? UIColor(red: 0.98, green: 0.85, blue: 0.45, alpha: 1.0) : UIColor.black)
                    : UIColor(red: 0.78, green: 0.92, blue: 1.0, alpha: 1.0)
                let drawAttrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: textColor
                ]
                (text as NSString).draw(at: CGPoint(x: padH, y: padV), withAttributes: drawAttrs)
            }
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let tile = overlay as? MKTileOverlay {
                return MKTileOverlayRenderer(tileOverlay: tile)
            }
            if let circle = overlay as? MKCircle {
                let cr = MKCircleRenderer(circle: circle)
                cr.fillColor = UIColor(red: 0.22, green: 0.74, blue: 0.97, alpha: 0.12)
                cr.strokeColor = UIColor(red: 0.22, green: 0.74, blue: 0.97, alpha: 0.55)
                cr.lineWidth = 1.2
                return cr
            }
            guard let poly = overlay as? TaggedPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let zoom = PeakLinkMapViewRepresentable.approxZoom(mapView.region.span.longitudeDelta)
            let mainW = parent.routeVisualSettings.primaryLineWidth(forZoom: zoom)
            let caseW = parent.routeVisualSettings.casingLineWidth(forZoom: zoom)
            let primary = parent.routeVisualSettings.colorPreset.primaryUIColor
            let casing = parent.routeVisualSettings.colorPreset.casingUIColor

            let r = MKPolylineRenderer(polyline: poly)
            r.lineCap = .round
            r.lineJoin = .round
            switch poly.tag {
            case "route_casing":
                r.strokeColor = casing
                r.lineWidth = caseW
            case "route_main":
                r.strokeColor = primary
                r.lineWidth = mainW
            case "route_casing_done":
                r.strokeColor = casing.withAlphaComponent(0.45)
                r.lineWidth = caseW
            case "route_done":
                r.strokeColor = primary.withAlphaComponent(0.40)
                r.lineWidth = mainW
            case "track":
                r.strokeColor = UIColor(red: 0.22, green: 0.74, blue: 0.97, alpha: 1.0)
                r.lineWidth = 3.8
            case "return":
                r.strokeColor = UIColor(red: 0.96, green: 0.62, blue: 0.04, alpha: 1.0)
                r.lineWidth = 3.0
                r.lineDashPattern = [6, 4]
            case "plan_straight":
                r.strokeColor = UIColor(red: 0.66, green: 0.33, blue: 0.97, alpha: 1.0)
                r.lineWidth = 3.5
                r.lineDashPattern = [8, 5]
            default:
                r.strokeColor = primary
                r.lineWidth = mainW
            }
            return r
        }
    }
}
