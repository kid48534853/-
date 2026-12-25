import Foundation
import CoreLocation

enum MountainPoiKind: String, Codable {
    case baiyue
    case hut
    case trailhead

    var label: String {
        switch self {
        case .baiyue: return "台灣百岳"
        case .hut: return "高山山屋／避難小屋"
        case .trailhead: return "主要登山口"
        }
    }
}

struct BaiyueStyleSettings: Codable, Equatable {
    var enabled: Bool = true
    var showPeaks: Bool = true
    var showHutsAndWater: Bool = true
    var darkContrastLabels: Bool = true
}

struct MountainPoi: Identifiable, Equatable {
    let id: String
    let baiyueNumber: Int?
    let name: String
    let elevationM: Int
    let lat: Double
    let lon: Double
    let rangeName: String
    let kind: MountainPoiKind
    let tier: Int // 1=核心代表百岳(小比例尺顯示), 2=其他百岳(中比例尺顯示), 3=山屋/登山口(大比例尺顯示)

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    var shortTitle: String {
        if kind == .baiyue {
            return "\(name) \(elevationM)m"
        }
        return name
    }
}

/**
 * 內建離線台灣百岳與高山山屋／登山口覆蓋資料集
 * 來源：中華民國山岳協會台灣百岳名錄 / OpenStreetMap 公開座標
 * 版本：v2026.1（更新日期：2026-12-25）
 */
enum TaiwanBaiyueData {
    static let sourceInfo = "中華民國山岳協會百岳名錄 / OpenStreetMap"
    static let version = "v2026.1"
    static let updatedDate = "2026-12-25"

