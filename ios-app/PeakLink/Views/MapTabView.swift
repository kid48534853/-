import SwiftUI
import MapKit

struct MapTabView: View {
    @EnvironmentObject var appState: AppState
    @State private var showReportSheet = false
    @State private var showPreviewSheet = false
    @State private var showSavePlannerAlert = false
    @State private var plannedNameInput: String = ""
    @State private var plannerPreviewRoute: GpxRoute?

    var body: some View {
        ZStack {
            PeakLinkMapViewRepresentable(
                userLocation: appState.currentLocation,
                activeRoute: appState.activeRoute,
                liveTrackSegments: appState.liveTrackSegments,
                nearestPoint: appState.showOffRouteBanner ? appState.offRouteEval.nearestPoint : nil,
                plannedSegments: appState.routePlanner.segments,
                plannedWaypoints: appState.routePlanner.waypoints,
                isPlanning: appState.routePlanner.isPlanning,
                followMode: $appState.followMode,
                layerMode: appState.offlineMapManager.layerMode,
                activeMbtilesUrl: appState.offlineMapManager.activeMbtilesUrl(),
                is3DMode: appState.is3DMapMode,
                onManualDrag: { appState.onMapManualDrag() },
                onTapCoordinate: { coord in
                    if appState.routePlanner.isPlanning {
                        appState.routePlanner.addWaypoint(GeoPoint(lat: coord.latitude, lon: coord.longitude))
                    }
                },
                onRegionChanged: { region in
                    appState.currentMapRegion = region
                }
            )
            .ignoresSafeArea(edges: .top)

            VStack(spacing: 8) {
                // 頂部狀態與圖層控制列
                HStack(spacing: 6) {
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
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7)
                            .background(PeakLinkTheme.bgSurface.opacity(0.92))
                            .cornerRadius(10)
                    }

                    Button {
                        appState.is3DMapMode.toggle()
                    } label: {
                        Text(appState.is3DMapMode ? "3D" : "2D")
                            .font(.caption2.bold())
                            .foregroundColor(appState.is3DMapMode ? PeakLinkTheme.bgPrimary : PeakLinkTheme.textPrimary)
                            .padding(.horizontal, 9)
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
                        Text(appState.routePlanner.isPlanning ? "結束規劃" : "規劃")
                            .font(.caption2.bold())
                            .foregroundColor(appState.routePlanner.isPlanning ? PeakLinkTheme.bgPrimary : PeakLinkTheme.textPrimary)
                            .padding(.horizontal, 9)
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
                                    Text("\(appState.followReturnCountdownSec)s")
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

                // 底部：規劃工具列 或 活動數據列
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

struct PeakLinkMapViewRepresentable: UIViewRepresentable {
    var userLocation: GeoPoint?
    var activeRoute: GpxRoute?
    var liveTrackSegments: [[GeoPoint]]
    var nearestPoint: GeoPoint?
    var plannedSegments: [PlannedSegment]
    var plannedWaypoints: [GeoPoint]
    var isPlanning: Bool
    @Binding var followMode: Bool
    var layerMode: MapLayerMode
    var activeMbtilesUrl: URL?
    var is3DMode: Bool
    var onManualDrag: () -> Void
    var onTapCoordinate: (CLLocationCoordinate2D) -> Void
    var onRegionChanged: (MKCoordinateRegion) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = true
        map.showsCompass = true
        map.showsScale = true
        map.overrideUserInterfaceStyle = .dark
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        map.addGestureRecognizer(tap)
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 23.85, longitude: 121.05),
            span: MKCoordinateSpan(latitudeDelta: 0.4, longitudeDelta: 0.4)
        )
        map.setRegion(region, animated: false)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.parent = self

        // 切換底圖與離線圖磚層（僅在圖層改變時重建 Overlay，避免卡頓）
        let layerKey = "\(layerMode.rawValue)|\(activeMbtilesUrl?.lastPathComponent ?? "")"
        if context.coordinator.currentLayerKey != layerKey {
            context.coordinator.currentLayerKey = layerKey
            let tileOverlays = map.overlays.filter { $0 is MKTileOverlay }
            map.removeOverlays(tileOverlays)
            switch layerMode {
            case .standard:
                map.mapType = .standard
            case .satellite:
                map.mapType = .hybrid
            case .rudyMap:
                map.mapType = .standard
                let rudy = RudyTileOverlay()
                map.addOverlay(rudy, level: .aboveLabels)
            case .mbtiles:
                map.mapType = .standard
                if let url = activeMbtilesUrl, let mb = MbtilesTileOverlay(fileUrl: url) {
                    map.addOverlay(mb, level: .aboveLabels)
                }
            }
        }

        // 重繪路線與軌跡 Polyline
        let polys = map.overlays.filter { $0 is TaggedPolyline }
        map.removeOverlays(polys)
        map.removeAnnotations(map.annotations.filter { $0 is MKPointAnnotation })

        if let route = activeRoute, route.points.count >= 2 {
            let coords = route.points.map { $0.coordinate }
            let poly = TaggedPolyline(coordinates: coords, count: coords.count)
            poly.tag = "route"
            map.addOverlay(poly)
        }
        for seg in liveTrackSegments where seg.count >= 2 {
            let coords = seg.map { $0.coordinate }
            let poly = TaggedPolyline(coordinates: coords, count: coords.count)
            poly.tag = "track"
            map.addOverlay(poly)
        }
        if let u = userLocation, let n = nearestPoint {
            let poly = TaggedPolyline(coordinates: [u.coordinate, n.coordinate], count: 2)
            poly.tag = "return"
            map.addOverlay(poly)
        }
        for seg in plannedSegments where seg.points.count >= 2 {
            let coords = seg.points.map { $0.coordinate }
            let poly = TaggedPolyline(coordinates: coords, count: coords.count)
            poly.tag = seg.isStraightLine ? "plan_straight" : "plan_auto"
            map.addOverlay(poly)
        }
        if isPlanning {
            for (i, wp) in plannedWaypoints.enumerated() {
                let ann = MKPointAnnotation()
                ann.coordinate = wp.coordinate
                ann.title = i == 0 ? "起點" : (i == plannedWaypoints.count - 1 ? "終點" : "途經 \(i)")
                map.addAnnotation(ann)
            }
        }

        // 2D / 3D 地形傾角視角
        if context.coordinator.last3DMode != is3DMode {
            context.coordinator.last3DMode = is3DMode
            let cam = map.camera.copy() as! MKMapCamera
            cam.pitch = is3DMode ? 60 : 0
            map.setCamera(cam, animated: true)
        }

        if followMode && !isPlanning, let loc = userLocation {
            let region = MKCoordinateRegion(
                center: loc.coordinate,
                span: map.region.span.latitudeDelta > 0.2 ? MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015) : map.region.span
            )
            map.setRegion(region, animated: true)
        }
    }

