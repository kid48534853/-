import Foundation

enum HeadingSource: String, Codable {
    case gpsCourse = "gps_course"
    case compass = "compass"
    case watchHeading = "watch_heading"
    case lastValid = "last_valid"
    case none = "none"

    var label: String {
        switch self {
        case .gpsCourse: return "GPS 前進方向"
        case .compass: return "手機羅盤"
        case .watchHeading: return "手錶方向"
        case .lastValid: return "最後有效方向"
        case .none: return "無方向資料"
        }
    }
}

enum MapOrientationMode: String, CaseIterable, Identifiable, Codable {
    case northUp = "north_up"
    case courseUp = "course_up"
    case freeRotate = "free_rotate"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .northUp: return "北向上"
        case .courseUp: return "前進向上"
        case .freeRotate: return "自由旋轉"
        }
    }
}

/**
 * 三角形定位點與「前進方向向上」共用的方向平滑引擎：
 * - 圓形平均 EMA（sin/cos 向量平滑，alpha = 0.28），徹底解決 359° ↔ 0° 跳動
 * - 2.5° 遲滯去抖，避免靜止或低速時左右抖動
 * - 移動中（速度 >= 0.8 m/s）優先使用 GPS course over ground；靜止/低速退回手機羅盤或最後有效方向
 */
final class HeadingEngine {
    private let emaAlpha: Double = 0.28
    private let deadbandDeg: Double = 2.5
    private let movingSpeedThresholdMps: Double = 0.8
    private let poorAccuracyMeters: Double = 35.0
    private let staleTimeoutSec: TimeInterval = 15.0

    private var sinSum: Double = 0
    private var cosSum: Double = 1
    private var hasInitialized: Bool = false

    private(set) var smoothedHeadingDeg: Double?
    private(set) var currentSource: HeadingSource = .none
    private(set) var lastLocationAt: Date?
    private(set) var lastAccuracyM: Double?
    private(set) var lastGpsCourseDeg: Double?
    private(set) var lastGpsCourseAt: Date?
    private(set) var lastCompassDeg: Double?

    func updateLocation(speedMps: Double?, courseDeg: Double?, accuracyM: Double?, timestamp: Date = Date()) {
        lastLocationAt = timestamp
        lastAccuracyM = accuracyM

        if let s = speedMps, s >= movingSpeedThresholdMps,
           let c = courseDeg, c >= 0, c < 360 {
            lastGpsCourseDeg = c
            lastGpsCourseAt = timestamp
            pushSample(rawDeg: c, source: .gpsCourse)
        } else if let comp = lastCompassDeg {
            pushSample(rawDeg: comp, source: .compass)
        } else if hasInitialized {
            currentSource = .lastValid
        }
    }

    func updateCompass(trueOrMagneticHeadingDeg: Double) {
        guard trueOrMagneticHeadingDeg >= 0, trueOrMagneticHeadingDeg.isFinite else { return }
        let normalized = Self.normalize(trueOrMagneticHeadingDeg)
        lastCompassDeg = normalized

        // 若 4 秒內剛收到移動中 GPS 前進方向，則維持 GPS course 優先
        if let gpsAt = lastGpsCourseAt, Date().timeIntervalSince(gpsAt) < 4.0 {
            return
        }
        pushSample(rawDeg: normalized, source: .compass)
    }

    func updateWatchHeading(_ deg: Double?) {
        guard let d = deg, d >= 0, d.isFinite else { return }
        if let gpsAt = lastGpsCourseAt, Date().timeIntervalSince(gpsAt) < 3.0 {
            return
        }
        pushSample(rawDeg: Self.normalize(d), source: .watchHeading)
    }

    func isUncertain(now: Date = Date()) -> Bool {
        if let acc = lastAccuracyM, acc > poorAccuracyMeters { return true }
        guard let last = lastLocationAt else { return true }
        return now.timeIntervalSince(last) > staleTimeoutSec
    }

    func isStale(now: Date = Date()) -> Bool {
        guard let last = lastLocationAt else { return true }
        return now.timeIntervalSince(last) > staleTimeoutSec
    }

    private func pushSample(rawDeg: Double, source: HeadingSource) {
        let rad = rawDeg * .pi / 180.0
        let sx = sin(rad)
        let cx = cos(rad)

        if !hasInitialized {
            sinSum = sx
            cosSum = cx
            hasInitialized = true
            smoothedHeadingDeg = Self.normalize(rawDeg)
            currentSource = source
            return
        }

        // 若新方向與目前方向差異在死區內，避免微小噪聲抖動
        if let cur = smoothedHeadingDeg, abs(Self.shortestAngleDelta(from: cur, to: rawDeg)) < deadbandDeg {
            currentSource = source
            return
        }

        sinSum = sinSum * (1.0 - emaAlpha) + sx * emaAlpha
        cosSum = cosSum * (1.0 - emaAlpha) + cx * emaAlpha
        let deg = Self.normalize(atan2(sinSum, cosSum) * 180.0 / .pi)
        smoothedHeadingDeg = deg
        currentSource = source
    }

    static func normalize(_ deg: Double) -> Double {
        let m = fmod(deg, 360.0)
        return m < 0 ? m + 360.0 : m
    }

    static func shortestAngleDelta(from: Double, to: Double) -> Double {
        var delta = fmod(to - from + 540.0, 360.0) - 180.0
        if delta < -180.0 { delta += 360.0 }
        return delta
    }
}
