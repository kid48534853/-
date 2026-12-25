import SwiftUI
import MapLibre

/**
 * MapLibre Native iOS (7.1.0) 離線向量魯地圖視圖：
 * - 顯眼高對比規劃路徑（深色描邊 + 主色 + 方向箭頭 + 已完成/剩餘分色）
 * - 自訂 28x28 pt 三角形自身定位點（中心對準座標、尖端指向目前方向、精度差/逾時灰空心）
 */
struct MapLibreVectorView: UIViewRepresentable {
    var styleUrl: URL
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
    var is3DMode: Bool
    var baiyueSettings: BaiyueStyleSettings
    var onManualDrag: () -> Void
    var onTapCoordinate: (CLLocationCoordinate2D) -> Void
    var onRegionChanged: (CLLocationCoordinate2D, Double) -> Void
    var onMapHeadingChanged: (Double) -> Void
    var onSelectPoi: (MountainPoi) -> Void
    var onSelectUserLocation: () -> Void
    var mapDiag: MapDiagnosticsMonitor

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MLNMapView {
        let map = MLNMapView(frame: .zero, styleURL: styleUrl)
        map.delegate = context.coordinator
        map.showsUserLocation = false
        map.compassView.isHidden = false
        map.isScrollEnabled = true
        map.isZoomEnabled = true
        map.isRotateEnabled = true
        map.isPitchEnabled = true
        map.setCenter(CLLocationCoordinate2D(latitude: 23.85, longitude: 121.05), zoomLevel: 7.5, animated: false)

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.cancelsTouchesInView = false
        tap.isEnabled = isPlanning
        context.coordinator.planTapGesture = tap
        map.addGestureRecognizer(tap)
        return map
    }

