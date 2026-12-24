import SwiftUI
import UniformTypeIdentifiers

struct DeviceAndSettingsTabView: View {
    @EnvironmentObject var appState: AppState
    @State private var diagSizeLabel: String = ""
    @State private var showMbtilesImporter = false

    var body: some View {
        NavigationStack {
            Form {
                Section("活動模式與 Garmin 手錶狀態") {
                    Picker("目前活動模式", selection: Binding(
                        get: { appState.activityMode },
                        set: { appState.switchActivityMode($0) }
                    )) {
                        ForEach(AppActivityMode.allCases) { m in
                            Text(m.label).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)

                    HStack {
                        Text("已配對裝置").font(.caption)
                        Spacer()
                        Text(appState.watchBridge.pairedDeviceName)
                            .font(.caption2.bold())
                            .foregroundColor(appState.watchBridge.isWatchConnected ? PeakLinkTheme.accentGreen : PeakLinkTheme.textSecondary)
                    }
                    HStack {
                        Text("GPS 來源").font(.caption)
                        Spacer()
                        Text(appState.watchBridge.statusText)
                            .font(.caption2.bold())
                            .foregroundColor(appState.watchBridge.isUsingWatchSource ? PeakLinkTheme.accentGreen : PeakLinkTheme.accentBlue)
                    }
                    Text(appState.watchBridge.lastPacketAgeLabel())
                        .font(.caption2)
                        .foregroundColor(PeakLinkTheme.textSecondary)
                    HStack(spacing: 10) {
                        Button("配對／選擇 Garmin 手錶") {
                            appState.watchBridge.showDeviceSelection()
                        }
                        .font(.caption.bold())
                        .foregroundColor(PeakLinkTheme.accentGreen)
                        Spacer()
                        Button("重新連線") {
                            appState.watchBridge.reconnectSavedDevice()
                        }
                        .font(.caption)
                        .foregroundColor(PeakLinkTheme.accentBlue)
                    }
                }

                Section("離線地圖與魯地圖管理") {
                    Picker("目前地圖圖層", selection: Binding(
                        get: { appState.offlineMapManager.layerMode },
                        set: { appState.offlineMapManager.setLayerMode($0) }
                    )) {
                        ForEach(MapLayerMode.allCases) { m in
                            Text(m.shortLabel).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)

                    HStack {
                        Text("魯地圖快取：\(appState.offlineMapManager.cacheSizeLabel)")
                            .font(.caption)
                        Spacer()
                        Button("清除快取", role: .destructive) {
                            appState.offlineMapManager.clearRudyCache()
                        }
                        .font(.caption2)
                    }

                    if appState.offlineMapManager.isPreloading {
                        HStack {
                            Text(appState.offlineMapManager.preloadProgressText)
                                .font(.caption2)
                                .foregroundColor(PeakLinkTheme.accentOrange)
                            Spacer()
                            Button("取消") { appState.offlineMapManager.cancelPreload() }
                                .font(.caption2)
                                .foregroundColor(PeakLinkTheme.accentRed)
                        }
                    } else {
                        Button("預載目前地圖視野的魯地圖（Z12–Z15）") {
                            appState.offlineMapManager.preloadRudyTiles(region: appState.currentMapRegion)
                        }
                        .font(.caption)
                        .foregroundColor(PeakLinkTheme.accentGreen)
                        if !appState.offlineMapManager.preloadProgressText.isEmpty {
                            Text(appState.offlineMapManager.preloadProgressText)
                                .font(.caption2)
                                .foregroundColor(PeakLinkTheme.textSecondary)
                        }
                    }

                    Button("匯入本機 .mbtiles 離線地圖") {
                        showMbtilesImporter = true
                    }
                    .font(.caption)
                    .foregroundColor(PeakLinkTheme.accentBlue)

                    ForEach(appState.offlineMapManager.installedMaps) { map in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(map.fileName)
                                    .font(.caption.bold())
                                    .foregroundColor(appState.offlineMapManager.activeMbtilesName == map.fileName ? PeakLinkTheme.accentGreen : PeakLinkTheme.textPrimary)
                                Text(map.sizeLabel)
                                    .font(.caption2)
                                    .foregroundColor(PeakLinkTheme.textSecondary)
                            }
                            Spacer()
                            Button("啟用") { appState.offlineMapManager.activateMbtiles(map.fileName) }
                                .font(.caption2)
                                .foregroundColor(PeakLinkTheme.accentBlue)
                            Button("刪除", role: .destructive) { appState.offlineMapManager.deleteMbtiles(map) }
                                .font(.caption2)
                        }
                    }
                }

                Section("BLE 外接感測器（心跳帶／溫度計／電量）") {
                    Text(appState.bleManager.statusText)
                        .font(.caption)
                        .foregroundColor(PeakLinkTheme.textSecondary)

                    HStack {
                        Text("心率來源：\(appState.bleManager.hrSourceLabel)")
                            .font(.caption2)
                        Spacer()
                        Text(appState.bleManager.liveHeartRateBpm.map { "\($0) bpm" } ?? "--")
                            .font(.caption.bold())
                            .foregroundColor(PeakLinkTheme.accentRed)
                    }
                    HStack {
                        Text("溫度來源：\(appState.bleManager.tempSourceLabel)")
                            .font(.caption2)
                        Spacer()
                        Text(appState.bleManager.liveTemperatureC.map { String(format: "%.1f°C", $0) } ?? "--")
                            .font(.caption.bold())
                            .foregroundColor(PeakLinkTheme.accentOrange)
                    }

                    Button(appState.bleManager.isScanning ? "停止掃描" : "掃描藍牙感測器（20秒逾時）") {
                        appState.bleManager.toggleScan()
                    }
                    .foregroundColor(appState.bleManager.isScanning ? PeakLinkTheme.accentRed : PeakLinkTheme.accentGreen)

                    ForEach(appState.bleManager.devices) { dev in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(dev.name)
                                        .font(.subheadline.bold())
                                        .foregroundColor(dev.isGarminLikely ? PeakLinkTheme.accentGreen : PeakLinkTheme.textPrimary)
                                    Text("\(dev.connectionState.label) · \(dev.rssi) dBm")
                                        .font(.caption2)
                                        .foregroundColor(PeakLinkTheme.textSecondary)
                                }
                                Spacer()
                                if let bat = dev.batteryPercent {
                                    Text("🔋 \(bat)%")
                                        .font(.caption.bold())
                                        .foregroundColor(bat < 10 ? PeakLinkTheme.accentRed : (bat < 20 ? PeakLinkTheme.accentOrange : PeakLinkTheme.accentGreen))
                                } else {
                                    Text("電量未知")
                                        .font(.caption2)
                                        .foregroundColor(PeakLinkTheme.textSecondary)
                                }
                            }
                            HStack(spacing: 10) {
                                if dev.connectionState == .connected || dev.connectionState == .dataStale {
                                    Button("中斷") { appState.bleManager.disconnect(deviceId: dev.id) }
                                        .font(.caption2)
                                        .foregroundColor(PeakLinkTheme.accentOrange)
                                } else {
                                    Button("連線") { appState.bleManager.connect(deviceId: dev.id) }
                                        .font(.caption2)
                                        .foregroundColor(PeakLinkTheme.accentGreen)
                                }
                                Button("忘記裝置") { appState.bleManager.forget(deviceId: dev.id) }
                                    .font(.caption2)
                                    .foregroundColor(PeakLinkTheme.accentRed)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                Section("\(appState.activityMode.label)專屬設定") {
                    Toggle("自動暫停（防陡上慢速誤停）", isOn: Binding(
                        get: { appState.trailSettings.autoPauseEnabled },
                        set: { v in var s = appState.trailSettings; s.autoPauseEnabled = v; appState.updateTrailSettings(s) }
                    ))
                    Picker("滾動 GAP 視窗", selection: Binding(
                        get: { appState.trailSettings.rollingGapWindowSec },
                        set: { v in var s = appState.trailSettings; s.rollingGapWindowSec = v; appState.updateTrailSettings(s) }
                    )) {
                        Text("30 秒").tag(30)
                        Text("60 秒").tag(60)
                        Text("120 秒").tag(120)
                    }
                    Picker("自動單圈（3D 距離）", selection: Binding(
                        get: { appState.trailSettings.autoLapMeters },
                        set: { v in var s = appState.trailSettings; s.autoLapMeters = v; appState.updateTrailSettings(s) }
                    )) {
                        Text("關閉").tag(0)
                        Text("500 公尺").tag(500)
                        Text("1 公里").tag(1000)
                    }
                    Toggle("顯示水平配速（診斷對照）", isOn: Binding(
                        get: { appState.trailSettings.showHorizontalPace },
                        set: { v in var s = appState.trailSettings; s.showHorizontalPace = v; appState.updateTrailSettings(s) }
                    ))
                }

                Section("偏離路徑警告設定") {
                    Toggle("啟用偏離路徑警告", isOn: Binding(
                        get: { appState.offRouteSettings.enabled },
                        set: { v in var s = appState.offRouteSettings; s.enabled = v; appState.updateOffRouteSettings(s) }
                    ))
                    Picker("判定門檻", selection: Binding(
                        get: { appState.offRouteSettings.thresholdMeters },
                        set: { v in var s = appState.offRouteSettings; s.thresholdMeters = v; appState.updateOffRouteSettings(s) }
                    )) {
                        Text("20 公尺").tag(20)
                        Text("30 公尺").tag(30)
                        Text("50 公尺").tag(50)
                        Text("100 公尺").tag(100)
                    }
                    Toggle("震動提醒", isOn: Binding(
                        get: { appState.offRouteSettings.phoneVibrate },
                        set: { v in var s = appState.offRouteSettings; s.phoneVibrate = v; appState.updateOffRouteSettings(s) }
                    ))
                    Toggle("警報提示音", isOn: Binding(
                        get: { appState.offRouteSettings.phoneSound },
                        set: { v in var s = appState.offRouteSettings; s.phoneSound = v; appState.updateOffRouteSettings(s) }
                    ))
                }

                Section("診斷記錄 (CSV)") {
                    HStack {
                        Text("檔案大小：\(diagSizeLabel)")
                            .font(.caption)
                            .foregroundColor(PeakLinkTheme.textSecondary)
                        Spacer()
                        Button("更新") { diagSizeLabel = appState.diagLogger.fileSizeLabel() }
                            .font(.caption2)
                    }
                    ShareLink(item: appState.diagLogger.fileUrl) {
                        Label("匯出／分享診斷 CSV", systemImage: "square.and.arrow.up")
                            .foregroundColor(PeakLinkTheme.accentBlue)
                    }
                    Button("清除診斷記錄", role: .destructive) {
                        appState.diagLogger.clear()
                        diagSizeLabel = appState.diagLogger.fileSizeLabel()
                    }
                }

                Section("PeakLink iOS 資訊") {
                    Text("版本：v1.0.0（終極完整版）")
                        .font(.caption.bold())
                    Text("包含：越野跑／登山雙模式、AppIcon、台灣魯地圖快取＆區域預載、.mbtiles 離線圖資引擎、2D/3D 山岳視角、互動式 GPX 路線規劃器（BRouter 自動吸附＋手繪直線＋草稿恢復）、EP/坡度分析、偏離警告（聲音＋震動）、多段 trkseg GPX 匯出至 Garmin Connect、BLE 心跳帶／溫度計／電量、診斷 CSV、LINE 定時＆離線佇列報平安，以及 Garmin Connect IQ 封包橋接層（peaklink-ciq://）。")
                        .font(.caption2)
                        .foregroundColor(PeakLinkTheme.textSecondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background(PeakLinkTheme.bgPrimary)
            .navigationTitle("設備與設定")
            .onAppear { diagSizeLabel = appState.diagLogger.fileSizeLabel() }
            .fileImporter(isPresented: $showMbtilesImporter, allowedContentTypes: [UTType.data]) { result in
                if case .success(let url) = result {
                    let ok = appState.offlineMapManager.importMbtiles(from: url)
                    appState.toastMessage = ok ? "已匯入離線圖資：\(url.lastPathComponent)" : "匯入 .mbtiles 失敗"
                }
            }
        }
    }
}
