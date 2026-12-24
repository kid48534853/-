import SwiftUI

struct DeviceAndSettingsTabView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        NavigationStack {
            Form {
                Section("Garmin 手錶與藍牙感測器掃描") {
                    Text(appState.bleStatusText)
                        .font(.caption)
                        .foregroundColor(PeakLinkTheme.textSecondary)
                    Button(appState.isScanningBle ? "停止掃描" : "開始掃描藍牙裝置") {
                        appState.toggleBleScan()
                    }
                    .foregroundColor(appState.isScanningBle ? PeakLinkTheme.accentRed : PeakLinkTheme.accentGreen)

                    ForEach(appState.bleDevices) { dev in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(dev.name)
                                    .foregroundColor(dev.isGarminLikely ? PeakLinkTheme.accentGreen : PeakLinkTheme.textPrimary)
                                Text(dev.isGarminLikely ? "疑似 Garmin 裝置" : "一般 BLE 裝置")
                                    .font(.caption2)
                                    .foregroundColor(PeakLinkTheme.textSecondary)
                            }
                            Spacer()
                            Text("\(dev.rssi) dBm")
                                .font(.caption2)
                                .foregroundColor(PeakLinkTheme.textSecondary)
                        }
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

                Section("PeakLink iOS MVP 說明") {
                    Text("版本：v0.5.0 (iOS SwiftUI MVP)")
                        .font(.caption)
                    Text("此版本已完整包含：即時 GPS 軌跡錄製與重啟恢復、GPX 匯入與 EP/坡度海拔圖預覽分析、垂直距離偏離警告、BLE 藍牙掃描，以及與 Android 版共用的 LINE 報平安中繼與離線佇列補送。\n\n後續階段可再掛載：Garmin Connect IQ Mobile SDK iOS (.xcframework) 接收手錶即時封包，以及 MapLibre 離線魯地圖向量圖資。")
                        .font(.caption2)
                        .foregroundColor(PeakLinkTheme.textSecondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background(PeakLinkTheme.bgPrimary)
            .navigationTitle("設備與設定")
        }
    }
}
