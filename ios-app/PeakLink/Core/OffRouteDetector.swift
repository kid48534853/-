import Foundation

/**
 * 1:1 移植 Android 版 OffRouteDetector：
 * - 點到最近線段垂直投影距離（非頂點距離）
 * - 連續 >= 3 點或 >= 10 秒確認偏離，回到門檻內 >= 3 點解除
 */
final class OffRouteDetector {
    var settings: OffRouteSettings = OffRouteSettings()
    private var routeId: String = ""
    private var routePoints: [GeoPoint] = []
    private var cumDistM: [Double] = []
    private var remAscM: [Double] = []
    private var totalDistM: Double = 0

    private var status: OffRouteStatus = .onRoute
    private var lastMatchedIdx: Int = -1
    private var sessionDisabled: Bool = false
    private var offStreak: Int = 0
    private var offStartMs: Int64 = 0
    private var lastAlertMs: Int64 = 0
    private var snoozeUntilMs: Int64 = 0
    private var rejoinStreak: Int = 0
    private var rejoinStartMs: Int64 = 0

    func setRoute(id: String, points: [GeoPoint]) {
        guard id != routeId || points.count != routePoints.count else { return }
        routeId = id
        routePoints = points
        buildTables()
        resetState()
    }

    func clearRoute() {
        routeId = ""
        routePoints = []
        cumDistM = []
        remAscM = []
        totalDistM = 0
        resetState()
    }

    func acknowledge(nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) {
        lastAlertMs = nowMs
    }

    func snooze(minutes: Int, nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) {
        snoozeUntilMs = nowMs + Int64(max(1, minutes)) * 60_000
        lastAlertMs = nowMs
    }

    func disableForSession() {
        sessionDisabled = true
        status = .disabled
        offStreak = 0
    }

    func resetSessionDisable() {
        sessionDisabled = false
        if settings.enabled { status = .onRoute }
    }