    func updateUIView(_ map: MLNMapView, context: Context) {
        let coord = context.coordinator
        coord.parent = self
        coord.planTapGesture?.isEnabled = isPlanning

        if coord.lastStyleUrl != styleUrl {
            coord.lastStyleUrl = styleUrl
            map.styleURL = styleUrl
        }

        if let style = map.style {
            coord.updateOverlays(style: style, zoom: map.zoomLevel)
        }

        // 更新三角形自身定位點與方向
        if let loc = userLocation {
            if let ua = coord.userAnnotation {
                ua.coordinate = loc.coordinate
            } else {
                let ua = MLNUserTriangleAnnotation()
                ua.coordinate = loc.coordinate
                coord.userAnnotation = ua
                map.addAnnotation(ua)
            }
            if let uv = map.view(for: coord.userAnnotation!) {
                let img = MapMarkerRenderer.renderUserTriangle(uncertain: isLocationUncertain)
                (uv.subviews.first as? UIImageView)?.image = img
                let relDeg = (userHeadingDeg ?? 0) - map.camera.heading
                uv.transform = CGAffineTransform(rotationAngle: CGFloat(relDeg * .pi / 180.0))
            }
        }

        // 更新路線方向箭頭與起終點
        let arrowKey = "\(activeRoute?.id ?? "")|\(activeRoute?.points.count ?? 0)|\(routeVisualSettings.showDirectionArrows)|\(plannedWaypoints.count)|\(isPlanning)"
        if coord.lastArrowKey != arrowKey {
            coord.lastArrowKey = arrowKey
            if let old = map.annotations?.filter({ $0 is MLNRouteArrowAnnotation || $0 is MLNWaypointAnnotation }) {
                map.removeAnnotations(old)
            }
            if let route = activeRoute, route.points.count >= 2 {
                if routeVisualSettings.showDirectionArrows {
                    let arrows = RouteArrowSampler.sampleArrows(points: route.points)
                    map.addAnnotations(arrows.map { MLNRouteArrowAnnotation(point: $0) })
                }
                if let f = route.points.first {
                    map.addAnnotation(MLNWaypointAnnotation(coord: f.coordinate, label: "起", fillColor: UIColor(red: 0.13, green: 0.77, blue: 0.37, alpha: 1.0)))
                }
                if let l = route.points.last {
                    map.addAnnotation(MLNWaypointAnnotation(coord: l.coordinate, label: "終", fillColor: UIColor(red: 0.94, green: 0.27, blue: 0.27, alpha: 1.0)))
                }
            }
            if isPlanning {
                for (i, wp) in plannedWaypoints.enumerated() {
                    let label = i == 0 ? "起" : (i == plannedWaypoints.count - 1 ? "終" : "\(i)")
                    let color = i == 0
                        ? UIColor(red: 0.13, green: 0.77, blue: 0.37, alpha: 1.0)
                        : (i == plannedWaypoints.count - 1 ? UIColor(red: 0.94, green: 0.27, blue: 0.27, alpha: 1.0) : UIColor(red: 0.96, green: 0.62, blue: 0.04, alpha: 1.0))
                    map.addAnnotation(MLNWaypointAnnotation(coord: wp.coordinate, label: label, fillColor: color))
                }
            }
        }

        // 百岳分級標註
        let zoom = map.zoomLevel
        let tier = TaiwanBaiyueData.zoomTier(for: zoom)
        let bKey = "\(baiyueSettings.enabled)|\(baiyueSettings.showPeaks)|\(baiyueSettings.showHutsAndWater)|\(tier)"
        if coord.lastBaiyueKey != bKey {
            coord.lastBaiyueKey = bKey
            if let old = map.annotations?.filter({ $0 is MLNBaiyueAnnotation }) {
                map.removeAnnotations(old)
            }
            let pois = TaiwanBaiyueData.visiblePois(forZoom: zoom, settings: baiyueSettings)
            map.addAnnotations(pois.map { MLNBaiyueAnnotation(poi: $0) })
        }

        // 單一 MLNMapCamera 合併更新（中心 + 前進方向 + 傾角，保留目前 altitude 縮放高度）
        let modeChanged = coord.lastOrientationMode != orientationMode
        if modeChanged { coord.lastOrientationMode = orientationMode }

        let pitchChanged = coord.last3DMode != is3DMode
        if pitchChanged { coord.last3DMode = is3DMode }

        let shouldForce = coord.lastRecenterTrigger != recenterTrigger
        if shouldForce { coord.lastRecenterTrigger = recenterTrigger }

        if !coord.isGestureActive {
            let now = Date()
            var targetCenter = map.centerCoordinate
            var targetHeading = map.camera.heading
            var shouldUpdate = false

            if followMode && !isPlanning, let loc = userLocation {
                let moved = coord.lastFollowedLoc?.distanceMeters(to: loc) ?? Double.greatestFiniteMagnitude
                if shouldForce || moved >= 5.0 || (now.timeIntervalSince(coord.lastFollowMoveAt) >= 1.5 && moved >= 2.0) {
                    targetCenter = loc.coordinate
                    coord.lastFollowedLoc = loc
                    coord.lastFollowMoveAt = now
                    shouldUpdate = true
                }
            }

            if orientationMode == .northUp && (modeChanged || shouldForce) {
                if abs(HeadingEngine.shortestAngleDelta(from: map.camera.heading, to: 0)) >= 1.0 {
                    targetHeading = 0
                    shouldUpdate = true
                }
            } else if orientationMode == .courseUp && followMode && !isPlanning, let hdg = userHeadingDeg {
                let hdgDelta = abs(HeadingEngine.shortestAngleDelta(from: map.camera.heading, to: hdg))
                if modeChanged || shouldForce || (hdgDelta >= 3.5 && now.timeIntervalSince(coord.lastHeadingUpdateAt) >= 0.4) {
                    targetHeading = hdg
                    coord.lastHeadingUpdateAt = now
                    shouldUpdate = true
                }
            }

            if pitchChanged {
                shouldUpdate = true
            }

            if shouldUpdate {
                let cam = map.camera.copy() as! MLNMapCamera
                cam.centerCoordinate = targetCenter
                cam.heading = targetHeading
                cam.pitch = is3DMode ? 55 : 0
                map.setCamera(cam, animated: true)
            }
        }
    }

