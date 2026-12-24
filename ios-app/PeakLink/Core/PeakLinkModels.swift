import Foundation
import CoreLocation

struct GeoPoint: Codable, Identifiable, Equatable {
    var id: String { "\(lat),\(lon),\(timeMs)" }
    let lat: Double
    let lon: Double
    var ele: Double?
    var timeMs: Int64

    init(lat: Double, lon: Double, ele: Double? = nil, timeMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) {
        self.lat = lat
        self.lon = lon
        self.ele = ele
        self.timeMs = timeMs
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    func distanceMeters(to other: GeoPoint) -> Double {
        let r = 6_371_000.0
        let dLat = (other.lat - lat) * .pi / 180.0
        let dLon = (other.lon - lon) * .pi / 180.0
        let a = sin(dLat / 2) * sin(dLat / 2) +
            cos(lat * .pi / 180.0) * cos(other.lat * .pi / 180.0) *
            sin(dLon / 2) * sin(dLon / 2)
        let c = 2 * atan2(sqrt(a), sqrt(max(0.0, 1.0 - a)))
        return r * c
    }
}

struct GpxRoute: Codable, Identifiable, Equatable {
    let id: String
    var name: String
    var points: [GeoPoint]
    var distanceKm: Double
    var ascentM: Double
    var descentM: Double
    var isRecorded: Bool
    var createdAtMs: Int64
    var trackSegments: [[GeoPoint]]? = nil
    var laps: [LapRecord]? = nil
    var activityType: String? = nil
    var totalEp: Double? = nil
    var totalEph: Double? = nil
    var gapModel: String? = nil
}

enum ActivityState: String, Codable {
    case notStarted = "not_started"
    case recording = "recording"
    case autoPaused = "auto_paused"
    case paused = "manual_paused"
    case finished = "finished"

    var label: String {
        switch self {
        case .notStarted: return "待命"
        case .recording: return "記錄中"
        case .autoPaused: return "自動暫停"
        case .paused: return "手動暫停"
        case .finished: return "已結束"
        }
    }

    var isPausedState: Bool {
        self == .autoPaused || self == .paused
    }
}

enum AppActivityMode: String, Codable, CaseIterable, Identifiable {
    case trailRun = "trail_run"
    case hiking = "hiking"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .trailRun: return "越野跑"
        case .hiking: return "登山"
        }
    }

    var defaultSettings: TrailRunSettings {
        switch self {
        case .trailRun:
            return TrailRunSettings(
                autoPauseEnabled: true,
                paceWindowSec: 15,
                rollingGapWindowSec: 60,
                autoLapMeters: 1000,
                showHorizontalPace: false,
                gapModel: "trail_conservative_v1",
                autoPauseStreakSec: 5
            )
        case .hiking:
            return TrailRunSettings(
                autoPauseEnabled: true,
                paceWindowSec: 15,
                rollingGapWindowSec: 120,
                autoLapMeters: 0,
                showHorizontalPace: false,
                gapModel: "trail_conservative_v1",
                autoPauseStreakSec: 10
            )
        }
    }
}

struct TrailRunSettings: Codable, Equatable {
    var autoPauseEnabled: Bool = true
    var paceWindowSec: Int = 15
    var rollingGapWindowSec: Int = 60
    var autoLapMeters: Int = 1000 // 0=關閉, 500, 1000
    var showHorizontalPace: Bool = false
    var gapModel: String = "trail_conservative_v1"
    var autoPauseStreakSec: Int = 5
}

struct LapRecord: Codable, Identifiable, Equatable {
    var id: Int { lapNumber }
    let lapNumber: Int
    let elapsedTimeSec: Int
    let movingTimeSec: Int
    let distance2dM: Double
    let distance3dM: Double
    let equivalentFlatDistanceM: Double
    let ascentM: Double
    let descentM: Double
    let pace3dAvgSecPerKm: Double?
    let pace2dAvgSecPerKm: Double?
    let gapAvgSecPerKm: Double?
    let ep: Double
    let eph: Double?
    let avgHr: Int?
    let avgCadence: Int?
}

struct TrailRunSnapshot: Equatable {
    var elapsedTimeSec: Int = 0
    var movingTimeSec: Int = 0
    var pausedTimeSec: Int = 0
    var distance2dM: Double = 0
    var distance3dM: Double = 0
    var equivalentFlatDistanceM: Double = 0
    var ascentM: Double = 0
    var descentM: Double = 0
    var speed2dMps: Double = 0
    var verticalSpeedMps: Double = 0
    var speed3dMps: Double = 0
    var pace3dCurrentSecPerKm: Double? = nil
    var pace3dAverageSecPerKm: Double? = nil
    var pace2dCurrentSecPerKm: Double? = nil
    var pace2dAverageSecPerKm: Double? = nil
    var gapCurrentSecPerKm: Double? = nil
    var gapRollingSecPerKm: Double? = nil
    var gapAverageSecPerKm: Double? = nil
    var gradePercent: Double? = nil
    var totalEp: Double = 0
    var totalEph: Double? = nil
    var currentLapNumber: Int = 1
    var currentLapElapsedSec: Int = 0
    var currentLapMovingSec: Int = 0
    var currentLapDist2dM: Double = 0
    var currentLapDist3dM: Double = 0
    var currentLapEqFlatDistM: Double = 0
    var currentLapAscentM: Double = 0
    var currentLapDescentM: Double = 0
    var currentLapPace3dAvgSecPerKm: Double? = nil
    var currentLapPace2dAvgSecPerKm: Double? = nil
    var currentLapGapAvgSecPerKm: Double? = nil
    var currentLapEp: Double = 0
    var currentLapEph: Double? = nil
    var altitudeM: Double? = nil
    var altitudeSource: String = "gps"
    var paceInvalidReason: String = ""
}