    final class TaggedPolyline: MKPolyline {
        var tag: String = "route"
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: PeakLinkMapViewRepresentable
        var currentLayerKey: String = ""
        var last3DMode: Bool = false

        init(_ parent: PeakLinkMapViewRepresentable) { self.parent = parent }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard parent.isPlanning, let mapView = gesture.view as? MKMapView else { return }
            let pt = gesture.location(in: mapView)
            let coord = mapView.convert(pt, toCoordinateFrom: mapView)
            parent.onTapCoordinate(coord)
        }

        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            if let gestures = mapView.subviews.first?.gestureRecognizers,
               gestures.contains(where: { $0.state == .began || $0.state == .changed }) {
                DispatchQueue.main.async { self.parent.onManualDrag() }
            }
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            DispatchQueue.main.async { self.parent.onRegionChanged(mapView.region) }
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let tile = overlay as? MKTileOverlay {
                return MKTileOverlayRenderer(tileOverlay: tile)
            }
            guard let poly = overlay as? TaggedPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let r = MKPolylineRenderer(polyline: poly)
            switch poly.tag {
            case "track":
                r.strokeColor = UIColor(red: 0.22, green: 0.74, blue: 0.97, alpha: 1.0)
                r.lineWidth = 4
            case "return":
                r.strokeColor = UIColor(red: 0.96, green: 0.62, blue: 0.04, alpha: 1.0)
                r.lineWidth = 3
                r.lineDashPattern = [6, 4]
            case "plan_straight":
                r.strokeColor = UIColor(red: 0.66, green: 0.33, blue: 0.97, alpha: 1.0)
                r.lineWidth = 3.5
                r.lineDashPattern = [8, 5]
            case "plan_auto":
                r.strokeColor = UIColor(red: 0.13, green: 0.77, blue: 0.37, alpha: 1.0)
                r.lineWidth = 4.5
            default:
                r.strokeColor = UIColor(red: 1.0, green: 0.48, blue: 0.24, alpha: 1.0)
                r.lineWidth = 4
            }
            return r
        }
    }
}
