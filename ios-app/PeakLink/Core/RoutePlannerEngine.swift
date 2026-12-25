import Foundation

enum PlannerProfile: String, CaseIterable, Identifiable, Codable {
    case hiking = "hiking"
    case trailRun = "trail_run"
    case walking = "walking"
    case straightLine = "straight_line"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .hiking: return "登山步道"
        case .trailRun: return "越野跑"
        case .walking: return "道路步行"
        case .straightLine: return "手繪直線"
        }
    }

    var brouterProfile: String {
        switch self {
        case .hiking: return "hiking-mountain"
        case .trailRun: return "trekking"
        case .walking: return "foot-short"
        case .straightLine: return "straight"
        }
    }
}

struct PlannedSegment: Codable, Identifiable {
    var id: String = UUID().uuidString
    var points: [GeoPoint]
    var isStraightLine: Bool
}

struct PlannerDraft: Codable {
    var profile: PlannerProfile
    var waypoints: [GeoPoint]
    var segments: [PlannedSegment]
}

/**
 * 互動式 GPX 路線規劃器：
 * - 自動吸附 OSM 山徑／林道／道路（BRouter 路由服務，含高程）
 * - 若網路無法連線或無路由資料，明確提示原因，絕不偷偷改畫直線
 * - 支援 Undo / Redo / 反轉 / 環線 / 草稿自動持久化與重啟恢復
 */
final class RoutePlannerEngine: ObservableObject {
    @Published var isPlanning: Bool = false
    @Published var profile: PlannerProfile = .hiking
    @Published var waypoints: [GeoPoint] = []
    @Published var segments: [PlannedSegment] = []
    @Published var isRouting: Bool = false
    @Published var statusText: String = "點擊地圖依序設定起點、途經點與終點"

    private var undoStack: [([GeoPoint], [PlannedSegment])] = []
    private var redoStack: [([GeoPoint], [PlannedSegment])] = []
    private var activeTask: Task<Void, Never>?
    var offlineRouter: OfflinePmtilesRouter?

