import Foundation

enum ReportTemplate: String, CaseIterable, Identifiable {
    case safeMoving = "平安行進"
    case departed = "已出發"
    case summited = "已登頂"
    case descending = "開始下山"
    case returned = "已回登山口"
    case needHelp = "需要協助"

    var id: String { rawValue }
    var isEmergency: Bool { self == .needHelp }

    var defaultText: String {
        switch self {
        case .safeMoving: return "我目前平安，正在依計畫行進。"
        case .departed: return "我已從登山口出發，開始今日行程。"
        case .summited: return "我已平安登頂，休息後會依計畫下山。"
        case .descending: return "我已開始下山，預計依計畫返程。"
        case .returned: return "我已平安回到登山口，行程結束。"
        case .needHelp: return "我目前需要協助，請儘速聯繫或通報相關單位！"
        }
    }
}

struct WeatherInfo {
    var available: Bool = false
    var tempC: Double?
    var windKmh: Double?
    var description: String = "目前無法取得（離線或查詢失敗）"
    var observedAt: String = ""
}

final class SafetyReportService {
    private let docsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
    private var configUrl: URL { docsDir.appendingPathComponent("peaklink_line_config.json") }
    private var queueUrl: URL { docsDir.appendingPathComponent("peaklink_report_queue.json") }

    func loadConfig() -> SafetyReportConfig {
        guard let data = try? Data(contentsOf: configUrl),
              let cfg = try? JSONDecoder().decode(SafetyReportConfig.self, from: data) else {
            return SafetyReportConfig()
        }
        return cfg
    }

    func saveConfig(_ config: SafetyReportConfig) {
        if let data = try? JSONEncoder().encode(config) {
            try? data.write(to: configUrl, options: .atomic)
        }
    }

    func loadQueue() -> [QueuedSafetyReport] {
        guard let data = try? Data(contentsOf: queueUrl),
              let list = try? JSONDecoder().decode([QueuedSafetyReport].self, from: data) else {
            return []
        }
        return list
    }

    func saveQueue(_ queue: [QueuedSafetyReport]) {
        if queue.isEmpty {
            try? FileManager.default.removeItem(at: queueUrl)
            return
        }
        if let data = try? JSONEncoder().encode(queue) {
            try? data.write(to: queueUrl, options: .atomic)
        }
    }

    func fetchWeather(lat: Double, lon: Double) async -> WeatherInfo {
        let urlStr = String(
            format: "https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f&current=temperature_2m,weather_code,wind_speed_10m&timezone=auto",
            lat, lon
        )
        guard let url = URL(string: urlStr) else { return WeatherInfo() }
        var req = URLRequest(url: url)
        req.timeoutInterval = 5.0
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let cur = obj["current"] as? [String: Any],
                  let temp = cur["temperature_2m"] as? Double else {
                return WeatherInfo()
            }
            let wind = cur["wind_speed_10m"] as? Double
            let code = cur["weather_code"] as? Int ?? -1
            let time = (cur["time"] as? String ?? "").replacingOccurrences(of: "T", with: " ")
            return WeatherInfo(
                available: true,
                tempC: temp,
                windKmh: wind,
                description: weatherZh(code),
                observedAt: time
            )
        } catch {
            return WeatherInfo()
        }
    }

    func buildMessage(
        template: ReportTemplate,
        customText: String,
        location: GeoPoint?,
        accuracyM: Double?,
        weather: WeatherInfo,
        reportId: String = "rpt_\(Int(Date().timeIntervalSince1970))_\(UUID().uuidString.prefix(6))"
    ) -> (reportId: String, text: String) {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let now = Date()
        let body = customText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? template.defaultText : customText

        var lines: [String] = []
        lines.append(template.isEmergency ? "🆘【緊急求助】" : "【PeakLink iOS 報平安】")
        lines.append(body)
        lines.append("")
        lines.append("🕒 回報時間：\(fmt.string(from: now))")

        if let loc = location {
            lines.append(String(format: "📍 座標：%.6f, %.6f", loc.lat, loc.lon))
            lines.append(String(format: "🗺 地圖：https://maps.google.com/?q=%.6f,%.6f", loc.lat, loc.lon))
            let accTxt = accuracyM.map { String(format: "±%.0fm", $0) } ?? "未知精度"
            lines.append("📡 來源：iPhone GPS（\(accTxt)）")
            if let ele = loc.ele {
                lines.append(String(format: "⛰ 海拔：%.0f m", ele))
            } else {
                lines.append("⛰ 海拔：無法取得")
            }
        } else {
            lines.append("📍 座標：目前無法取得定位")
        }

        if weather.available, let t = weather.tempC {
            let wTxt = weather.windKmh.map { String(format: " · 風速 %.1f km/h", $0) } ?? ""
            lines.append(String(format: "🌤 當地天氣：%@ · %.1f°C%@（Open-Meteo %@）", weather.description, t, wTxt, weather.observedAt))
        } else {
            lines.append("🌤 當地天氣：目前無法取得（離線或查詢失敗）")
        }
        lines.append("🆔 編號：\(reportId)")
        if template.isEmergency {
            lines.append("🆘 請儘速確認狀態或協助通報！")
        }
        return (reportId, lines.joined(separator: "\n"))
    }

    func sendToRelay(config: SafetyReportConfig, to targetId: String, reportId: String, isEmergency: Bool, text: String) async -> (Bool, String) {
        guard let url = URL(string: config.relayUrl.trimmingCharacters(in: .whitespaces)) else {
            return (false, "中繼網址格式錯誤")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 10.0
        req.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "secret": config.relaySecret,
            "to": targetId,
            "report_id": reportId,
            "is_emergency": isEmergency,
            "text": text
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else {
            return (false, "編碼失敗")
        }
        req.httpBody = data
        do {
            let (respData, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let respText = String(data: respData, encoding: .utf8) ?? ""
            if (200...299).contains(code) && !respText.lowercased().contains("\"ok\":false") {
                return (true, "已送達 LINE")
            }
            return (false, "HTTP \(code)")
        } catch {
            return (false, "等待網路補送")
        }
    }

    private func weatherZh(_ code: Int) -> String {
        switch code {
        case 0: return "晴朗"
        case 1: return "大致晴朗"
        case 2: return "局部多雲"
        case 3: return "陰天"
        case 45, 48: return "有霧"
        case 51, 53, 55: return "毛毛雨"
        case 61, 63, 65: return "下雨"
        case 80, 81, 82: return "陣雨"
        case 95, 96, 99: return "雷雨"
        default: return "未知天氣"
        }
    }
}
