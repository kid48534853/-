import Foundation

/**
 * Garmin Connect IQ 雙模式（trail_run / hiking）封包橋接層：
 * - 與手錶 v0.5.0 扁平字典完全相容
 * - 實作「手錶優先 → 斷線退回 iPhone GPS → 連續 2 封包有效切回手錶」狀態機
 * - 預留 peaklink-ciq:// URL 回呼，日後掛上 ConnectIQ.xcframework 即可無痛接通
 */
struct WatchPacketPayload: Codable {
    var seq: Int
    var app_type: String?
    var state: String?
    var lat: Double?
    var lon: Double?
    var alt: Double?
    var altitude_source: String?
    var gps_accuracy: Double?
    var speed_2d: Double?
    var vertical_speed: Double?
    var speed_3d: Double?
    var distance_2d: Double?
    var distance_3d: Double?
    var ascent: Double?
    var descent: Double?
    var pace_3d: Double?
    var gap: Double?
    var lap_ep: Double?
    var lap_eph: Double?
    var heart_rate: Int?
    var cadence: Int?
    var temperature: Double?
    var watch_time: Int64?
}

final class GarminWatchBridge: ObservableObject {
    @Published var isUsingWatchSource: Bool = false
    @Published var lastPacketAt: Date?
    @Published var lastSeq: Int = 0
    @Published var lastAppType: String?
    @Published var statusText: String = "iPhone GPS（等待 Garmin 手錶封包）"
    @Published var latestPacket: WatchPacketPayload?

    private var consecutiveValidPackets: Int = 0
    private let staleTimeoutSec: TimeInterval = 6.0

    func handleIncomingJson(_ data: Data) -> WatchPacketPayload? {
        guard let pkt = try? JSONDecoder().decode(WatchPacketPayload.self, from: data) else {
            return nil
        }
        return handlePacket(pkt)
    }

    func handleIncomingUrl(_ url: URL) -> WatchPacketPayload? {
        guard url.scheme?.lowercased() == "peaklink-ciq",
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let b64 = comps.queryItems?.first(where: { $0.name == "payload" })?.value,
              let jsonData = Data(base64Encoded: b64) else {
            return nil
        }
        return handleIncomingJson(jsonData)
    }

    func handlePacket(_ pkt: WatchPacketPayload) -> WatchPacketPayload {
        latestPacket = pkt
        lastSeq = pkt.seq
        lastAppType = pkt.app_type
        lastPacketAt = Date()

        let hasValidCoord = (pkt.lat != nil && pkt.lon != nil)
        let goodAccuracy = (pkt.gps_accuracy ?? 5.0) <= 30.0
        if hasValidCoord && goodAccuracy {
            consecutiveValidPackets += 1
            if consecutiveValidPackets >= 2 {
                isUsingWatchSource = true
                let modeTxt = pkt.app_type == "hiking" ? "登山" : "越野跑"
                statusText = "WATCH GPS · \(modeTxt) (#\(pkt.seq))"
            }
        } else {
            consecutiveValidPackets = 0
        }
        return pkt
    }

    func checkTimeout(now: Date = Date()) {
        guard let last = lastPacketAt else { return }
        if now.timeIntervalSince(last) > staleTimeoutSec {
            if isUsingWatchSource {
                isUsingWatchSource = false
                consecutiveValidPackets = 0
                statusText = "手錶逾時，已自動退回 iPhone GPS"
            }
        }
    }

    func lastPacketAgeLabel(now: Date = Date()) -> String {
        guard let last = lastPacketAt else { return "無封包" }
        let sec = max(0, Int(now.timeIntervalSince(last)))
        return "最後封包：\(sec) 秒前"
    }
}
