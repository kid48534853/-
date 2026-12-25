import Foundation
import UIKit

enum RouteColorPreset: String, CaseIterable, Identifiable, Codable {
    case magenta = "magenta"
    case vividOrange = "vivid_orange"
    case neonCyan = "neon_cyan"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .magenta: return "洋紅（預設）"
        case .vividOrange: return "亮橘"
        case .neonCyan: return "螢光青"
        }
    }

    var primaryUIColor: UIColor {
        switch self {
        case .magenta: return UIColor(red: 1.0, green: 0.08, blue: 0.58, alpha: 1.0)     // #FF1493
        case .vividOrange: return UIColor(red: 1.0, green: 0.42, blue: 0.0, alpha: 1.0)  // #FF6B00
        case .neonCyan: return UIColor(red: 0.0, green: 0.90, blue: 1.0, alpha: 1.0)     // #00E5FF
        }
    }

    var casingUIColor: UIColor {
        switch self {
        case .magenta, .vividOrange, .neonCyan:
            return UIColor(red: 0.04, green: 0.06, blue: 0.10, alpha: 0.92) // 深黑描邊 #0B0F19
        }
    }
}

enum RouteWidthPreset: String, CaseIterable, Identifiable, Codable {
    case thin = "thin"
    case standard = "standard"
    case thick = "thick"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .thin: return "細"
        case .standard: return "標準"
        case .thick: return "粗"
        }
    }

    var scaleMultiplier: CGFloat {
        switch self {
        case .thin: return 0.8
        case .standard: return 1.0
        case .thick: return 1.3
        }
    }
}

struct RouteVisualSettings: Codable, Equatable {
    var colorPreset: RouteColorPreset = .magenta
    var widthPreset: RouteWidthPreset = .standard
    var showDirectionArrows: Bool = true

    /// 依縮放層級動態調整主線寬度（小比例尺仍醒目，大比例尺不遮山徑細節）
    func primaryLineWidth(forZoom zoom: Double) -> CGFloat {
        let base: CGFloat
        if zoom < 10.5 {
            base = 3.2
        } else if zoom < 13.5 {
            base = 4.6
        } else {
            base = 5.6
        }
        return base * widthPreset.scaleMultiplier
    }

    func casingLineWidth(forZoom zoom: Double) -> CGFloat {
        primaryLineWidth(forZoom: zoom) + 3.2
    }
}

struct RouteArrowPoint: Identifiable {
    let id: Int
    let lat: Double
    let lon: Double
    let bearingDeg: Double
}

enum RouteArrowSampler {
    /// 沿路線等距取樣方向箭頭（上限 40 個，長路線維持滑動流暢，反轉路線自動反向）
    static func sampleArrows(points: [GeoPoint], maxCount: Int = 40) -> [RouteArrowPoint] {
        guard points.count >= 2 else { return [] }
        var cumDist = [Double](repeating: 0, count: points.count)
        for i in 1..<points.count {
            cumDist[i] = cumDist[i - 1] + points[i - 1].distanceMeters(to: points[i])
        }
        let total = cumDist.last ?? 0
        guard total >= 40.0 else { return [] }

        let targetSpacing = max(80.0, total / Double(max(1, maxCount)))
        var result: [RouteArrowPoint] = []
        var nextDist = targetSpacing * 0.5
        var segIdx = 0

        while nextDist < total - 20.0 && result.count < maxCount {
            while segIdx + 1 < points.count && cumDist[segIdx + 1] < nextDist {
                segIdx += 1
            }
            guard segIdx + 1 < points.count else { break }
            let a = points[segIdx]
            let b = points[segIdx + 1]
            let segLen = max(0.001, cumDist[segIdx + 1] - cumDist[segIdx])
            let t = (nextDist - cumDist[segIdx]) / segLen
            let lat = a.lat + t * (b.lat - a.lat)
            let lon = a.lon + t * (b.lon - a.lon)
            let brg = OffRouteDetector.bearingDeg(lat1: a.lat, lon1: a.lon, lat2: b.lat, lon2: b.lon)
            result.append(RouteArrowPoint(id: result.count, lat: lat, lon: lon, bearingDeg: brg))
            nextDist += targetSpacing
        }
        return result
    }

    /// 依導航最近投影點切分為已完成路段（淡化）與剩餘路段（高對比）
    static func splitRoute(points: [GeoPoint], nearestPoint: GeoPoint?) -> (completed: [GeoPoint], remaining: [GeoPoint]) {
        guard points.count >= 2, let np = nearestPoint else {
            return ([], points)
        }
        var bestIdx = 0
        var bestDist = Double.greatestFiniteMagnitude
        for i in points.indices {
            let d = points[i].distanceMeters(to: np)
            if d < bestDist {
                bestDist = d
                bestIdx = i
            }
        }
        if bestDist > 500.0 || bestIdx == 0 {
            return ([], points)
        }
        let completed = Array(points[0...bestIdx]) + [np]
        let remaining = [np] + Array(points[min(points.count - 1, bestIdx + 1)..<points.count])
        return (completed, remaining)
    }
}