    final class MLNBaiyueAnnotation: MLNPointAnnotation {
        let poi: MountainPoi
        init(poi: MountainPoi) {
            self.poi = poi
            super.init()
            self.coordinate = poi.coordinate
            self.title = poi.shortTitle
        }
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }

    final class MLNUserTriangleAnnotation: MLNPointAnnotation {
        override init() {
            super.init()
            self.title = "目前位置"
        }
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }

    final class MLNRouteArrowAnnotation: MLNPointAnnotation {
        let bearingDeg: Double
        init(point: RouteArrowPoint) {
            self.bearingDeg = point.bearingDeg
            super.init()
            self.coordinate = CLLocationCoordinate2D(latitude: point.lat, longitude: point.lon)
        }
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }

    final class MLNWaypointAnnotation: MLNPointAnnotation {
        let label: String
        let fillColor: UIColor
        init(coord: CLLocationCoordinate2D, label: String, fillColor: UIColor) {
            self.label = label
            self.fillColor = fillColor
            super.init()
            self.coordinate = coord
            self.title = label
        }
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }

    final class Coordinator: NSObject, MLNMapViewDelegate {
        var parent: MapLibreVectorView
        var lastStyleUrl: URL?
        var lastBaiyueKey: String = ""
        var lastArrowKey: String = ""
        var lastOverlaySig: String = ""
        var last3DMode: Bool = false
        var lastOrientationMode: MapOrientationMode = .northUp
        var lastHeadingUpdateAt: Date = .distantPast
        var lastRecenterTrigger: Int = 0
        var isGestureActive: Bool = false
        var lastFollowedLoc: GeoPoint?
        var lastFollowMoveAt: Date = .distantPast
        weak var planTapGesture: UITapGestureRecognizer?
        var userAnnotation: MLNUserTriangleAnnotation?

        init(_ parent: MapLibreVectorView) { self.parent = parent }

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            lastOverlaySig = ""
            updateOverlays(style: style, zoom: mapView.zoomLevel)
        }

