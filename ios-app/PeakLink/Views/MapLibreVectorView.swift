import SwiftUI
import MapLibre

/**
 * MapLibre Native iOS (7.1.0) 離線向量魯地圖視圖：
 * - Metal GPU 算繪全台灣 MOI_OSM_Taiwan_TOPO_Rudy.pmtiles（10m 等高線、山徑、林道、水系、登山路線）
 * - 透過 LocalPmTilesServer (127.0.0.1) 100% 飛航模式離線讀取
 * - 使用原生 MLNCameraChangeReason 分離手勢與跟隨模式，60 FPS 滑動零搶奪
 */
struct MapLibreVectorView: UIViewRepresentable {
    var styleUrl: URL
    var userLocation: GeoPoint?
    var activeRoute: GpxRoute?
    var liveTrackSegments: [[GeoPoint]]
    var nearestPoint: GeoPoint?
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
    var onSelectPoi: (MountainPoi) -> Void
    var mapDiag: MapDiagnosticsMonitor

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MLNMapView {
        let map = MLNMapView(frame: .zero, styleURL: styleUrl)
        map.delegate = context.coordinator
        map.showsUserLocation = true
        map.compassView.isHidden = false
        map.setCenter(CLLocationCoordinate2D(latitude: 23.85, longitude: 121.05), zoomLevel: 7.5, animated: false)

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.cancelsTouchesInView = false
        map.addGestureRecognizer(tap)
        return map
    }

    func updateUIView(_ map: MLNMapView, context: Context) {
        let coord = context.coordinator
        coord.parent = self

        if coord.lastStyleUrl != styleUrl {
            coord.lastStyleUrl = styleUrl
            map.styleURL = styleUrl
        }

        if let style = map.style {
            coord.updateOverlays(style: style, activeRoute: activeRoute, liveTrackSegments: liveTrackSegments, nearestPoint: nearestPoint, plannedSegments: plannedSegments, userLocation: userLocation)
        }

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

        if coord.last3DMode != is3DMode {
            coord.last3DMode = is3DMode
            let cam = map.camera.copy() as! MLNMapCamera
            cam.pitch = is3DMode ? 55 : 0
            map.setCamera(cam, animated: true)
        }

        let shouldForce = coord.lastRecenterTrigger != recenterTrigger
        if shouldForce { coord.lastRecenterTrigger = recenterTrigger }

        if followMode && !isPlanning && !coord.isGestureActive, let loc = userLocation {
            let now = Date()
            let moved = coord.lastFollowedLoc?.distanceMeters(to: loc) ?? Double.greatestFiniteMagnitude
            if shouldForce || moved >= 5.0 || (now.timeIntervalSince(coord.lastFollowMoveAt) >= 1.5 && moved >= 2.0) {
                coord.lastFollowedLoc = loc
                coord.lastFollowMoveAt = now
                map.setCenter(loc.coordinate, animated: true)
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

    final class Coordinator: NSObject, MLNMapViewDelegate {
        var parent: MapLibreVectorView
        var lastStyleUrl: URL?
        var lastBaiyueKey: String = ""
        var lastOverlaySig: String = ""
        var last3DMode: Bool = false
        var lastRecenterTrigger: Int = 0
        var isGestureActive: Bool = false
        var lastFollowedLoc: GeoPoint?
        var lastFollowMoveAt: Date = .distantPast

        init(_ parent: MapLibreVectorView) { self.parent = parent }

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            lastOverlaySig = ""
            updateOverlays(
                style: style,
                activeRoute: parent.activeRoute,
                liveTrackSegments: parent.liveTrackSegments,
                nearestPoint: parent.nearestPoint,
                plannedSegments: parent.plannedSegments,
                userLocation: parent.userLocation
            )
        }

        func updateOverlays(
            style: MLNStyle,
            activeRoute: GpxRoute?,
            liveTrackSegments: [[GeoPoint]],
            nearestPoint: GeoPoint?,
            plannedSegments: [PlannedSegment],
            userLocation: GeoPoint?
        ) {
            let trackCount = liveTrackSegments.reduce(0) { $0 + $1.count }
            let sig = "\(activeRoute?.id ?? "")|\(activeRoute?.points.count ?? 0)|\(liveTrackSegments.count)|\(trackCount)|\(plannedSegments.count)|\(nearestPoint?.lat ?? 0)"
            guard sig != lastOverlaySig else { return }
            lastOverlaySig = sig

            // 導航路線（橘）
            setPolylineLayer(style: style, id: "pl-route", lines: (activeRoute?.points.count ?? 0) >= 2 ? [activeRoute!.points.map { $0.coordinate }] : [], color: UIColor(red: 1.0, green: 0.48, blue: 0.24, alpha: 1.0), width: 4.0)
            // 即時多段軌跡（藍）
            setPolylineLayer(style: style, id: "pl-track", lines: liveTrackSegments.filter { $0.count >= 2 }.map { $0.map { $0.coordinate } }, color: UIColor(red: 0.22, green: 0.74, blue: 0.97, alpha: 1.0), width: 4.0)
            // 規劃自動吸附路線（綠）
            setPolylineLayer(style: style, id: "pl-plan-auto", lines: plannedSegments.filter { !$0.isStraightLine && $0.points.count >= 2 }.map { $0.points.map { $0.coordinate } }, color: UIColor(red: 0.13, green: 0.77, blue: 0.37, alpha: 1.0), width: 4.5)
            // 規劃手繪直線（紫）
            setPolylineLayer(style: style, id: "pl-plan-straight", lines: plannedSegments.filter { $0.isStraightLine && $0.points.count >= 2 }.map { $0.points.map { $0.coordinate } }, color: UIColor(red: 0.66, green: 0.33, blue: 0.97, alpha: 1.0), width: 3.5)
            // 偏離返回提示線（黃）
            if let u = userLocation, let n = nearestPoint {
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
            parent.onRegionChanged(mapView.centerCoordinate, mapView.zoomLevel)
            parent.mapDiag.logMapSnapshot(
                mode: parent.followMode ? .following : .freeBrowse,
                gestureState: "mln_did_change",
                centerLat: mapView.centerCoordinate.latitude,
                centerLon: mapView.centerCoordinate.longitude,
                zoom: mapView.zoomLevel,
                heading: mapView.camera.heading,
                isAnimating: animated,
                locLat: parent.userLocation?.lat,
                locLon: parent.userLocation?.lon,
                locSource: "maplibre_pmtiles",
                locAcc: nil,
                detail: "vector_60fps"
            )
        }
    }
}
