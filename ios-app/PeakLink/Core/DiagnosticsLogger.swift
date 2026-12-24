import Foundation

final class DiagnosticsLogger {
    static let header = "seq,phone_time,state,lat,lon,altitude,altitude_source,gps_accuracy,pace_3d_current,pace_3d_average,pace_2d_current,pace_2d_average,gap_current,gap_rolling,gap_average,grade_percent,distance_2d,distance_3d,eq_flat_dist,ascent,descent,elapsed_time,moving_time,paused_time,lap_number,lap_ep,lap_eph,heart_rate,cadence,temperature,gap_model,trackpoint_saved,reason\n"
    private let maxBytes: UInt64 = 5 * 1024 * 1024
    private var seq: Int = 0
    private let iso = ISO8601DateFormatter()

    let fileUrl: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("peaklink_diag.csv")
    }()

    init() {
        ensureHeader()
    }

    private func ensureHeader() {
        if !FileManager.default.fileExists(atPath: fileUrl.path) {
            try? Self.header.data(using: .utf8)?.write(to: fileUrl, options: .atomic)
        }
    }

    func logTick(
        state: ActivityState,
        point: GeoPoint?,
        accuracyM: Double?,
        snapshot: TrailRunSnapshot,
        heartRate: Int?,
        cadence: Int?,
        temperature: Double?,
        trackSaved: Bool,
        reason: String
    ) {
        seq += 1
        let line = String(
            format: "%d,%@,%@,%@,%@,%@,%@,%@,%@,%@,%@,%@,%@,%@,%@,%@,%.1f,%.1f,%.1f,%.1f,%.1f,%d,%d,%d,%d,%.2f,%@,%@,%@,%@,%@,%@,%@\n",
            seq,
            iso.string(from: Date()),
            state.rawValue,
            point.map { String(format: "%.6f", $0.lat) } ?? "",
            point.map { String(format: "%.6f", $0.lon) } ?? "",
            snapshot.altitudeM.map { String(format: "%.1f", $0) } ?? "",
            snapshot.altitudeSource,
            accuracyM.map { String(format: "%.1f", $0) } ?? "",
            snapshot.pace3dCurrentSecPerKm.map { TrailRunEngine.formatPace($0) } ?? "--:--",
            snapshot.pace3dAverageSecPerKm.map { TrailRunEngine.formatPace($0) } ?? "--:--",
            snapshot.pace2dCurrentSecPerKm.map { TrailRunEngine.formatPace($0) } ?? "--:--",
            snapshot.pace2dAverageSecPerKm.map { TrailRunEngine.formatPace($0) } ?? "--:--",
            snapshot.gapCurrentSecPerKm.map { TrailRunEngine.formatPace($0) } ?? "--:--",
            snapshot.gapRollingSecPerKm.map { TrailRunEngine.formatPace($0) } ?? "--:--",
            snapshot.gapAverageSecPerKm.map { TrailRunEngine.formatPace($0) } ?? "--:--",
            snapshot.gradePercent.map { String(format: "%.1f", $0) } ?? "",
            snapshot.distance2dM,
            snapshot.distance3dM,
            snapshot.equivalentFlatDistanceM,
            snapshot.ascentM,
            snapshot.descentM,
            snapshot.elapsedTimeSec,
            snapshot.movingTimeSec,
            snapshot.pausedTimeSec,
            snapshot.currentLapNumber,
            snapshot.currentLapEp,
            snapshot.currentLapEph.map { String(format: "%.2f", $0) } ?? "",
            heartRate.map(String.init) ?? "",
            cadence.map(String.init) ?? "",
            temperature.map { String(format: "%.1f", $0) } ?? "",
            TrailRunEngine.gapModelVersion,
            trackSaved ? "1" : "0",
            reason
        )
        append(line)
    }

    func logEvent(_ name: String) {
        seq += 1
        let line = "\(seq),\(iso.string(from: Date())),event,,,,,,,,,,,,,,,,,,,,,,,,,,,,,\(TrailRunEngine.gapModelVersion),0,\(name)\n"
        append(line)
    }

    private func append(_ line: String) {
        ensureHeader()
        if let attrs = try? FileManager.default.attributesOfItem(atPath: fileUrl.path),
           let size = attrs[.size] as? UInt64,
           size > maxBytes {
            clear()
        }
        guard let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: fileUrl) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        }
    }

    func clear() {
        seq = 0
        try? Self.header.data(using: .utf8)?.write(to: fileUrl, options: .atomic)
    }

    func fileSizeLabel() -> String {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileUrl.path),
              let size = attrs[.size] as? UInt64 else { return "0 KB" }
        if size < 1024 { return "\(size) B" }
        if size < 1024 * 1024 { return String(format: "%.1f KB", Double(size) / 1024.0) }
        return String(format: "%.2f MB", Double(size) / 1048576.0)
    }
}
