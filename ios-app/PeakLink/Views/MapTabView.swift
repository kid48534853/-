import SwiftUI
import MapKit

struct MapTabView: View {
    @EnvironmentObject var appState: AppState
    @State private var showReportSheet = false
    @State private var showPreviewSheet = false

    var body: some View {
        ZStack {
            PeakLinkMapViewRepresentable(
                userLocation: appState.currentLocation,
                activeRoute: appState.activeRoute,
                liveTrackSegments: appState.liveTrackSegments,
                nearestPoint: appState.showOffRouteBanner ? appState.offRouteEval.nearestPoint : nil,
                followMode: $appState.followMode,
                isSatellite: appState.isSatelliteMap,
                onManualDrag: { appState.onMapManualDrag() }
            )
            .ignoresSafeArea(edges: .top)

            VStack(spacing: 8) {
                // 頂部狀態膠囊
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(appState.currentLocation != nil ? PeakLinkTheme.accentBlue : PeakLinkTheme.accentRed)
                                .frame(width: 8, height: 8)
                            Text("iPhone GPS · \(appState.activityState.label)")
                                .font(.caption.bold())
                                .foregroundColor(PeakLinkTheme.textPrimary)
                        }
                        if let acc = appState.currentAccuracyM {
                            Text(String(format: "精度 ±%.0fm · %@", acc, appState.followMode ? "跟隨中" : "自由瀏覽"))
                                .font(.caption2)
                                .foregroundColor(PeakLinkTheme.textSecondary)
                        } else {
                            Text("搜尋衛星定位中...")
                                .font(.caption2)
                                .foregroundColor(PeakLinkTheme.textSecondary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(PeakLinkTheme.bgSurface.opacity(0.92))
                    .cornerRadius(14)

                    Spacer()

                    Button {
                        appState.isSatelliteMap.toggle()
                    } label: {
                        Text(appState.isSatelliteMap ? "衛星空照" : "標準地圖")
                            .font(.caption2.bold())
                            .foregroundColor(PeakLinkTheme.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(PeakLinkTheme.bgSurface.opacity(0.92))
                            .cornerRadius(14)
                    }
                }
                .padding(.horizontal, 12)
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
                    .padding(.horizontal, 12)
                }

                Spacer()

                // 右側懸浮操作按鈕
                HStack {
                    Spacer()
                    VStack(spacing: 10) {
                        Button {
                            showReportSheet = true
                        } label: {
                            Text("報平安")
                                .font(.caption2.bold())
                                .foregroundColor(PeakLinkTheme.bgPrimary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(PeakLinkTheme.accentGreen)
                                .clipShape(Capsule())
                        }

                        if appState.activeRoute != nil {
                            Button {
                                showPreviewSheet = true
                            } label: {
                                Text("預覽")
                                    .font(.caption2.bold())
                                    .foregroundColor(PeakLinkTheme.bgPrimary)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(PeakLinkTheme.accentBlue)
                                    .clipShape(Capsule())
                            }
                        }

                        Button {
                            appState.recenterFollowMode()
                        } label: {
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
                            Button {
                                appState.triggerManualLap()
                            } label: {
                                Text("計圈")
                                    .font(.caption2.bold())
                                    .foregroundColor(PeakLinkTheme.textPrimary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(PeakLinkTheme.bgElevated.opacity(0.94))
                                    .clipShape(Capsule())
                            }
                        }

                        Button {
                            appState.toggleRecording()
                        } label: {
                            Image(systemName: appState.activityState == .recording ? "pause.fill" : "record.circle")
                                .foregroundColor(appState.activityState == .recording ? PeakLinkTheme.accentRed : PeakLinkTheme.accentBlue)
                                .padding(10)
                                .background(PeakLinkTheme.bgSurface.opacity(0.92))
                                .clipShape(Circle())
                        }
                    }
                    .padding(.trailing, 12)
                }

                // 底部深色數據列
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
                        Button("存檔") {
                            appState.stopAndSaveTrack()
                        }
                        .font(.caption.bold())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(PeakLinkTheme.accentOrange)
                        .foregroundColor(PeakLinkTheme.bgPrimary)
                        .cornerRadius(8)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(PeakLinkTheme.bgSurface.opacity(0.96))
            }
        }
        .sheet(isPresented: $showReportSheet) {
            SafetyReportSheet(isEmbeddedTab: false)
                .environmentObject(appState)
        }
        .sheet(isPresented: $showPreviewSheet) {
            if let route = appState.activeRoute {
                RoutePreviewSheet(route: route)
                    .environmentObject(appState)
            }
        }
    }

    private func metricItem(title: String, value: String, color: Color = PeakLinkTheme.textPrimary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundColor(PeakLinkTheme.textSecondary)
            Text(value)
                .font(.subheadline.bold())
                .foregroundColor(color)
        }
    }
}

struct PeakLinkMapViewRepresentable: UIViewRepresentable {
    var userLocation: GeoPoint?
    var activeRoute: GpxRoute?
    var liveTrackSegments: [[GeoPoint]]
    var nearestPoint: GeoPoint?
    @Binding var followMode: Bool
    var isSatellite: Bool
    var onManualDrag: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = true
        map.showsCompass = true
        map.showsScale = true
        map.overrideUserInterfaceStyle = .dark
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 23.85, longitude: 121.05),
            span: MKCoordinateSpan(latitudeDelta: 0.4, longitudeDelta: 0.4)
        )
        map.setRegion(region, animated: false)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        map.mapType = isSatellite ? .hybrid : .standard
        map.removeOverlays(map.overlays)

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
            let coords = [u.coordinate, n.coordinate]
            let poly = TaggedPolyline(coordinates: coords, count: 2)
            poly.tag = "return"
            map.addOverlay(poly)
        }

        if followMode, let loc = userLocation {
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
        init(_ parent: PeakLinkMapViewRepresentable) { self.parent = parent }

        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            if let gestures = mapView.subviews.first?.gestureRecognizers,
               gestures.contains(where: { $0.state == .began || $0.state == .changed }) {
                DispatchQueue.main.async { self.parent.onManualDrag() }
            }
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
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
            default:
                r.strokeColor = UIColor(red: 1.0, green: 0.48, blue: 0.24, alpha: 1.0)
                r.lineWidth = 4
            }
            return r
        }
    }
}
