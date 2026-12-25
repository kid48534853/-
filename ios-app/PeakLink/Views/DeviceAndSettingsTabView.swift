import SwiftUI
import UniformTypeIdentifiers

struct DeviceAndSettingsTabView: View {
    @EnvironmentObject var appState: AppState
    @State private var diagSizeLabel: String = ""
    @State private var showMbtilesImporter = false
    @State private var cancelTargetKind: OfflinePackageKind?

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

                Section("規劃路徑配色與圖例") {
                    Picker("地圖方向模式", selection: Binding(
                        get: { appState.mapOrientationMode },
                        set: { appState.setMapOrientationMode($0) }
                    )) {
                        ForEach(MapOrientationMode.allCases) { m in
                            Text(m.shortLabel).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text("目前方向來源：\(appState.headingSource.label)\(appState.smoothedHeadingDeg.map { String(format: "（%.0f°）", $0) } ?? "")")
                        .font(.caption2)
                        .foregroundColor(PeakLinkTheme.textSecondary)

                    Picker("路徑主色（附深色描邊）", selection: Binding(
                        get: { appState.routeVisualSettings.colorPreset },
                        set: { v in var s = appState.routeVisualSettings; s.colorPreset = v; appState.updateRouteVisualSettings(s) }
                    )) {
                        ForEach(RouteColorPreset.allCases) { p in
                            Text(p.label).tag(p)
                        }
                    }
                    Picker("路徑線寬", selection: Binding(
                        get: { appState.routeVisualSettings.widthPreset },
                        set: { v in var s = appState.routeVisualSettings; s.widthPreset = v; appState.updateRouteVisualSettings(s) }
                    )) {
                        ForEach(RouteWidthPreset.allCases) { w in
                            Text(w.label).tag(w)
                        }
                    }
                    .pickerStyle(.segmented)
                    Toggle("顯示沿線前進方向箭頭", isOn: Binding(
                        get: { appState.routeVisualSettings.showDirectionArrows },
                        set: { v in var s = appState.routeVisualSettings; s.showDirectionArrows = v; appState.updateRouteVisualSettings(s) }
                    ))
                    Text("圖例：粗實線＋描邊＝規劃路徑（已完成淡化）｜水藍線＝實際記錄軌跡｜黃虛線＝偏離返回提示｜藍白三角形＝自身定位與方向（灰空心＝精度差或逾時）")
                        .font(.caption2)
                        .foregroundColor(PeakLinkTheme.textSecondary)
                }

                Section("台灣百岳風格與圖層（第 3 階段）") {
                    Toggle("啟用台灣百岳風格", isOn: Binding(
                        get: { appState.baiyueSettings.enabled },
                        set: { v in var s = appState.baiyueSettings; s.enabled = v; appState.updateBaiyueSettings(s) }
                    ))
                    Toggle("顯示百岳山峰標籤（依縮放分級）", isOn: Binding(
                        get: { appState.baiyueSettings.showPeaks },
                        set: { v in var s = appState.baiyueSettings; s.showPeaks = v; appState.updateBaiyueSettings(s) }
                    ))
                    Toggle("顯示高山山屋／主要登山口", isOn: Binding(
                        get: { appState.baiyueSettings.showHutsAndWater },
                        set: { v in var s = appState.baiyueSettings; s.showHutsAndWater = v; appState.updateBaiyueSettings(s) }
                    ))
                    Toggle("深色護眼高對比標籤", isOn: Binding(
                        get: { appState.baiyueSettings.darkContrastLabels },
                        set: { v in var s = appState.baiyueSettings; s.darkContrastLabels = v; appState.updateBaiyueSettings(s) }
                    ))
                    Text("離線資料來源：\(TaiwanBaiyueData.sourceInfo)（\(TaiwanBaiyueData.version) / \(TaiwanBaiyueData.updatedDate)）")
                        .font(.caption2)
                        .foregroundColor(PeakLinkTheme.textSecondary)
                }

                Section("台灣完整離線資料包（第 1 階段・背景續傳）") {
                    let hasPmtiles = appState.packageDownloader.isInstalled(.rudyPmtiles)
                    let hasMap = appState.packageDownloader.isInstalled(.rudyMap10m)
                    let hasDem = appState.packageDownloader.isInstalled(.taiwanDem)
                    let hasRoute = appState.offlineRouter.isAvailable || appState.packageDownloader.isInstalled(.taiwanRouting)
                    Text("向量魯(PMTiles) \(hasPmtiles ? "✓" : "✗") ｜ 地圖10m \(hasMap ? "✓" : "✗") ｜ DEM \(hasDem ? "✓" : "✗") ｜ 離線路由 \(hasRoute ? "✓" : "✗")")
                        .font(.caption2.bold())
                        .foregroundColor(PeakLinkTheme.accentOrange)

                    Text("可用空間：\(OfflinePackageDownloader.formatBytes(appState.packageDownloader.availableDiskBytes())) · DEM 圖磚：\(appState.demEngine.installedTaiwanTileCount())/7")
                        .font(.caption2)
                        .foregroundColor(PeakLinkTheme.textSecondary)

                    Toggle("3D 山體陰影疊層（離線 DEM 即時算繪）", isOn: Binding(
                        get: { appState.showHillshade3D },
                        set: { appState.setShowHillshade3D($0) }
                    ))

                    ForEach(OfflinePackageKind.allCases) { kind in
                        let st = appState.packageDownloader.state(for: kind)
                        let pct = st.totalBytes > 0 ? min(1.0, Double(st.downloadedBytes) / Double(st.totalBytes)) : 0.0
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(kind.title)
                                    .font(.caption.bold())
                                    .foregroundColor(PeakLinkTheme.textPrimary)
                                Spacer()
                                Text(st.phase.label)
                                    .font(.caption2.bold())
                                    .foregroundColor(st.phase == .installed ? PeakLinkTheme.accentGreen : (st.phase == .failed ? PeakLinkTheme.accentRed : PeakLinkTheme.accentBlue))
                            }
                            Text(kind.subtitle)
                                .font(.caption2)
                                .foregroundColor(PeakLinkTheme.textSecondary)

                            if st.phase == .downloading || st.phase == .paused || st.phase == .verifying {
                                ProgressView(value: pct)
                                    .tint(st.phase == .paused ? PeakLinkTheme.accentOrange : PeakLinkTheme.accentGreen)
                                Text(String(
                                    format: "%@ / %@ (%.0f%%) · %.2f MB/s · 剩餘 %@",
                                    OfflinePackageDownloader.formatBytes(st.downloadedBytes),
                                    OfflinePackageDownloader.formatBytes(st.totalBytes),
                                    pct * 100.0,
                                    st.speedBytesPerSec / 1048576.0,
                                    OfflinePackageDownloader.formatEta(st.etaSec)
                                ))
                                .font(.caption2.monospacedDigit())
                                .foregroundColor(PeakLinkTheme.textSecondary)
                            }
                            if !st.versionLabel.isEmpty {
                                Text("版本標記：\(st.versionLabel)\(st.sha256Short.isEmpty ? "" : " · SHA256 \(st.sha256Short)")")
                                    .font(.caption2)
                                    .foregroundColor(PeakLinkTheme.textSecondary)
                            }
                            if !st.errorMessage.isEmpty {
                                Text(st.errorMessage)
                                    .font(.caption2)
                                    .foregroundColor(PeakLinkTheme.accentRed)
                            }

                            HStack(spacing: 12) {
                                if st.phase == .downloading {
                                    Button("暫停") { appState.packageDownloader.pause(kind) }
                                        .font(.caption2.bold())
                                        .foregroundColor(PeakLinkTheme.accentOrange)
                                    Button("取消") { cancelTargetKind = kind }
                                        .font(.caption2)
                                        .foregroundColor(PeakLinkTheme.accentRed)
                                } else if st.phase == .paused || st.phase == .failed {
                                    Button("繼續下載") { appState.packageDownloader.startOrResume(kind) }
                                        .font(.caption2.bold())
                                        .foregroundColor(PeakLinkTheme.accentGreen)
                                    Button("取消") { cancelTargetKind = kind }
                                        .font(.caption2)
                                        .foregroundColor(PeakLinkTheme.accentRed)
                                } else if st.phase == .installed {
                                    Button("重新下載") { appState.packageDownloader.redownload(kind) }
                                        .font(.caption2)
                                        .foregroundColor(PeakLinkTheme.accentBlue)
                                } else {
                                    Button("下載") { appState.packageDownloader.startOrResume(kind) }
                                        .font(.caption2.bold())
                                        .foregroundColor(PeakLinkTheme.accentGreen)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    Text("提示：只要下載最上方「★ 台灣魯地圖向量版 (.pmtiles)」，即可同時啟用 MapLibre Metal GPU 100% 離線向量魯地圖＋飛航模式離線自動吸附山徑路由！")
                        .font(.caption2)
                        .foregroundColor(PeakLinkTheme.accentGreen)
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
                            appState.offlineMapManager.preloadRudyTiles(region: appState.latestMapRegion)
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

                Section("地圖與下載診斷 (第 0 階段)") {
                    HStack {
                        Text(String(format: "FPS 平均 %.0f / 最低 %.0f", appState.mapDiag.currentFpsAvg, appState.mapDiag.currentFpsMin))
                            .font(.caption)
                        Spacer()
                        Text(String(format: "阻塞 %.0f ms", appState.mapDiag.maxMainThreadHitchMs))
                            .font(.caption2.bold())
                            .foregroundColor(appState.mapDiag.maxMainThreadHitchMs > 100 ? PeakLinkTheme.accentRed : PeakLinkTheme.accentGreen)
                    }
                    HStack {
                        Text("圖磚請求 \(appState.mapDiag.tileRequestsCount) · 佇列 \(appState.mapDiag.tileInFlightCount)")
                            .font(.caption2)
                            .foregroundColor(PeakLinkTheme.textSecondary)
                        Spacer()
                        Text("命中率 \(appState.mapDiag.cacheHitRateLabel)")
                            .font(.caption2.bold())
                            .foregroundColor(PeakLinkTheme.accentBlue)
                    }
                    ShareLink(item: appState.mapDiag.fileUrl) {
                        Label("匯出地圖／下載診斷 CSV", systemImage: "square.and.arrow.up")
                            .foregroundColor(PeakLinkTheme.accentOrange)
                    }
                    Button("重設指標與清除地圖診斷", role: .destructive) {
                        appState.mapDiag.clear()
                    }
                }

                Section("PeakLink iOS 資訊") {
                    Text("版本：v2.2.0（前進方向向上＋顯眼規劃路徑＋方向箭頭＋三角形自身定位點）")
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
            .alert("取消下載", isPresented: Binding(
                get: { cancelTargetKind != nil },
                set: { if !$0 { cancelTargetKind = nil } }
            )) {
                Button("刪除未完成檔案", role: .destructive) {
                    if let k = cancelTargetKind { appState.packageDownloader.cancel(k, deletePartial: true) }
                    cancelTargetKind = nil
                }
                Button("保留續傳檔") {
                    if let k = cancelTargetKind { appState.packageDownloader.cancel(k, deletePartial: false) }
                    cancelTargetKind = nil
                }
                Button("返回", role: .cancel) { cancelTargetKind = nil }
            } message: {
                Text("是否刪除未完成的暫存檔案？保留後下次可從斷點繼續下載。")
            }
        }
    }
}
