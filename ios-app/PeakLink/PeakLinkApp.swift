import SwiftUI

@main
struct PeakLinkApp: App {
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(appState)
                .preferredColorScheme(.dark)
                .onOpenURL { url in
                    appState.handleIncomingUrl(url)
                }
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var appState: AppState
    @State private var selectedTab: Int = 0

    var body: some View {
        ZStack(alignment: .top) {
            TabView(selection: $selectedTab) {
                MapTabView()
                    .tabItem { Label("地圖", systemImage: "map.fill") }
                    .tag(0)

                TrailDashboardView()
                    .tabItem { Label("越野跑", systemImage: "figure.run") }
                    .tag(1)

                SavedRoutesTabView(selectedTab: $selectedTab)
                    .tabItem { Label("已儲存", systemImage: "bookmark.fill") }
                    .tag(2)

                SafetyReportSheet(isEmbeddedTab: true)
                    .tabItem { Label("報平安", systemImage: "antenna.radiowaves.left.and.right") }
                    .tag(3)

                DeviceAndSettingsTabView()
                    .tabItem { Label("設備", systemImage: "applewatch") }
                    .tag(4)
            }
            .tint(PeakLinkTheme.accentOrange)

            if let toast = appState.toastMessage {
                Text(toast)
                    .font(.caption.bold())
                    .foregroundColor(PeakLinkTheme.bgPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(PeakLinkTheme.accentGreen)
                    .clipShape(Capsule())
                    .padding(.top, 52)
                    .onAppear {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) {
                            if appState.toastMessage == toast {
                                appState.toastMessage = nil
                            }
                        }
                    }
            }
        }
        .background(PeakLinkTheme.bgPrimary.ignoresSafeArea())
    }
}
