import SwiftUI

struct RoutePreviewSheet: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) var dismiss
    @State var route: GpxRoute
    @State private var ephTarget: Double = 6.0

    private var analysis: RoutePreviewAnalysis {
        ElevationAndEpEngine.analyze(routeName: route.name, rawPoints: route.points, ephTarget: ephTarget)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // 核心數據卡
                    VStack(spacing: 12) {
                        HStack {
                            statBox("3D 距離", String(format: "%.2f km", analysis.distance3dKm), PeakLinkTheme.textPrimary)
                            statBox("總爬升", String(format: "↑ %.0f m", analysis.ascentM), PeakLinkTheme.accentGreen)
                            statBox("總下降", String(format: "↓ %.0f m", analysis.descentM), PeakLinkTheme.accentBlue)
                        }
                        HStack {
                            statBox("EP 表現點數", String(format: "%.2f", analysis.ep), PeakLinkTheme.accentOrange)
                            statBox("EP / km", String(format: "%.2f", analysis.epPerKm), PeakLinkTheme.textPrimary)
                            statBox("預估時間", "\(analysis.estimatedMinutes / 60)h \(analysis.estimatedMinutes % 60)m", PeakLinkTheme.textPrimary)
                        }
                    }
                    .padding(14)
                    .background(PeakLinkTheme.bgSurface)
                    .cornerRadius(14)

                    // 互動坡度著色海拔圖
                    ElevationProfileChartView(analysis: analysis)
                        .padding(10)
                        .background(PeakLinkTheme.bgSurface)
                        .cornerRadius(14)

                    if analysis.hasMissingElevation {
                        HStack {
                            Text("缺少 \(analysis.missingPointCount) 點海拔")
                                .font(.caption2)
                                .foregroundColor(PeakLinkTheme.accentOrange)
                            Spacer()
                            if appState.demEngine.hasTaiwanDem() {
                                Button("以離線 SRTM1 DEM 補海拔") {
                                    let res = appState.demEngine.enrichMissingElevations(route.points)
                                    route.points = res.points
                                    appState.toastMessage = "已用離線 DEM 補齊 \(res.filledCount) 點海拔"
                                }
                                .font(.caption2.bold())
                                .foregroundColor(PeakLinkTheme.accentGreen)
                            } else {
                                Text("請先至設備頁下載台灣 DEM")
                                    .font(.caption2)
                                    .foregroundColor(PeakLinkTheme.textSecondary)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(PeakLinkTheme.bgSurface)
                        .cornerRadius(10)
                    }

                    // EPh 速度調整與反轉
                    HStack(spacing: 10) {
                        Button("EPh 目標：\(Int(ephTarget))") {
                            if ephTarget < 5 { ephTarget = 6 }
                            else if ephTarget < 7 { ephTarget = 8 }
                            else if ephTarget < 9 { ephTarget = 10 }
                            else { ephTarget = 4 }
                        }
                        .buttonStyle(.bordered)
                        .tint(PeakLinkTheme.accentOrange)

                        Button("反轉路線") {
                            route.points = route.points.reversed()
                        }
                        .buttonStyle(.bordered)
                        .tint(PeakLinkTheme.accentBlue)

                        ShareLink(item: appState.exportGpxTempUrl(route: route)) {
                            Label("匯出／傳送至 Garmin", systemImage: "square.and.arrow.up")
                                .font(.caption.bold())
                        }
                        .buttonStyle(.bordered)
                        .tint(PeakLinkTheme.accentPurple)

                        Spacer()

                        Button("開始導航") {
                            appState.selectActiveRoute(route)
                            dismiss()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(PeakLinkTheme.accentGreen)
                    }

                    // 主要爬升／下降段
                    VStack(alignment: .leading, spacing: 8) {
                        Text("主要爬升／下降段分析")
                            .font(.subheadline.bold())
                            .foregroundColor(PeakLinkTheme.textPrimary)

                        if analysis.climbSegments.isEmpty {
                            Text("此路線無符合門檻（>80m 且落差 >15m）的顯著坡段")
                                .font(.caption)
                                .foregroundColor(PeakLinkTheme.textSecondary)
                        } else {
                            ForEach(analysis.climbSegments) { seg in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(String(
                                        format: "%@  %.2f–%.2f km (%.2f km)  %+.0f m",
                                        seg.isClimb ? "▲ 爬升" : "▼ 下降",
                                        seg.startDistKm, seg.endDistKm, seg.lengthKm,
                                        seg.isClimb ? seg.elevationDeltaM : -seg.elevationDeltaM
                                    ))
                                    .font(.caption.bold())
                                    .foregroundColor(seg.isClimb ? PeakLinkTheme.accentGreen : PeakLinkTheme.accentPurple)
                                    Text(String(format: "%.0f→%.0fm · 均坡 %+.1f%% · EP貢獻 %.2f", seg.startAltM, seg.endAltM, seg.avgGradePct, seg.epContribution))
                                        .font(.caption2)
                                        .foregroundColor(PeakLinkTheme.textSecondary)
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(PeakLinkTheme.bgSurface)
                                .cornerRadius(10)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(PeakLinkTheme.bgPrimary)
            .navigationTitle(route.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("關閉") { dismiss() }
                }
            }
        }
    }

    private func statBox(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption2).foregroundColor(PeakLinkTheme.textSecondary)
            Text(value).font(.headline.bold()).foregroundColor(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