    private let draftUrl: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("peaklink_planner_draft.json")
    }()

    init() {
        loadDraft()
    }

    var allPoints: [GeoPoint] {
        var out: [GeoPoint] = []
        for seg in segments {
            for pt in seg.points {
                if let last = out.last, last.distanceMeters(to: pt) < 0.5 { continue }
                out.append(pt)
            }
        }
        return out
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    func addWaypoint(_ pt: GeoPoint) {
        pushUndo()
        waypoints.append(pt)
        if waypoints.count == 1 {
            statusText = "已設起點，請繼續點選下一個途經點或終點"
            saveDraft()
            return
        }
        recomputeLastSegment()
    }

    func undo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append((waypoints, segments))
        activeTask?.cancel()
        waypoints = prev.0
        segments = prev.1
        statusText = waypoints.isEmpty ? "已復原至空白狀態" : "已復原（共 \(waypoints.count) 個點）"
        saveDraft()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append((waypoints, segments))
        activeTask?.cancel()
        waypoints = next.0
        segments = next.1
        statusText = "已重做（共 \(waypoints.count) 個點）"
        saveDraft()
    }

    func reverseRoute() {
        guard waypoints.count >= 2 else { return }
        pushUndo()
        waypoints.reverse()
        segments = segments.reversed().map {
            PlannedSegment(points: $0.points.reversed(), isStraightLine: $0.isStraightLine)
        }
        statusText = "已反轉路線方向"
        saveDraft()
    }

    func closeLoop() {
        guard let first = waypoints.first, waypoints.count >= 2 else { return }
        addWaypoint(first)
    }

    func clearAll() {
        activeTask?.cancel()
        waypoints = []
        segments = []
        undoStack = []
        redoStack = []
        statusText = "已清除規劃草稿"
        try? FileManager.default.removeItem(at: draftUrl)
    }

    func buildRoute(customName: String) -> GpxRoute? {
        let pts = allPoints
        guard pts.count >= 2 else { return nil }
        let title = customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "規劃路線 \(Self.timestampLabel())"
            : customName.trimmingCharacters(in: .whitespacesAndNewlines)
        let stats = ElevationAndEpEngine.analyze(routeName: title, rawPoints: pts)
        return GpxRoute(
            id: UUID().uuidString,
            name: title,
            points: pts,
            distanceKm: stats.distance3dKm,
            ascentM: stats.ascentM,
            descentM: stats.descentM,
            isRecorded: false,
            createdAtMs: Int64(Date().timeIntervalSince1970 * 1000),
            activityType: profile == .trailRun ? "trail_run" : "hiking",
            totalEp: stats.ep,
            totalEph: stats.estimatedEph
        )
    }

    private func pushUndo() {
        undoStack.append((waypoints, segments))
        if undoStack.count > 20 { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    private func recomputeLastSegment() {
        guard waypoints.count >= 2 else { return }
        let from = waypoints[waypoints.count - 2]
        let to = waypoints[waypoints.count - 1]
        activeTask?.cancel()

        if profile == .straightLine {
            segments.append(PlannedSegment(points: [from, to], isStraightLine: true))
            statusText = "已加入手繪直線段（共 \(waypoints.count) 點）"
            saveDraft()
            return
        }

        isRouting = true
        let useOffline = offlineRouter?.isAvailable == true
        statusText = useOffline ? "飛航模式離線吸附山徑計算中..." : "正在吸附山徑／道路計算中..."
        let selectedProfile = profile
        let brouterProfile = profile.brouterProfile

        activeTask = Task {
            // 1. 優先使用 100% 離線 PMTiles MVT A* 自動吸附路由（飛航模式直接可用）
            if let router = self.offlineRouter, router.isAvailable {
                let offRes = router.route(from: from, to: to, profile: selectedProfile)
                if Task.isCancelled { return }
                switch offRes {
                case .success(let pts):
                    await MainActor.run {
                        self.isRouting = false
                        self.segments.append(PlannedSegment(points: pts, isStraightLine: false))
                        let stats = ElevationAndEpEngine.analyze(routeName: "Draft", rawPoints: self.allPoints)
                        self.statusText = String(format: "✓ 離線山徑吸附 · 3D %.2f km · ↑%.0fm · EP %.2f", stats.distance3dKm, stats.ascentM, stats.ep)
                        self.saveDraft()
                    }
                    return
                case .failure(let offErr):
                    // 若離線失敗且有網路則嘗試線上 BRouter 備援；否則明確告知錯誤，絕不偷偷畫直線
                    let onlineRes = await self.fetchBRouterSegment(from: from, to: to, brouterProfile: brouterProfile)
                    if Task.isCancelled { return }
                    await MainActor.run {
                        self.isRouting = false
                        switch onlineRes {
                        case .success(let pts):
                            self.segments.append(PlannedSegment(points: pts, isStraightLine: false))
                            let stats = ElevationAndEpEngine.analyze(routeName: "Draft", rawPoints: self.allPoints)
                            self.statusText = String(format: "已吸附路線(線上) · 3D %.2f km · ↑%.0fm · EP %.2f", stats.distance3dKm, stats.ascentM, stats.ep)
                            self.saveDraft()
                        case .failure:
                            if !self.waypoints.isEmpty { self.waypoints.removeLast() }
                            self.statusText = "⚠ 離線路由失敗：\(offErr.localizedDescription)（可切換「手繪直線」）"
                            self.saveDraft()
                        }
                    }
                    return
                }
            }

            // 2. 尚未下載 PMTiles 時走線上 BRouter
            let result = await fetchBRouterSegment(from: from, to: to, brouterProfile: brouterProfile)
            if Task.isCancelled { return }
            await MainActor.run {
                self.isRouting = false
                switch result {
                case .success(let pts):
                    self.segments.append(PlannedSegment(points: pts, isStraightLine: false))
                    let stats = ElevationAndEpEngine.analyze(routeName: "Draft", rawPoints: self.allPoints)
                    self.statusText = String(format: "已吸附路線 · 3D %.2f km · ↑%.0fm · EP %.2f", stats.distance3dKm, stats.ascentM, stats.ep)
                    self.saveDraft()
                case .failure(let errMsg):
                    if !self.waypoints.isEmpty { self.waypoints.removeLast() }
                    self.statusText = "⚠ 無法自動吸附：\(errMsg)（請下載向量魯地圖 .pmtiles 或切換「手繪直線」）"
                    self.saveDraft()
                }
            }
        }
    }

    private enum RouteError: LocalizedError {
        case message(String)
        var errorDescription: String? {
            if case .message(let m) = self { return m }
            return "未知錯誤"
        }
    }

    private func fetchBRouterSegment(from: GeoPoint, to: GeoPoint, brouterProfile: String) async -> Result<[GeoPoint], RouteError> {
        let urlStr = String(
            format: "https://brouter.de/brouter?lonlats=%.6f,%.6f|%.6f,%.6f&profile=%@&alternativeidx=0&format=geojson",
            from.lon, from.lat, to.lon, to.lat, brouterProfile
        )
        guard let url = URL(string: urlStr) else {
            return .failure(.message("網址建立失敗"))
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10.0
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                return .failure(.message("路由服務回應 HTTP \(code)"))
            }
            guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let features = obj["features"] as? [[String: Any]],
                  let geom = features.first?["geometry"] as? [String: Any],
                  let coords = geom["coordinates"] as? [[Double]],
                  coords.count >= 2 else {
                return .failure(.message("附近無可通行山徑或道路"))
            }
            let pts = coords.map { arr in
                GeoPoint(
                    lat: arr[1],
                    lon: arr[0],
                    ele: arr.count >= 3 ? arr[2] : nil
                )
            }
            return .success(pts)
        } catch {
            return .failure(.message("離線或連線逾時"))
        }
    }

    private func saveDraft() {
        let draft = PlannerDraft(profile: profile, waypoints: waypoints, segments: segments)
        if let data = try? JSONEncoder().encode(draft) {
            try? data.write(to: draftUrl, options: .atomic)
        }
    }

    private func loadDraft() {
        guard let data = try? Data(contentsOf: draftUrl),
              let draft = try? JSONDecoder().decode(PlannerDraft.self, from: data),
              !draft.waypoints.isEmpty else { return }
        profile = draft.profile
        waypoints = draft.waypoints
        segments = draft.segments
        statusText = "已自動恢復未儲存草稿（\(waypoints.count) 點）"
    }

    private static func timestampLabel() -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "MMdd_HHmm"
        return fmt.string(from: Date())
    }
}
