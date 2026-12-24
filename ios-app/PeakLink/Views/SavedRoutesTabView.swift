import SwiftUI
import UniformTypeIdentifiers

struct SavedRoutesTabView: View {
    @EnvironmentObject var appState: AppState
    @Binding var selectedTab: Int
    @State private var showImporter = false
    @State private var previewRoute: GpxRoute?

    var body: some View {
        NavigationStack {
            List {
                if appState.savedRoutes.isEmpty {
                    Text("尚未匯入 GPX 路線，點右上角「匯入 GPX」開始使用")
                        .font(.subheadline)
                        .foregroundColor(PeakLinkTheme.textSecondary)
                        .listRowBackground(PeakLinkTheme.bgPrimary)
                } else {
                    ForEach(appState.savedRoutes) { route in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(route.name)
                                .font(.headline)
                                .foregroundColor(PeakLinkTheme.textPrimary)
                            Text(String(format: "3D %.2f km · ↑%.0fm · ↓%.0fm · %d 點", route.distanceKm, route.ascentM, route.descentM, route.points.count))
                                .font(.caption)
                                .foregroundColor(PeakLinkTheme.textSecondary)
                            HStack(spacing: 10) {
                                Button("預覽分析") { previewRoute = route }
                                    .buttonStyle(.bordered)
                                    .tint(PeakLinkTheme.accentBlue)
                                    .font(.caption)
                                Button("在地圖導航") {
                                    appState.selectActiveRoute(route)
                                    selectedTab = 0
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(PeakLinkTheme.accentGreen)
                                .font(.caption)
                                ShareLink(item: appState.exportGpxTempUrl(route: route)) {
                                    Image(systemName: "square.and.arrow.up")
                                }
                                .tint(PeakLinkTheme.accentPurple)
                                Spacer()
                                Button(role: .destructive) {
                                    appState.deleteRoute(route)
                                } label: {
                                    Image(systemName: "trash")
                                }
                            }
                        }
                        .padding(.vertical, 6)
                        .listRowBackground(PeakLinkTheme.bgSurface)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(PeakLinkTheme.bgPrimary)
            .navigationTitle("已儲存路線與軌跡")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("匯入 GPX") { showImporter = true }
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [UTType.xml, UTType.data]) { result in
                if case .success(let url) = result, let route = appState.importGpx(from: url) {
                    previewRoute = route
                }
            }
            .sheet(item: $previewRoute) { r in
                RoutePreviewSheet(route: r).environmentObject(appState)
            }
        }
    }
}