        func updateOverlays(style: MLNStyle, zoom: Double) {
            let trackCount = parent.liveTrackSegments.reduce(0) { $0 + $1.count }
            let vs = parent.routeVisualSettings
            let sig = "\(parent.activeRoute?.id ?? "")|\(parent.activeRoute?.points.count ?? 0)|\(parent.liveTrackSegments.count)|\(trackCount)|\(parent.plannedSegments.count)|\(parent.showReturnLine)|\(parent.nearestPoint?.lat ?? 0)|\(vs.colorPreset.rawValue)|\(vs.widthPreset.rawValue)|\(Int(zoom))"
            guard sig != lastOverlaySig else { return }
            lastOverlaySig = sig

            let mainW = Double(vs.primaryLineWidth(forZoom: zoom))
            let caseW = Double(vs.casingLineWidth(forZoom: zoom))
            let primary = vs.colorPreset.primaryUIColor
            let casing = vs.colorPreset.casingUIColor

            // 1. 導航路線：深色描邊 + 主色（已完成淡化 / 剩餘高對比）
            if let route = parent.activeRoute, route.points.count >= 2 {
                let split = RouteArrowSampler.splitRoute(points: route.points, nearestPoint: parent.nearestPoint)
                setPolylineLayer(style: style, id: "pl-route-done-case", lines: split.completed.count >= 2 ? [split.completed.map { $0.coordinate }] : [], color: casing.withAlphaComponent(0.45), width: caseW)
                setPolylineLayer(style: style, id: "pl-route-done", lines: split.completed.count >= 2 ? [split.completed.map { $0.coordinate }] : [], color: primary.withAlphaComponent(0.40), width: mainW)
                setPolylineLayer(style: style, id: "pl-route-case", lines: split.remaining.count >= 2 ? [split.remaining.map { $0.coordinate }] : [], color: casing, width: caseW)
                setPolylineLayer(style: style, id: "pl-route-main", lines: split.remaining.count >= 2 ? [split.remaining.map { $0.coordinate }] : [], color: primary, width: mainW)
            } else {
                setPolylineLayer(style: style, id: "pl-route-done-case", lines: [], color: .clear, width: 1)
                setPolylineLayer(style: style, id: "pl-route-done", lines: [], color: .clear, width: 1)
                setPolylineLayer(style: style, id: "pl-route-case", lines: [], color: .clear, width: 1)
                setPolylineLayer(style: style, id: "pl-route-main", lines: [], color: .clear, width: 1)
            }

            // 2. 規劃草稿自動吸附路線（顯眼主色 + 描邊）
            let autoLines = parent.plannedSegments.filter { !$0.isStraightLine && $0.points.count >= 2 }.map { $0.points.map { $0.coordinate } }
            setPolylineLayer(style: style, id: "pl-plan-case", lines: autoLines, color: casing, width: caseW)
            setPolylineLayer(style: style, id: "pl-plan-auto", lines: autoLines, color: primary, width: mainW)
            // 3. 規劃手繪直線（紫）
            setPolylineLayer(style: style, id: "pl-plan-straight", lines: parent.plannedSegments.filter { $0.isStraightLine && $0.points.count >= 2 }.map { $0.points.map { $0.coordinate } }, color: UIColor(red: 0.66, green: 0.33, blue: 0.97, alpha: 1.0), width: 3.5)
            // 4. 實際記錄軌跡（水藍）
            setPolylineLayer(style: style, id: "pl-track", lines: parent.liveTrackSegments.filter { $0.count >= 2 }.map { $0.map { $0.coordinate } }, color: UIColor(red: 0.22, green: 0.74, blue: 0.97, alpha: 1.0), width: 3.8)
            // 5. 偏離返回提示線（黃）
            if parent.showReturnLine, let u = parent.userLocation, let n = parent.nearestPoint {
                setPolylineLayer(style: style, id: "pl-return", lines: [[u.coordinate, n.coordinate]], color: UIColor(red: 0.96, green: 0.62, blue: 0.04, alpha: 1.0), width: 3.0)
            } else {
                setPolylineLayer(style: style, id: "pl-return", lines: [], color: .clear, width: 1.0)
            }
        }

        private func setPolylineLayer(style: MLNStyle, id: String, lines: [[CLLocationCoordinate2D]], color: UIColor, width: Double) {
            let features = lines.map { coords -> MLNPolylineFeature in
                var mutable = coords
                return MLNPolylineFeature(coordinates: &mutable, count: UInt(mutable.count))
            }
            let collection = MLNShapeCollectionFeature(shapes: features)
            if let src = style.source(withIdentifier: id) as? MLNShapeSource {
                src.shape = collection
                if let layer = style.layer(withIdentifier: "\(id)-layer") as? MLNLineStyleLayer {
                    layer.lineColor = NSExpression(forConstantValue: color)
                    layer.lineWidth = NSExpression(forConstantValue: width)
                }
            } else {
                let src = MLNShapeSource(identifier: id, shape: collection, options: nil)
                style.addSource(src)
                let layer = MLNLineStyleLayer(identifier: "\(id)-layer", source: src)
                layer.lineColor = NSExpression(forConstantValue: color)
                layer.lineWidth = NSExpression(forConstantValue: width)
                layer.lineCap = NSExpression(forConstantValue: "round")
                layer.lineJoin = NSExpression(forConstantValue: "round")
                style.addLayer(layer)
            }
        }