struct PersistedTrailSession: Codable {
    var sessionId: String
    var activityState: ActivityState
    var trackSegments: [[GeoPoint]]
    var laps: [LapRecord]
    var elapsedTimeSec: Int
    var movingTimeSec: Int
    var pausedTimeSec: Int
    var distance2dM: Double
    var distance3dM: Double
    var equivalentFlatDistanceM: Double
    var ascentM: Double
    var descentM: Double
    var currentLapNumber: Int
    var currentLapElapsedSec: Int
    var currentLapMovingSec: Int
    var currentLapDist2dM: Double
    var currentLapDist3dM: Double
    var currentLapEqFlatDistM: Double
    var currentLapAscentM: Double
    var currentLapDescentM: Double
    var savedAtMs: Int64
    var activityMode: AppActivityMode? = .trailRun
}

enum SensorConnectionState: String, Codable {
    case notPaired = "not_paired"
    case searching = "searching"
    case connecting = "connecting"
    case connected = "connected"
    case dataStale = "data_stale"
    case disconnected = "disconnected"
    case error = "error"

    var label: String {
        switch self {
        case .notPaired: return "未連線"
        case .searching: return "搜尋中"
        case .connecting: return "連線中"
        case .connected: return "已連線"
        case .dataStale: return "數據逾時"
        case .disconnected: return "已斷線"
        case .error: return "連線錯誤"
        }
    }
}

struct BleSensorDevice: Identifiable, Equatable {
    let id: UUID
    var name: String
    var rssi: Int
    var isGarminLikely: Bool
    var connectionState: SensorConnectionState = .notPaired
    var heartRateBpm: Int? = nil
    var temperatureC: Double? = nil
    var batteryPercent: Int? = nil
    var batteryUpdatedAt: Date? = nil
    var lastDataAt: Date? = nil
    var lowBatteryWarnedLevel: Int = 100
}

struct PreviewProfilePoint: Identifiable {
    let id: Int
    let cumDist3dKm: Double
    let cumDist2dKm: Double
    let lat: Double
    let lon: Double
    let elevationM: Double?
    let gradePercent: Double
    let cumAscentM: Double
    let cumDescentM: Double
    let remainingDist3dKm: Double
    let remainingAscentM: Double
    let remainingDescentM: Double
}

struct ClimbSegment: Identifiable {
    let id: Int
    let isClimb: Bool
    let startDistKm: Double
    let endDistKm: Double
    let lengthKm: Double
    let elevationDeltaM: Double
    let startAltM: Double
    let endAltM: Double
    let avgGradePct: Double
    let maxGradePct: Double
    let epContribution: Double
    let startSampleIndex: Int
    let endSampleIndex: Int
}

struct RoutePreviewAnalysis {
    let routeName: String
    let distance3dKm: Double
    let distance2dKm: Double
    let ascentM: Double
    let descentM: Double
    let ep: Double
    let epPerKm: Double
    let estimatedMinutes: Int
    let estimatedEph: Double
    let startAltM: Double?
    let endAltM: Double?
    let minAltM: Double?
    let maxAltM: Double?
    let minAltIndex: Int
    let maxAltIndex: Int
    let hasMissingElevation: Bool
    let missingPointCount: Int
    let samples: [PreviewProfilePoint]
    let climbSegments: [ClimbSegment]
}

struct OffRouteSettings: Codable, Equatable {
    var enabled: Bool = true
    var thresholdMeters: Int = 30
    var repeatIntervalSec: Int = 180
    var phoneVibrate: Bool = true
    var phoneSound: Bool = true
}

enum OffRouteStatus: String {
    case onRoute = "on_route"
    case candidate = "off_route_candidate"
    case confirmed = "off_route_confirmed"
    case returning = "returning"
    case rejoined = "rejoined"
    case uncertain = "uncertain"
    case disabled = "disabled"
}

struct OffRouteEvaluation {
    let status: OffRouteStatus
    let offRouteDistanceM: Double
    let nearestPoint: GeoPoint?
    let returnBearingDeg: Double?
    let completedDistKm: Double
    let remainingDistKm: Double
    let remainingAscentM: Double
    let shouldAlertNow: Bool
    let shouldNotifyRejoined: Bool
}

struct LineRecipient: Codable, Identifiable, Equatable {
    let id: String
    var name: String
    var targetId: String
    var enabled: Bool
}

struct SafetyReportConfig: Codable, Equatable {
    var relayUrl: String = ""
    var relaySecret: String = ""
    var recipients: [LineRecipient] = []
    var autoReportEnabled: Bool = false
    var autoReportIntervalMin: Int = 60

    var activeRecipients: [LineRecipient] {
        recipients.filter { $0.enabled && !$0.targetId.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    var isConfigured: Bool {
        !relayUrl.trimmingCharacters(in: .whitespaces).isEmpty && !activeRecipients.isEmpty
    }
}

struct QueuedSafetyReport: Codable, Identifiable {
    var id: String { "\(reportId):\(targetId)" }
    let reportId: String
    let targetId: String
    let targetName: String
    let isEmergency: Bool
    let originalText: String
    let originalCreatedAtMs: Int64
    var retryCount: Int = 0
}

struct DiscoveredBleDevice: Identifiable, Equatable {
    let id: UUID
    var name: String
    var rssi: Int
    var isGarminLikely: Bool
}