    static let allPois: [MountainPoi] = [
        // 玉山山脈
        MountainPoi(id: "by_001", baiyueNumber: 1, name: "玉山", elevationM: 3952, lat: 23.47000, lon: 120.95727, rangeName: "玉山山脈", kind: .baiyue, tier: 1),
        MountainPoi(id: "by_003", baiyueNumber: 3, name: "玉山東峰", elevationM: 3869, lat: 23.47056, lon: 120.96583, rangeName: "玉山山脈", kind: .baiyue, tier: 2),
        MountainPoi(id: "by_004", baiyueNumber: 4, name: "玉山北峰", elevationM: 3858, lat: 23.48778, lon: 120.95972, rangeName: "玉山山脈", kind: .baiyue, tier: 2),
        MountainPoi(id: "by_005", baiyueNumber: 5, name: "玉山南峰", elevationM: 3844, lat: 23.44667, lon: 120.95889, rangeName: "玉山山脈", kind: .baiyue, tier: 2),
        MountainPoi(id: "by_025", baiyueNumber: 25, name: "玉山西峰", elevationM: 3518, lat: 23.47083, lon: 120.93556, rangeName: "玉山山脈", kind: .baiyue, tier: 2),
        MountainPoi(id: "by_055", baiyueNumber: 55, name: "玉山前峰", elevationM: 3239, lat: 23.47250, lon: 120.91639, rangeName: "玉山山脈", kind: .baiyue, tier: 2),
        // 雪山山脈
        MountainPoi(id: "by_002", baiyueNumber: 2, name: "雪山", elevationM: 3886, lat: 24.38333, lon: 121.23194, rangeName: "雪山山脈", kind: .baiyue, tier: 1),
        MountainPoi(id: "by_011", baiyueNumber: 11, name: "雪山北峰", elevationM: 3703, lat: 24.41583, lon: 121.23389, rangeName: "雪山山脈", kind: .baiyue, tier: 2),
        MountainPoi(id: "by_074", baiyueNumber: 74, name: "雪山東峰", elevationM: 3201, lat: 24.39139, lon: 121.27222, rangeName: "雪山山脈", kind: .baiyue, tier: 2),
        MountainPoi(id: "by_027", baiyueNumber: 27, name: "大霸尖山", elevationM: 3492, lat: 24.46083, lon: 121.25778, rangeName: "雪山山脈", kind: .baiyue, tier: 1),
        MountainPoi(id: "by_036", baiyueNumber: 36, name: "品田山", elevationM: 3524, lat: 24.42667, lon: 121.26694, rangeName: "雪山山脈", kind: .baiyue, tier: 2),
        MountainPoi(id: "by_042", baiyueNumber: 42, name: "桃山", elevationM: 3325, lat: 24.43222, lon: 121.30417, rangeName: "雪山山脈", kind: .baiyue, tier: 2),
        MountainPoi(id: "by_056", baiyueNumber: 56, name: "池有山", elevationM: 3303, lat: 24.43028, lon: 121.28194, rangeName: "雪山山脈", kind: .baiyue, tier: 2),
        MountainPoi(id: "by_043", baiyueNumber: 43, name: "喀拉業山", elevationM: 3133, lat: 24.45083, lon: 121.32083, rangeName: "雪山山脈", kind: .baiyue, tier: 2),
        MountainPoi(id: "by_030", baiyueNumber: 30, name: "志佳陽大山", elevationM: 3345, lat: 24.36194, lon: 121.24694, rangeName: "雪山山脈", kind: .baiyue, tier: 2),
        // 中央山脈北段（南湖、中央尖、奇萊、合歡、畢祿、羊頭）
        MountainPoi(id: "by_008", baiyueNumber: 8, name: "南湖大山", elevationM: 3742, lat: 24.36361, lon: 121.43917, rangeName: "中央山脈", kind: .baiyue, tier: 1),
        MountainPoi(id: "by_010", baiyueNumber: 10, name: "中央尖山", elevationM: 3705, lat: 24.31611, lon: 121.41833, rangeName: "中央山脈", kind: .baiyue, tier: 1),
        MountainPoi(id: "by_014", baiyueNumber: 14, name: "奇萊北峰", elevationM: 3607, lat: 24.11722, lon: 121.33417, rangeName: "中央山脈", kind: .baiyue, tier: 1),
        MountainPoi(id: "by_020", baiyueNumber: 20, name: "奇萊主峰", elevationM: 3560, lat: 24.08611, lon: 121.32278, rangeName: "中央山脈", kind: .baiyue, tier: 2),
        MountainPoi(id: "by_058", baiyueNumber: 58, name: "奇萊南峰", elevationM: 3358, lat: 24.05333, lon: 121.27972, rangeName: "中央山脈", kind: .baiyue, tier: 2),
        MountainPoi(id: "by_034", baiyueNumber: 34, name: "合歡主峰", elevationM: 3417, lat: 24.14222, lon: 121.27139, rangeName: "中央山脈", kind: .baiyue, tier: 1),
        MountainPoi(id: "by_035", baiyueNumber: 35, name: "合歡東峰", elevationM: 3421, lat: 24.13611, lon: 121.28194, rangeName: "中央山脈", kind: .baiyue, tier: 2),
        MountainPoi(id: "by_032", baiyueNumber: 32, name: "合歡北峰", elevationM: 3422, lat: 24.18167, lon: 121.28139, rangeName: "中央山脈", kind: .baiyue, tier: 2),
        MountainPoi(id: "by_096", baiyueNumber: 96, name: "石門山", elevationM: 3237, lat: 24.15167, lon: 121.28472, rangeName: "中央山脈", kind: .baiyue, tier: 2),
        MountainPoi(id: "by_039", baiyueNumber: 39, name: "畢祿山", elevationM: 3371, lat: 24.21278, lon: 121.34528, rangeName: "中央山脈", kind: .baiyue, tier: 2),
        MountainPoi(id: "by_095", baiyueNumber: 95, name: "羊頭山", elevationM: 3035, lat: 24.20500, lon: 121.40444, rangeName: "中央山脈", kind: .baiyue, tier: 2),
        MountainPoi(id: "by_073", baiyueNumber: 73, name: "南華山", elevationM: 3184, lat: 24.04139, lon: 121.28278, rangeName: "中央山脈", kind: .baiyue, tier: 2),
        MountainPoi(id: "by_062", baiyueNumber: 62, name: "能高山", elevationM: 3262, lat: 23.99167, lon: 121.25972, rangeName: "中央山脈", kind: .baiyue, tier: 2),
        // 中央山脈中南段（秀姑巒、馬博拉斯、向陽、三叉、嘉明湖周邊、北大武）
        MountainPoi(id: "by_006", baiyueNumber: 6, name: "秀姑巒山", elevationM: 3825, lat: 23.49667, lon: 121.05750, rangeName: "中央山脈", kind: .baiyue, tier: 1),
        MountainPoi(id: "by_007", baiyueNumber: 7, name: "馬博拉斯山", elevationM: 3785, lat: 23.51667, lon: 121.06667, rangeName: "中央山脈", kind: .baiyue, tier: 2),
        MountainPoi(id: "by_012", baiyueNumber: 12, name: "大水窟山", elevationM: 3642, lat: 23.47028, lon: 121.04167, rangeName: "中央山脈", kind: .baiyue, tier: 2),
        MountainPoi(id: "by_016", baiyueNumber: 16, name: "向陽山", elevationM: 3603, lat: 23.27472, lon: 120.96167, rangeName: "中央山脈", kind: .baiyue, tier: 1),
        MountainPoi(id: "by_028", baiyueNumber: 28, name: "三叉山", elevationM: 3496, lat: 23.29667, lon: 121.02833, rangeName: "中央山脈", kind: .baiyue, tier: 2),
        MountainPoi(id: "by_013", baiyueNumber: 13, name: "新康山", elevationM: 3331, lat: 23.31667, lon: 121.13222, rangeName: "中央山脈", kind: .baiyue, tier: 2),
        MountainPoi(id: "by_092", baiyueNumber: 92, name: "關山", elevationM: 3668, lat: 23.22667, lon: 120.91194, rangeName: "中央山脈", kind: .baiyue, tier: 1),
        MountainPoi(id: "by_090", baiyueNumber: 90, name: "北大武山", elevationM: 3092, lat: 22.62639, lon: 120.76111, rangeName: "中央山脈", kind: .baiyue, tier: 1),
        MountainPoi(id: "by_085", baiyueNumber: 85, name: "郡大山", elevationM: 3265, lat: 23.58389, lon: 120.96139, rangeName: "玉山山脈", kind: .baiyue, tier: 2),
        MountainPoi(id: "by_068", baiyueNumber: 68, name: "西巒大山", elevationM: 3081, lat: 23.69528, lon: 120.94694, rangeName: "玉山山脈", kind: .baiyue, tier: 2),
        MountainPoi(id: "by_065", baiyueNumber: 65, name: "白姑大山", elevationM: 3341, lat: 24.19139, lon: 121.11306, rangeName: "雪山山脈", kind: .baiyue, tier: 2),
        // 高山山屋與主要登山口（大比例尺顯示）
        MountainPoi(id: "hut_paiyun", baiyueNumber: nil, name: "排雲山莊", elevationM: 3402, lat: 23.46583, lon: 120.94972, rangeName: "玉山山脈", kind: .hut, tier: 3),
        MountainPoi(id: "hut_369", baiyueNumber: nil, name: "三六九山莊", elevationM: 3150, lat: 24.38472, lon: 121.25556, rangeName: "雪山山脈", kind: .hut, tier: 3),
        MountainPoi(id: "hut_qika", baiyueNumber: nil, name: "七卡山莊", elevationM: 2463, lat: 24.39111, lon: 121.29083, rangeName: "雪山山脈", kind: .hut, tier: 3),
        MountainPoi(id: "hut_tianchih", baiyueNumber: nil, name: "天池山莊", elevationM: 2860, lat: 24.04333, lon: 121.26333, rangeName: "中央山脈", kind: .hut, tier: 3),
        MountainPoi(id: "hut_chenggong", baiyueNumber: nil, name: "成功山屋", elevationM: 2879, lat: 24.13250, lon: 121.30944, rangeName: "中央山脈", kind: .hut, tier: 3),
        MountainPoi(id: "hut_yunleng", baiyueNumber: nil, name: "雲稜山屋", elevationM: 2610, lat: 24.36528, lon: 121.38500, rangeName: "中央山脈", kind: .hut, tier: 3),
        MountainPoi(id: "hut_nanhu", baiyueNumber: nil, name: "南湖山屋", elevationM: 3390, lat: 24.37417, lon: 121.43444, rangeName: "中央山脈", kind: .hut, tier: 3),
        MountainPoi(id: "hut_jiaming", baiyueNumber: nil, name: "嘉明湖山屋", elevationM: 3350, lat: 23.27750, lon: 120.98667, rangeName: "中央山脈", kind: .hut, tier: 3),
        MountainPoi(id: "hut_kuigu", baiyueNumber: nil, name: "檜谷山莊", elevationM: 2150, lat: 22.61694, lon: 120.73306, rangeName: "中央山脈", kind: .hut, tier: 3),
        MountainPoi(id: "th_tatajia", baiyueNumber: nil, name: "塔塔加登山口", elevationM: 2610, lat: 23.47083, lon: 120.90194, rangeName: "玉山山脈", kind: .trailhead, tier: 3),
        MountainPoi(id: "th_wuling", baiyueNumber: nil, name: "雪山登山口", elevationM: 2140, lat: 24.38361, lon: 121.30222, rangeName: "雪山山脈", kind: .trailhead, tier: 3)
    ]

    static func visiblePois(forZoom zoom: Double, settings: BaiyueStyleSettings) -> [MountainPoi] {
        guard settings.enabled else { return [] }
        return allPois.filter { poi in
            switch poi.kind {
            case .baiyue:
                guard settings.showPeaks else { return false }
                if zoom < 9.5 { return poi.tier == 1 }
                return true
            case .hut, .trailhead:
                guard settings.showHutsAndWater else { return false }
                return zoom >= 11.5
            }
        }
    }

    static func zoomTier(for zoom: Double) -> Int {
        if zoom < 9.5 { return 1 }
        if zoom < 11.5 { return 2 }
        return 3
    }
}