        func mapView(_ mapView: MLNMapView, viewFor annotation: MLNAnnotation) -> MLNAnnotationView? {
            if let ua = annotation as? MLNUserTriangleAnnotation {
                let id = "mln_user_tri"
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: id) ?? MLNAnnotationView(annotation: ua, reuseIdentifier: id)
                view.bounds = CGRect(x: 0, y: 0, width: 28, height: 28)
                view.subviews.forEach { $0.removeFromSuperview() }
                let iv = UIImageView(image: MapMarkerRenderer.renderUserTriangle(uncertain: parent.isLocationUncertain))
                iv.frame = view.bounds
                view.addSubview(iv)
                let relDeg = (parent.userHeadingDeg ?? 0) - mapView.camera.heading
                view.transform = CGAffineTransform(rotationAngle: CGFloat(relDeg * .pi / 180.0))
                return view
            }
            if let aa = annotation as? MLNRouteArrowAnnotation {
                let id = "mln_route_arrow"
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: id) ?? MLNAnnotationView(annotation: aa, reuseIdentifier: id)
                view.bounds = CGRect(x: 0, y: 0, width: 16, height: 16)
                view.subviews.forEach { $0.removeFromSuperview() }
                let iv = UIImageView(image: MapMarkerRenderer.renderRouteChevron(color: parent.routeVisualSettings.colorPreset.primaryUIColor))
                iv.frame = view.bounds
                view.addSubview(iv)
                let rel = aa.bearingDeg - mapView.camera.heading
                view.transform = CGAffineTransform(rotationAngle: CGFloat(rel * .pi / 180.0))
                return view
            }
            if let wp = annotation as? MLNWaypointAnnotation {
                let id = "mln_wp_badge"
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: id) ?? MLNAnnotationView(annotation: wp, reuseIdentifier: id)
                view.bounds = CGRect(x: 0, y: 0, width: 24, height: 24)
                view.subviews.forEach { $0.removeFromSuperview() }
                let iv = UIImageView(image: MapMarkerRenderer.renderWaypointBadge(label: wp.label, fillColor: wp.fillColor))
                iv.frame = view.bounds
                view.addSubview(iv)
                return view
            }
            return nil
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard parent.isPlanning, let mapView = gesture.view as? MLNMapView else { return }
            let pt = gesture.location(in: mapView)
            let coord = mapView.convert(pt, toCoordinateFrom: mapView)
            parent.onTapCoordinate(coord)
        }

        func mapView(_ mapView: MLNMapView, didSelect annotation: MLNAnnotation) {
            if let ba = annotation as? MLNBaiyueAnnotation {
                DispatchQueue.main.async { self.parent.onSelectPoi(ba.poi) }
                mapView.deselectAnnotation(ba, animated: false)
            } else if annotation is MLNUserTriangleAnnotation {
                DispatchQueue.main.async { self.parent.onSelectUserLocation() }
                mapView.deselectAnnotation(annotation, animated: false)
            }
        }

        func mapView(_ mapView: MLNMapView, regionWillChangeWith reason: MLNCameraChangeReason, animated: Bool) {
            if reason.contains(.gesturePan) || reason.contains(.gesturePinch) || reason.contains(.gestureRotate) || reason.contains(.gestureTilt) {
                isGestureActive = true
                DispatchQueue.main.async { self.parent.onManualDrag() }
            }
        }

        func mapView(_ mapView: MLNMapView, regionDidChangeWith reason: MLNCameraChangeReason, animated: Bool) {
            isGestureActive = false
            if let ua = userAnnotation, let uv = mapView.view(for: ua) {
                let relDeg = (parent.userHeadingDeg ?? 0) - mapView.camera.heading
                uv.transform = CGAffineTransform(rotationAngle: CGFloat(relDeg * .pi / 180.0))
            }
            for ann in mapView.annotations ?? [] {
                if let aa = ann as? MLNRouteArrowAnnotation, let av = mapView.view(for: aa) {
                    let rel = aa.bearingDeg - mapView.camera.heading
                    av.transform = CGAffineTransform(rotationAngle: CGFloat(rel * .pi / 180.0))
                }
            }
            if let style = mapView.style {
                updateOverlays(style: style, zoom: mapView.zoomLevel)
            }
            parent.onMapHeadingChanged(mapView.camera.heading)
            parent.onRegionChanged(mapView.centerCoordinate, mapView.zoomLevel)
        }
    }
}