    func evaluate(
        curPos: GeoPoint,
        accuracyMeters: Double?,
        activityState: ActivityState,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> OffRouteEvaluation {
        guard routePoints.count >= 2 else {
            return OffRouteEvaluation(
                status: .onRoute, offRouteDistanceM: 0, nearestPoint: nil, returnBearingDeg: nil,
                completedDistKm: 0, remainingDistKm: 0, remainingAscentM: 0,
                shouldAlertNow: false, shouldNotifyRejoined: false
            )
        }

        let (matchedIdx, projPt, perpDist, returnBearing) = matchBestSegment(curPos)
        let completedM = (matchedIdx < cumDistM.count ? cumDistM[matchedIdx] : 0) + routePoints[matchedIdx].distanceMeters(to: projPt)
        let remKm = max(0, totalDistM - completedM) / 1000.0
        let remAsc = (matchedIdx + 1 < remAscM.count) ? remAscM[matchedIdx + 1] : 0

        if !settings.enabled || sessionDisabled {
            return OffRouteEvaluation(
                status: .disabled, offRouteDistanceM: perpDist, nearestPoint: projPt, returnBearingDeg: returnBearing,
                completedDistKm: completedM / 1000.0, remainingDistKm: remKm, remainingAscentM: remAsc,
                shouldAlertNow: false, shouldNotifyRejoined: false
            )
        }

        if activityState != .recording {
            offStreak = 0
            return OffRouteEvaluation(
                status: .onRoute, offRouteDistanceM: perpDist, nearestPoint: projPt, returnBearingDeg: returnBearing,
                completedDistKm: completedM / 1000.0, remainingDistKm: remKm, remainingAscentM: remAsc,
                shouldAlertNow: false, shouldNotifyRejoined: false
            )
        }

        if let acc = accuracyMeters, acc > 35.0 {
            return OffRouteEvaluation(
                status: .uncertain, offRouteDistanceM: perpDist, nearestPoint: projPt, returnBearingDeg: returnBearing,
                completedDistKm: completedM / 1000.0, remainingDistKm: remKm, remainingAscentM: remAsc,
                shouldAlertNow: false, shouldNotifyRejoined: false
            )
        }

        let effectiveTh = Double(settings.thresholdMeters) + min(15.0, (accuracyMeters ?? 4.0) * 0.5)
        var shouldAlert = false
        var shouldRejoined = false

        if perpDist > effectiveTh {
            rejoinStreak = 0
            rejoinStartMs = 0
            if offStartMs == 0 { offStartMs = nowMs }
            offStreak += 1

            if status == .confirmed || status == .returning {
                status = .confirmed
                let repeatDue = settings.repeatIntervalSec > 0 && (nowMs - lastAlertMs) >= Int64(settings.repeatIntervalSec) * 1000
                if nowMs >= snoozeUntilMs && repeatDue {
                    shouldAlert = true
                    lastAlertMs = nowMs
                }
            } else if offStreak >= 3 || (nowMs - offStartMs) >= 10_000 {
                status = .confirmed
                shouldAlert = true
                lastAlertMs = nowMs
            } else {
                status = .candidate
            }
        } else {
            offStreak = 0
            offStartMs = 0
            if status == .confirmed || status == .returning {
                if rejoinStartMs == 0 { rejoinStartMs = nowMs }
                rejoinStreak += 1
                if rejoinStreak >= 3 || (nowMs - rejoinStartMs) >= 5_000 {
                    status = .rejoined
                    shouldRejoined = true
                    rejoinStreak = 0
                    rejoinStartMs = 0
                } else {
                    status = .returning
                }
            } else {
                status = .onRoute
            }
        }

        return OffRouteEvaluation(
            status: status, offRouteDistanceM: perpDist, nearestPoint: projPt, returnBearingDeg: returnBearing,
            completedDistKm: completedM / 1000.0, remainingDistKm: remKm, remainingAscentM: remAsc,
            shouldAlertNow: shouldAlert, shouldNotifyRejoined: shouldRejoined
        )
    }

    private func matchBestSegment(_ p: GeoPoint) -> (Int, GeoPoint, Double, Double) {
        let lastSeg = routePoints.count - 2
        let start = lastMatchedIdx >= 0 ? max(0, lastMatchedIdx - 3) : 0
        let end = lastMatchedIdx >= 0 ? min(lastSeg, lastMatchedIdx + 15) : lastSeg

        var bestIdx = start
        var bestDist = Double.greatestFiniteMagnitude
        var bestProj = routePoints[start]
        var bestBearing = 0.0

        for i in start...end {
            let (proj, dist, bearing) = Self.project(p, routePoints[i], routePoints[i + 1])
            if dist < bestDist {
                bestDist = dist
                bestIdx = i
                bestProj = proj
                bestBearing = bearing
            }
        }
        lastMatchedIdx = bestIdx
        return (bestIdx, bestProj, bestDist, bestBearing)
    }

    private func buildTables() {
        cumDistM = [Double](repeating: 0, count: routePoints.count)
        remAscM = [Double](repeating: 0, count: routePoints.count)
        guard routePoints.count >= 2 else { totalDistM = 0; return }
        for i in 1..<routePoints.count {
            cumDistM[i] = cumDistM[i - 1] + routePoints[i - 1].distanceMeters(to: routePoints[i])
        }
        totalDistM = cumDistM.last ?? 0
        for i in stride(from: routePoints.count - 2, through: 0, by: -1) {
            let gain = max(0, (routePoints[i + 1].ele ?? 0) - (routePoints[i].ele ?? 0))
            remAscM[i] = remAscM[i + 1] + gain
        }
    }

    private func resetState() {
        status = (settings.enabled && !sessionDisabled) ? .onRoute : .disabled
        lastMatchedIdx = -1
        offStreak = 0
        offStartMs = 0
        rejoinStreak = 0
        rejoinStartMs = 0
    }

    static func project(_ p: GeoPoint, _ a: GeoPoint, _ b: GeoPoint) -> (GeoPoint, Double, Double) {
        let cosLat = cos(p.lat * .pi / 180.0)
        let mLat = 111_320.0
        let mLon = 111_320.0 * cosLat
        let ax = (a.lon - p.lon) * mLon
        let ay = (a.lat - p.lat) * mLat
        let bx = (b.lon - p.lon) * mLon
        let by = (b.lat - p.lat) * mLat
        let dx = bx - ax
        let dy = by - ay
        let lenSq = dx * dx + dy * dy
        let t = lenSq < 1e-6 ? 0.0 : min(1.0, max(0.0, -(ax * dx + ay * dy) / lenSq))
        let px = ax + t * dx
        let py = ay + t * dy
        let dist = sqrt(px * px + py * py)
        let projLat = a.lat + t * (b.lat - a.lat)
        let projLon = a.lon + t * (b.lon - a.lon)
        let projEle: Double? = (a.ele != nil && b.ele != nil) ? (a.ele! + t * (b.ele! - a.ele!)) : nil
        let bearing = bearingDeg(lat1: p.lat, lon1: p.lon, lat2: projLat, lon2: projLon)
        return (GeoPoint(lat: projLat, lon: projLon, ele: projEle), dist, bearing)
    }

    static func bearingDeg(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let phi1 = lat1 * .pi / 180.0
        let phi2 = lat2 * .pi / 180.0
        let dLon = (lon2 - lon1) * .pi / 180.0
        let y = sin(dLon) * cos(phi2)
        let x = cos(phi1) * sin(phi2) - sin(phi1) * cos(phi2) * cos(dLon)
        return fmod((atan2(y, x) * 180.0 / .pi) + 360.0, 360.0)
    }

    static func compassText(for deg: Double) -> String {
        let idx = Int(fmod(deg + 22.5, 360.0) / 45.0)
        switch idx {
        case 0: return "↑ 正北"
        case 1: return "↗ 東北"
        case 2: return "→ 正東"
        case 3: return "↘ 東南"
        case 4: return "↓ 正南"
        case 5: return "↙ 西南"
        case 6: return "← 正西"
        default: return "↖ 西北"
        }
    }
}
