import SwiftUI

struct DeviceAndSettingsTabView: View {
    @EnvironmentObject var appState: AppState
    @State private var diagSizeLabel: String = ""

    var body: some View {
        NavigationStack {
            Form {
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

                Section("越野跑設定") {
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
                    HStack {
                        Text("GAP 模型版本").font(.caption)
                        Spacer()
                        Text(TrailRunEngine.gapModelVersion).font(.caption2).foregroundColor(PeakLinkTheme.textSecondary)
                    }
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
                    Text("版本：v0.6.0（越野跑完整核心移植 + AppIcon）")
                        .font(.caption)
                    Text("已完整支援：3D 距離／3D 配速、Minetti GAP（trail_conservative_v1）、滾動 GAP、自動暫停、氣壓計＋步頻融合、手動／自動單圈 EP・EPh、多段 trkseg GPX、BLE 心跳帶／溫度計／電量、診斷 CSV 匯出、10 秒跟隨回歸、LINE 報平安與離線佇列補送。")
                        .font(.caption2)
                        .foregroundColor(PeakLinkTheme.textSecondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background(PeakLinkTheme.bgPrimary)
            .navigationTitle("設備與設定")
            .onAppear { diagSizeLabel = appState.diagLogger.fileSizeLabel() }
        }
    }
}
