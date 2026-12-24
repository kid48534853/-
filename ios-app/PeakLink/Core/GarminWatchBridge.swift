import Foundation
import ConnectIQ

/**
 * Garmin Connect IQ 雙模式（trail_run / hiking）官方 SDK 雙向橋接層：
 * - 使用 garmin/connectiq-companion-app-sdk-ios 1.8.0 (SPM)
 * - 完整支援越野跑版與登山版 UUID
 * - 支援手錶即時封包解析、雙向暫停／繼續控制與偏離設定同步
 * - 實作「手錶優先 → 6 秒逾時退回 iPhone GPS → 連續 2 封包有效切回手錶」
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
    var elapsed_time: Int?
    var moving_time: Int?
    var paused_time: Int?
    var pace_3d_current_sec_per_km: Double?
    var pace_3d_average_sec_per_km: Double?
    var pace_2d_current_sec_per_km: Double?
    var pace_2d_average_sec_per_km: Double?
    var gap_current_sec_per_km: Double?
    var gap_rolling_sec_per_km: Double?
    var gap_average_sec_per_km: Double?
    var grade_percent: Double?
    var total_EP: Double?
    var total_Eph: Double?
    var lap_number: Int?
    var lap_EP: Double?
    var lap_Eph: Double?
    var heart_rate: Int?
    var cadence: Int?
    var temperature: Double?
    var off_route_state: String?
    var off_route_dist: Double?
    var watch_time: Int64?
}

final class GarminWatchBridge: NSObject, ObservableObject, IQUIOverrideDelegate, IQDeviceEventDelegate, IQAppMessageDelegate {
    static let trailAppUuid = "a28b1c57-cdf0-4f3e-9acc-7dd2325a5ae8"
    static let hikingAppUuid = "a6b10a4d-b5eb-469a-b1c8-6e0915bc15b8"
    private let urlScheme = "peaklink-ciq"
    private let savedDeviceKey = "peaklink_ciq_saved_device"

    @Published var isUsingWatchSource: Bool = false
    @Published var isWatchConnected: Bool = false
    @Published var pairedDeviceName: String = "尚未配對 Garmin 手錶"
    @Published var lastPacketAt: Date?
    @Published var lastSeq: Int = 0
    @Published var lastAppType: String?
    @Published var statusText: String = "iPhone GPS（等待 Garmin 手錶連線）"
    @Published var latestPacket: WatchPacketPayload?
    @Published var needsInstallGcmAlert: Bool = false

    var onTelemetryReceived: ((WatchPacketPayload) -> Void)?
    var onEvent: ((String) -> Void)?

    private var activeDevice: IQDevice?
    private var trailApp: IQApp?
    private var hikingApp: IQApp?
    private var lastActiveApp: IQApp?
    private var consecutiveValidPackets: Int = 0
    private let staleTimeoutSec: TimeInterval = 6.0

    override init() {
        super.init()
        initializeSdk()
    }

    func initializeSdk() {
        ConnectIQ.sharedInstance()?.initialize(withUrlScheme: urlScheme, uiOverrideDelegate: self)
        restoreSavedDevice()
    }

    func showDeviceSelection() {
        onEvent?("ciq_show_device_selection")
        ConnectIQ.sharedInstance()?.showConnectIQDeviceSelection()
    }

    func reconnectSavedDevice() {
        guard let dev = activeDevice else {
            showDeviceSelection()
            return
        }
        statusText = "正在重新連線 \(dev.friendlyName ?? dev.modelName ?? "Garmin 手錶")..."
        bindDevice(dev)
    }

    func handleOpenUrl(_ url: URL) {
        if let devices = ConnectIQ.sharedInstance()?.parseDeviceSelectionResponse(from: url) as? [IQDevice],
           let first = devices.first {
            saveDevice(first)
            bindDevice(first)
            onEvent?("ciq_device_selected:\(first.modelName ?? "garmin")")
            return
        }

        // 相容自訂 base64 payload 測試連結
        guard url.scheme?.lowercased() == urlScheme,
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let b64 = comps.queryItems?.first(where: { $0.name == "payload" })?.value,
              let jsonData = Data(base64Encoded: b64),
              let pkt = try? JSONDecoder().decode(WatchPacketPayload.self, from: jsonData) else {
            return
        }
        processPacket(pkt)
    }

    private func bindDevice(_ device: IQDevice) {
        activeDevice = device
        pairedDeviceName = device.friendlyName ?? device.modelName ?? "Garmin fēnix"
        ConnectIQ.sharedInstance()?.register(forDeviceEvents: device, delegate: self)

        if let tUuid = UUID(uuidString: Self.trailAppUuid) {
            trailApp = IQApp(uuid: tUuid, storeUuid: nil, device: device)
        }
        if let hUuid = UUID(uuidString: Self.hikingAppUuid) {
            hikingApp = IQApp(uuid: hUuid, storeUuid: nil, device: device)
        }
        registerAppListeners()

        if let status = ConnectIQ.sharedInstance()?.getDeviceStatus(device) {
            deviceStatusChanged(device, status: status)
        }
    }

    private func registerAppListeners() {
        if let t = trailApp {
            ConnectIQ.sharedInstance()?.register(forAppMessages: t, delegate: self)
        }
        if let h = hikingApp {
            ConnectIQ.sharedInstance()?.register(forAppMessages: h, delegate: self)
        }
    }

    private func saveDevice(_ device: IQDevice) {
        if let data = try? NSKeyedArchiver.archivedData(withRootObject: device, requiringSecureCoding: true) {
            UserDefaults.standard.set(data, forKey: savedDeviceKey)
        }
    }

    private func restoreSavedDevice() {
        guard let data = UserDefaults.standard.data(forKey: savedDeviceKey),
              let dev = try? NSKeyedUnarchiver.unarchivedObject(ofClass: IQDevice.self, from: data) else {
            return
        }
        bindDevice(dev)
    }

    // MARK: 雙向指令回傳（手機 → 手錶）
    func sendControlCommand(action: String) {
        let msg: [String: Any] = ["type": "cmd", "action": action]
        sendToWatch(msg, tag: "cmd_\(action)")
    }

    func sendOffRouteConfig(enabled: Bool, thresholdM: Int, snoozeSec: Int = 0) {
        let msg: [String: Any] = [
            "type": "offroute_cfg",
            "enabled": enabled,
            "threshold": thresholdM,
            "snooze_sec": snoozeSec
        ]
        sendToWatch(msg, tag: "offroute_cfg")
    }

    private func sendToWatch(_ message: [String: Any], tag: String) {
        guard let target = lastActiveApp ?? trailApp ?? hikingApp else { return }
        ConnectIQ.sharedInstance()?.sendMessage(message, to: target, progress: nil) { [weak self] result in
            DispatchQueue.main.async {
                self?.onEvent?("ciq_tx_\(tag)_\(result.rawValue)")
            }
        }
    }

    func openConnectMobileAppStore() {
        ConnectIQ.sharedInstance()?.showAppStoreForConnectMobile()
    }

    func checkTimeout(now: Date = Date()) {
        guard let last = lastPacketAt else { return }
        if now.timeIntervalSince(last) > staleTimeoutSec && isUsingWatchSource {
            isUsingWatchSource = false
            consecutiveValidPackets = 0
            statusText = "手錶逾時，已自動退回 iPhone GPS"
            onEvent?("ciq_timeout_fallback_phone")
        }
    }

    func lastPacketAgeLabel(now: Date = Date()) -> String {
        guard let last = lastPacketAt else { return "無封包" }
        let sec = max(0, Int(now.timeIntervalSince(last)))
        return "最後封包：\(sec) 秒前"
    }

    private func processPacket(_ pkt: WatchPacketPayload) {
        DispatchQueue.main.async {
            self.latestPacket = pkt
            self.lastSeq = pkt.seq
            self.lastAppType = pkt.app_type
            self.lastPacketAt = Date()

            let hasValidCoord = (pkt.lat != nil && pkt.lon != nil) && ((pkt.lat ?? 0) != 0 || (pkt.lon ?? 0) != 0)
            let goodAccuracy = (pkt.gps_accuracy ?? 5.0) <= 30.0
            if hasValidCoord && goodAccuracy {
                self.consecutiveValidPackets += 1
                if self.consecutiveValidPackets >= 2 {
                    self.isUsingWatchSource = true
                    let modeTxt = pkt.app_type == "hiking" ? "登山" : "越野跑"
                    self.statusText = "WATCH GPS · \(modeTxt) (#\(pkt.seq))"
                }
            } else {
                self.consecutiveValidPackets = 0
            }
            self.onTelemetryReceived?(pkt)
        }
    }

    // MARK: IQUIOverrideDelegate
    func needsToInstallConnectMobile() {
        DispatchQueue.main.async {
            self.needsInstallGcmAlert = true
            self.statusText = "請先安裝 Garmin Connect App"
        }
    }

    // MARK: IQDeviceEventDelegate
    func deviceStatusChanged(_ device: IQDevice, status: IQDeviceStatus) {
        DispatchQueue.main.async {
            switch status {
            case .connected:
                self.isWatchConnected = true
                self.statusText = "已連線 \(self.pairedDeviceName)（等待封包...）"
                self.onEvent?("ciq_device_connected")
            case .notConnected:
                self.isWatchConnected = false
                self.isUsingWatchSource = false
                self.statusText = "手錶未連線（iPhone GPS 備援中）"
            case .bluetoothNotReady:
                self.isWatchConnected = false
                self.statusText = "請開啟 iPhone 藍牙"
            default:
                self.isWatchConnected = false
                self.statusText = "未找到手錶（請於 Garmin Connect 確認）"
            }
        }
    }

    func deviceCharacteristicsDiscovered(_ device: IQDevice) {
        DispatchQueue.main.async {
            self.isWatchConnected = true
            self.registerAppListeners()
            self.statusText = "手錶通道就緒，等待 App 封包..."
            self.onEvent?("ciq_characteristics_ready")
        }
    }

    // MARK: IQAppMessageDelegate
    func receivedMessage(_ message: Any, from app: IQApp) {
        lastActiveApp = app
        guard let dict = message as? [AnyHashable: Any] else { return }

        let fallbackType = (app.uuid?.uuidString.lowercased() == Self.hikingAppUuid.lowercased()) ? "hiking" : "trail_run"
        let pkt = WatchPacketPayload(
            seq: numInt(dict["seq"]) ?? 0,
            app_type: (dict["app_type"] as? String) ?? (dict["app"] as? String) ?? fallbackType,
            state: dict["state"] as? String,
            lat: numDouble(dict["lat"]),
            lon: numDouble(dict["lon"]),
            alt: numDouble(dict["altitude"]) ?? numDouble(dict["alt"]),
            altitude_source: (dict["altitude_source"] as? String) ?? "barometer",
            gps_accuracy: numDouble(dict["gps_quality"]) ?? numDouble(dict["acc"]),
            speed_2d: numDouble(dict["speed_2d"]) ?? numDouble(dict["spd"]),
            vertical_speed: numDouble(dict["vertical_speed"]),
            speed_3d: numDouble(dict["speed_3d"]),
            distance_2d: numDouble(dict["distance_2d"]) ?? numDouble(dict["dst"]),
            distance_3d: numDouble(dict["distance_3d"]),
            ascent: numDouble(dict["ascent"]) ?? numDouble(dict["asc"]),
            descent: numDouble(dict["descent"]) ?? numDouble(dict["dsc"]),
            elapsed_time: numInt(dict["elapsed_time"]),
            moving_time: numInt(dict["moving_time"]),
            paused_time: numInt(dict["paused_time"]),
            pace_3d_current_sec_per_km: numDouble(dict["pace_3d_current_sec_per_km"]),
            pace_3d_average_sec_per_km: numDouble(dict["pace_3d_average_sec_per_km"]),
            pace_2d_current_sec_per_km: numDouble(dict["pace_2d_current_sec_per_km"]),
            pace_2d_average_sec_per_km: numDouble(dict["pace_2d_average_sec_per_km"]),
            gap_current_sec_per_km: numDouble(dict["gap_current_sec_per_km"]),
            gap_rolling_sec_per_km: numDouble(dict["gap_rolling_sec_per_km"]),
            gap_average_sec_per_km: numDouble(dict["gap_average_sec_per_km"]),
            grade_percent: numDouble(dict["grade_percent"]),
            total_EP: numDouble(dict["total_EP"]) ?? numDouble(dict["ep"]),
            total_Eph: numDouble(dict["total_Eph"]) ?? numDouble(dict["eph"]),
            lap_number: numInt(dict["lap_number"]) ?? numInt(dict["lap"]),
            lap_EP: numDouble(dict["lap_EP"]),
            lap_Eph: numDouble(dict["lap_Eph"]),
            heart_rate: numInt(dict["heart_rate"]) ?? numInt(dict["hr"]),
            cadence: numInt(dict["cadence"]) ?? numInt(dict["cad"]),
            temperature: numDouble(dict["temperature"]) ?? numDouble(dict["tmp"]),
            off_route_state: dict["off_route_state"] as? String,
            off_route_dist: numDouble(dict["off_route_dist"]),
            watch_time: numInt64(dict["watch_time"])
        )
        processPacket(pkt)
    }

    private func numDouble(_ any: Any?) -> Double? {
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s) }
        return nil
    }

    private func numInt(_ any: Any?) -> Int? {
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s) }
        return nil
    }

    private func numInt64(_ any: Any?) -> Int64? {
        if let n = any as? NSNumber { return n.int64Value }
        if let s = any as? String { return Int64(s) }
        return nil
    }
}
