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
}

enum ActivityState: String, Codable {
    case notStarted = "not_started"
    case recording = "recording"
    case paused = "manual_paused"
    case finished = "finished"

    var label: String {
        switch self {
        case .notStarted: return "待命"
        case .recording: return "記錄中"
        case .paused: return "已暫停"
        case .finished: return "已結束"
        }
    }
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
