import Foundation
import CoreBluetooth

/**
 * 標準 BLE 外接感測器管理器：
 * - 心率服務 (180D / 2A37)
 * - 溫度服務 (1809 / 2A1C & 181A / 2A6E)
 * - 電量服務 (180F / 2A19)
 * - 20 秒掃描自動逾時，10 秒無數據標記 data_stale
 */
final class BleSensorManager: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var devices: [BleSensorDevice] = []
    @Published var isScanning: Bool = false
    @Published var statusText: String = "尚未掃描藍牙裝置"
    @Published var liveHeartRateBpm: Int?
    @Published var liveTemperatureC: Double?
    @Published var hrSourceLabel: String = "無"
    @Published var tempSourceLabel: String = "無"
    @Published var lowBatteryAlert: String?

    private let hrService = CBUUID(string: "180D")
    private let hrChar = CBUUID(string: "2A37")
    private let htmService = CBUUID(string: "1809")
    private let htmChar = CBUUID(string: "2A1C")
    private let envService = CBUUID(string: "181A")
    private let envTempChar = CBUUID(string: "2A6E")
    private let batService = CBUUID(string: "180F")
    private let batChar = CBUUID(string: "2A19")

    private var centralManager: CBCentralManager?
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var scanTimer: Timer?
    var onEvent: ((String) -> Void)?

    func toggleScan() {
        if centralManager == nil {
            centralManager = CBCentralManager(delegate: self, queue: nil)
            statusText = "正在初始化藍牙..."
            return
        }
        guard let cm = centralManager, cm.state == .poweredOn else {
            statusText = "請先開啟 iPhone 藍牙"
            return
        }
        if isScanning {
            stopScan()
        } else {
            startScan(cm)
        }
    }

    private func startScan(_ cm: CBCentralManager) {
        isScanning = true
        statusText = "正在掃描心跳帶 / 溫度計 / Garmin..."
        onEvent?("ble_scan_start")
        cm.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        scanTimer?.invalidate()
        scanTimer = Timer.scheduledTimer(withTimeInterval: 20.0, repeats: false) { [weak self] _ in
            self?.stopScan()
        }
    }

    func stopScan() {
        scanTimer?.invalidate()
        scanTimer = nil
        centralManager?.stopScan()
        isScanning = false
        statusText = "已停止掃描（共 \(devices.count) 個裝置）"
        onEvent?("ble_scan_stop")
    }

    func connect(deviceId: UUID) {
        guard let cm = centralManager, let p = peripherals[deviceId] else { return }
        if isScanning { stopScan() }
        updateDevice(deviceId) { $0.connectionState = .connecting }
        p.delegate = self
        cm.connect(p, options: nil)
        statusText = "正在連線 \(p.name ?? "裝置")..."
        onEvent?("ble_connecting:\(deviceId.uuidString.prefix(8))")
    }

    func disconnect(deviceId: UUID) {
        guard let cm = centralManager, let p = peripherals[deviceId] else { return }
        cm.cancelPeripheralConnection(p)
        updateDevice(deviceId) { $0.connectionState = .disconnected }
        onEvent?("ble_disconnect:\(deviceId.uuidString.prefix(8))")
    }

    func forget(deviceId: UUID) {
        if let p = peripherals[deviceId] {
            centralManager?.cancelPeripheralConnection(p)
        }
        peripherals.removeValue(forKey: deviceId)
        devices.removeAll { $0.id == deviceId }
        recomputeActiveSources()
    }

    func checkStaleness(now: Date = Date()) {
        var changed = false
        for i in devices.indices {
            if devices[i].connectionState == .connected,
               let last = devices[i].lastDataAt,
               now.timeIntervalSince(last) > 10.0 {
                devices[i].connectionState = .dataStale
                changed = true
                onEvent?("ble_data_stale:\(devices[i].id.uuidString.prefix(8))")
            }
        }
        if changed { recomputeActiveSources() }
    }

    private func recomputeActiveSources() {
        if let hrDev = devices.first(where: { $0.connectionState == .connected && $0.heartRateBpm != nil }) {
            liveHeartRateBpm = hrDev.heartRateBpm
            hrSourceLabel = "心跳帶 (\(hrDev.name))"
        } else {
            liveHeartRateBpm = nil
            hrSourceLabel = "無"
        }

        if let tDev = devices.first(where: { $0.connectionState == .connected && $0.temperatureC != nil }) {
            liveTemperatureC = tDev.temperatureC
            tempSourceLabel = "外接溫度計 (\(tDev.name))"
        } else {
            liveTemperatureC = nil
            tempSourceLabel = "無"
        }
    }

    private func updateDevice(_ id: UUID, _ mutate: (inout BleSensorDevice) -> Void) {
        if let idx = devices.firstIndex(where: { $0.id == id }) {
            mutate(&devices[idx])
        }
    }

    // MARK: CBCentralManagerDelegate
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn {
            statusText = "藍牙已就緒，可點選開始掃描"
        } else {
            statusText = "藍牙未開啟或未授權"
            isScanning = false
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = peripheral.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? "未知裝置"
        let lower = name.lowercased()
        let isGarmin = lower.contains("garmin") || lower.contains("fenix") || lower.contains("hrm") || lower.contains("polar") || lower.contains("wahoo") || lower.contains("tempe")
        peripherals[peripheral.identifier] = peripheral
        if let idx = devices.firstIndex(where: { $0.id == peripheral.identifier }) {
            devices[idx].name = name
            devices[idx].rssi = RSSI.intValue
            devices[idx].isGarminLikely = isGarmin
        } else {
            devices.append(BleSensorDevice(id: peripheral.identifier, name: name, rssi: RSSI.intValue, isGarminLikely: isGarmin))
            devices.sort { ($0.isGarminLikely ? 0 : 1) < ($1.isGarminLikely ? 0 : 1) }
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        updateDevice(peripheral.identifier) { $0.connectionState = .connected }
        statusText = "已連線：\(peripheral.name ?? "BLE 裝置")"
        onEvent?("ble_connected:\(peripheral.identifier.uuidString.prefix(8))")
        peripheral.discoverServices([hrService, htmService, envService, batService])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        updateDevice(peripheral.identifier) { $0.connectionState = .error }
        statusText = "連線失敗：\(peripheral.name ?? "裝置")"
        onEvent?("ble_connect_fail:\(peripheral.identifier.uuidString.prefix(8))")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        updateDevice(peripheral.identifier) { $0.connectionState = .disconnected }
        recomputeActiveSources()
        onEvent?("ble_disconnected:\(peripheral.identifier.uuidString.prefix(8))")
    }

    // MARK: CBPeripheralDelegate
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let services = peripheral.services else { return }
        for s in services {
            peripheral.discoverCharacteristics([hrChar, htmChar, envTempChar, batChar], for: s)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let chars = service.characteristics else { return }
        for c in chars {
            if c.uuid == hrChar || c.uuid == htmChar || c.uuid == envTempChar {
                peripheral.setNotifyValue(true, for: c)
            }
            if c.uuid == batChar {
                peripheral.readValue(for: c)
                peripheral.setNotifyValue(true, for: c)
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value, !data.isEmpty else { return }
        let bytes = [UInt8](data)
        let now = Date()

        if characteristic.uuid == hrChar && bytes.count >= 2 {
            let is16Bit = (bytes[0] & 0x01) != 0
            let bpm: Int
            if is16Bit && bytes.count >= 3 {
                bpm = Int(bytes[1]) | (Int(bytes[2]) << 8)
            } else {
                bpm = Int(bytes[1])
            }
            updateDevice(peripheral.identifier) {
                $0.heartRateBpm = bpm
                $0.lastDataAt = now
                $0.connectionState = .connected
            }
            recomputeActiveSources()
        } else if characteristic.uuid == batChar {
            let pct = Int(bytes[0])
            var warnMsg: String?
            updateDevice(peripheral.identifier) {
                $0.batteryPercent = pct
                $0.batteryUpdatedAt = now
                if pct < 10 && $0.lowBatteryWarnedLevel > 10 {
                    $0.lowBatteryWarnedLevel = 10
                    warnMsg = "⚠ \( $0.name ) 電量過低（\(pct)%）"
                } else if pct < 20 && $0.lowBatteryWarnedLevel > 20 {
                    $0.lowBatteryWarnedLevel = 20
                    warnMsg = "⚠ \( $0.name ) 電量偏低（\(pct)%）"
                }
            }
            if let w = warnMsg {
                lowBatteryAlert = w
                onEvent?("ble_low_battery:\(pct)%")
            }
        } else if characteristic.uuid == envTempChar && bytes.count >= 2 {
            let raw = Int16(bitPattern: UInt16(bytes[0]) | (UInt16(bytes[1]) << 8))
            let tempC = Double(raw) / 100.0
            updateDevice(peripheral.identifier) {
                $0.temperatureC = tempC
                $0.lastDataAt = now
                $0.connectionState = .connected
            }
            recomputeActiveSources()
        } else if characteristic.uuid == htmChar && bytes.count >= 5 {
            // IEEE-11073 32-bit FLOAT
            let rawMantissa = Int32(bytes[1]) | (Int32(bytes[2]) << 8) | (Int32(bytes[3]) << 16)
            let mantissa = (rawMantissa & 0x00800000) != 0 ? (rawMantissa | Int32(bitPattern: 0xFF000000)) : rawMantissa
            let exponent = Int8(bitPattern: bytes[4])
            let tempC = Double(mantissa) * pow(10.0, Double(exponent))
            updateDevice(peripheral.identifier) {
                $0.temperatureC = tempC
                $0.lastDataAt = now
                $0.connectionState = .connected
            }
            recomputeActiveSources()
        }
    }
}
