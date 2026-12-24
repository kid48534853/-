import SwiftUI

/**
 * 越野跑三頁式深色護眼儀錶板：
 * 第 1 頁「即時」：經過時間、移動時間、3D 距離、目前 3D 配速、GAP 配速、目前坡度
 * 第 2 頁「配速」：滾動 GAP（30/60/120 秒）、平均 3D 配速、平均 GAP、3D 速度、心率、步頻
 * 第 3 頁「單圈」：單圈編號、時間／移動時間、3D 距離、平均 3D 配速、平均 GAP、爬升／下降、EP、EPh
 */
struct TrailDashboardView: View {
    @EnvironmentObject var appState: AppState
    @State private var pageIndex: Int = 0

    private var snap: TrailRunSnapshot { appState.trailSnapshot }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                // 頂部狀態與雙模式切換列
                HStack {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(stateColor)
                            .frame(width: 10, height: 10)
                        Text("\(appState.activityMode.label) · \(appState.activityState.label)")
                            .font(.subheadline.bold())
                            .foregroundColor(PeakLinkTheme.textPrimary)
                    }
                    Spacer()
                    Picker("模式", selection: Binding(
                        get: { appState.activityMode },
                        set: { appState.switchActivityMode($0) }
                    )) {
                        ForEach(AppActivityMode.allCases) { m in
                            Text(m.label).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 130)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                // 分頁標籤
                Picker("數據頁", selection: $pageIndex) {
                    Text("即時").tag(0)
                    Text("配速").tag(1)
                    Text("單圈").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)

                TabView(selection: $pageIndex) {
                    realtimePage.tag(0)
                    pacePage.tag(1)
                    lapPage.tag(2)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                // 底部操作鍵
                HStack(spacing: 10) {
                    Button {
                        appState.toggleRecording()
                    } label: {
                        Label(
                            appState.activityState == .recording ? "暫停" : (appState.activityState.isPausedState ? "繼續" : "開始"),
                            systemImage: appState.activityState == .recording ? "pause.fill" : "play.fill"
                        )
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(appState.activityState == .recording ? PeakLinkTheme.accentOrange : PeakLinkTheme.accentGreen)
                        .foregroundColor(PeakLinkTheme.bgPrimary)
                        .cornerRadius(12)
                    }

                    Button {
                        appState.triggerManualLap()
                    } label: {
                        Label("計圈", systemImage: "flag.fill")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(PeakLinkTheme.bgElevated)
                            .foregroundColor(PeakLinkTheme.textPrimary)
                            .cornerRadius(12)
                    }

                    if appState.activityState != .notStarted {
                        Button {
                            appState.stopAndSaveTrack()
                        } label: {
                            Label("存檔", systemImage: "square.and.arrow.down.fill")
                                .font(.subheadline.bold())
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                .background(PeakLinkTheme.accentRed)
                                .foregroundColor(.white)
                                .cornerRadius(12)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
            .background(PeakLinkTheme.bgPrimary)
            .navigationTitle("越野跑儀錶板")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var stateColor: Color {
        switch appState.activityState {
        case .recording: return PeakLinkTheme.accentGreen
        case .autoPaused: return PeakLinkTheme.accentOrange
        case .paused: return PeakLinkTheme.accentRed
        default: return PeakLinkTheme.textSecondary
        }
    }

    private var realtimePage: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                metricCard("經過時間", TrailRunEngine.formatDuration(snap.elapsedTimeSec), "含暫停時間", PeakLinkTheme.textPrimary)
                metricCard("移動時間", TrailRunEngine.formatDuration(snap.movingTimeSec), "暫停 \(TrailRunEngine.formatDuration(snap.pausedTimeSec))", PeakLinkTheme.accentBlue)
                metricCard("3D 距離", String(format: "%.2f km", snap.distance3dM / 1000.0), String(format: "水平 %.2f km", snap.distance2dM / 1000.0), PeakLinkTheme.textPrimary)
                metricCard("目前坡度", snap.gradePercent.map { String(format: "%+.1f%%", $0) } ?? "--", snap.altitudeM.map { String(format: "海拔 %.0f m", $0) } ?? "海拔 --", PeakLinkTheme.accentOrange)
                metricCard("目前 3D 配速", TrailRunEngine.formatPace(snap.pace3dCurrentSecPerKm), "/km（15秒視窗）", PeakLinkTheme.accentGreen, isLarge: true)
                metricCard("GAP 配速", TrailRunEngine.formatPace(snap.gapCurrentSecPerKm), TrailRunEngine.gapModelVersion, PeakLinkTheme.accentPurple, isLarge: true)
                metricCard("累積爬升", String(format: "↑ %.0f m", snap.ascentM), String(format: "總 EP %.2f", snap.totalEp), PeakLinkTheme.accentGreen)
                metricCard("累積下降", String(format: "↓ %.0f m", snap.descentM), "總 EPh \(snap.totalEph.map { String(format: "%.1f", $0) } ?? "--")", PeakLinkTheme.accentBlue)
            }
            .padding(16)
        }
    }

    private var pacePage: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                metricCard("滾動 GAP (\(appState.trailSettings.rollingGapWindowSec)s)", TrailRunEngine.formatPace(snap.gapRollingSecPerKm), "等效平地距離加權", PeakLinkTheme.accentPurple, isLarge: true)
                metricCard("平均 GAP", TrailRunEngine.formatPace(snap.gapAverageSecPerKm), "移動時間 ÷ 等效平地", PeakLinkTheme.accentPurple)
                metricCard("平均 3D 配速", TrailRunEngine.formatPace(snap.pace3dAverageSecPerKm), "移動時間 ÷ 3D 距離", PeakLinkTheme.accentGreen, isLarge: true)
                metricCard("3D 速度", String(format: "%.2f m/s", snap.speed3dMps), String(format: "垂直 %+.2f m/s", snap.verticalSpeedMps), PeakLinkTheme.accentBlue)
                metricCard("心率", appState.bleManager.liveHeartRateBpm.map { "\($0) bpm" } ?? "--", appState.bleManager.hrSourceLabel, PeakLinkTheme.accentRed)
                metricCard("步頻", appState.liveCadenceSpm.map { "\($0) spm" } ?? "--", appState.bleManager.liveTemperatureC.map { String(format: "溫度 %.1f°C", $0) } ?? "溫度 --", PeakLinkTheme.accentOrange)
                if appState.trailSettings.showHorizontalPace {
                    metricCard("目前水平配速", TrailRunEngine.formatPace(snap.pace2dCurrentSecPerKm), "僅供診斷對照", PeakLinkTheme.textSecondary)
                    metricCard("平均水平配速", TrailRunEngine.formatPace(snap.pace2dAverageSecPerKm), "僅供診斷對照", PeakLinkTheme.textSecondary)
                }
            }
            .padding(16)
        }
    }

    private var lapPage: some View {
        ScrollView {
            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("進行中：第 \(snap.currentLapNumber) 圈")
                        .font(.headline)
                        .foregroundColor(PeakLinkTheme.accentOrange)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        metricCard("單圈時間", TrailRunEngine.formatDuration(snap.currentLapElapsedSec), "移動 \(TrailRunEngine.formatDuration(snap.currentLapMovingSec))", PeakLinkTheme.textPrimary)
                        metricCard("單圈 3D 距離", String(format: "%.2f km", snap.currentLapDist3dM / 1000.0), String(format: "↑%.0fm ↓%.0fm", snap.currentLapAscentM, snap.currentLapDescentM), PeakLinkTheme.accentGreen)
                        metricCard("單圈平均 3D 配速", TrailRunEngine.formatPace(snap.currentLapPace3dAvgSecPerKm), "平均 GAP \(TrailRunEngine.formatPace(snap.currentLapGapAvgSecPerKm))", PeakLinkTheme.accentBlue)
                        metricCard("單圈 EP / EPh", String(format: "%.2f", snap.currentLapEp), "EPh \(snap.currentLapEph.map { String(format: "%.1f", $0) } ?? "--（未滿60s）")", PeakLinkTheme.accentOrange)
                    }
                }
                .padding(.horizontal, 16)

                if !appState.completedLaps.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("已完成單圈")
                            .font(.subheadline.bold())
                            .foregroundColor(PeakLinkTheme.textSecondary)
                        ForEach(appState.completedLaps) { lap in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("第 \(lap.lapNumber) 圈").font(.subheadline.bold()).foregroundColor(PeakLinkTheme.textPrimary)
                                    Spacer()
                                    Text(TrailRunEngine.formatDuration(lap.movingTimeSec)).font(.caption.monospacedDigit()).foregroundColor(PeakLinkTheme.textSecondary)
                                }
                                Text(String(
                                    format: "3D %.2f km · 均速 %@ · GAP %@ · ↑%.0fm ↓%.0fm",
                                    lap.distance3dM / 1000.0,
                                    TrailRunEngine.formatPace(lap.pace3dAvgSecPerKm),
                                    TrailRunEngine.formatPace(lap.gapAvgSecPerKm),
                                    lap.ascentM, lap.descentM
                                ))
                                .font(.caption2)
                                .foregroundColor(PeakLinkTheme.textSecondary)
                                Text(String(
                                    format: "EP %.2f · EPh %@%@%@",
                                    lap.ep,
                                    lap.eph.map { String(format: "%.1f", $0) } ?? "--",
                                    lap.avgHr.map { " · HR \($0)" } ?? "",
                                    lap.avgCadence.map { " · CAD \($0)" } ?? ""
                                ))
                                .font(.caption2.bold())
                                .foregroundColor(PeakLinkTheme.accentOrange)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(PeakLinkTheme.bgSurface)
                            .cornerRadius(12)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.vertical, 12)
        }
    }

    private func metricCard(_ title: String, _ value: String, _ sub: String, _ color: Color, isLarge: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundColor(PeakLinkTheme.textSecondary)
            Text(value)
                .font(isLarge ? .title.bold().monospacedDigit() : .title3.bold().monospacedDigit())
                .foregroundColor(color)
                .minimumScaleFactor(0.7)
                .lineLimit(1)
            Text(sub)
                .font(.caption2)
                .foregroundColor(PeakLinkTheme.textSecondary.opacity(0.85))
                .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PeakLinkTheme.bgSurface)
        .cornerRadius(14)
    }
}
