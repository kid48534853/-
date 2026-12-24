import Foundation

/**
 * PeakLink 越野跑核心計算引擎（1:1 對應 Garmin Connect IQ 越野跑版 v0.5.0 規格）
 * - 3D 距離增量 = sqrt(水平位移² + 海拔變化²)
 * - 即時爬升／下降：解耦 EMA (alpha=0.25) + 2.0m 峰谷遲滯
 * - GAP 模型：trail_conservative_v1（Minetti 能量成本多項式，以水平距離與坡度計算，絕不重複用 3D 配速調整）
 * - 滾動 GAP：視窗移動時間 / 視窗等效平地距離總和（暫停期間不計入）
 * - 自動暫停：步頻=0、8 秒位移<3m、海拔變化<2m、平滑 3D 速度<0.25 m/s；手動暫停優先
 */
final class TrailRunEngine {
    static let gapModelVersion = "trail_conservative_v1"
    private let elevEmaAlpha = 0.25
    private let elevHysteresisM = 2.0
    private let anchorMinHorizM = 2.5

    struct MotionSample {
        let timestampSec: Double
        let dtSec: Double
        let d2dM: Double
        let d3dM: Double
        let eqFlatDistM: Double
        let dzM: Double
    }

    struct GradePoint {
        let timestampSec: Double
        let cum2dM: Double
        let altM: Double
    }

    struct AnchorPoint {
        let timestampSec: Double
        let point: GeoPoint
        let altM: Double?
    }

    var settings: TrailRunSettings = TrailRunSettings()
    var snapshot = TrailRunSnapshot()
    var completedLaps: [LapRecord] = []

    private var emaAltitude: Double?
    private var refEle: Double?
    private var extEle: Double?
    private var elevDir: Int = 0 // 0=未定, 1=上, -1=下

    private var anchorPoint: GeoPoint?
    private var anchorAltM: Double?
    private var lastValidGrade: Double?
    private var lastValidGradeTimeSec: Double = 0

    private var motionWindow: [MotionSample] = []
    private var gradeHistory: [GradePoint] = []
    private var recentAnchors: [AnchorPoint] = []
    private var speed3dEma: Double = 0

    private var lastSavedTrackPoint: GeoPoint?
    private var lastSavedTrackAltM: Double?
    private var lastSavedTrackTimeSec: Double = 0

    // 自動暫停／恢復計數器
    private var stationaryStreakSec: Int = 0
    private var cadenceResumeStreakSec: Int = 0

    // 單圈心率／步頻統計
    private var lapHrSum: Int = 0
    private var lapHrCount: Int = 0
    private var lapCadSum: Int = 0
    private var lapCadCount: Int = 0

    func reset() {
        snapshot = TrailRunSnapshot()
        completedLaps = []
        emaAltitude = nil
        refEle = nil
        extEle = nil
        elevDir = 0
        anchorPoint = nil
        anchorAltM = nil
        lastValidGrade = nil
        lastValidGradeTimeSec = 0
        motionWindow = []
        gradeHistory = []
        recentAnchors = []
        speed3dEma = 0
        lastSavedTrackPoint = nil
        lastSavedTrackAltM = nil
        lastSavedTrackTimeSec = 0
        stationaryStreakSec = 0
        cadenceResumeStreakSec = 0
        lapHrSum = 0; lapHrCount = 0
        lapCadSum = 0; lapCadCount = 0
    }

    func restore(from session: PersistedTrailSession) {
        reset()
        snapshot.elapsedTimeSec = session.elapsedTimeSec
        snapshot.movingTimeSec = session.movingTimeSec
        snapshot.pausedTimeSec = session.pausedTimeSec
        snapshot.distance2dM = session.distance2dM
        snapshot.distance3dM = session.distance3dM
        snapshot.equivalentFlatDistanceM = session.equivalentFlatDistanceM
        snapshot.ascentM = session.ascentM
        snapshot.descentM = session.descentM
        snapshot.currentLapNumber = session.currentLapNumber
        snapshot.currentLapElapsedSec = session.currentLapElapsedSec
        snapshot.currentLapMovingSec = session.currentLapMovingSec
        snapshot.currentLapDist2dM = session.currentLapDist2dM
        snapshot.currentLapDist3dM = session.currentLapDist3dM
        snapshot.currentLapEqFlatDistM = session.currentLapEqFlatDistM
        snapshot.currentLapAscentM = session.currentLapAscentM
        snapshot.currentLapDescentM = session.currentLapDescentM
        completedLaps = session.laps
        recomputeDerivedMetrics(isPaused: session.activityState.isPausedState, gpsValid: false)
    }

    func clearRollingWindowsOnPause() {
        motionWindow.removeAll()
        speed3dEma = 0
        stationaryStreakSec = 0
        cadenceResumeStreakSec = 0
    }

    func onResume(nowSec: Double, currentPoint: GeoPoint?, altM: Double?) {
        anchorPoint = currentPoint
        anchorAltM = altM
        lastSavedTrackPoint = currentPoint
        lastSavedTrackAltM = altM
        lastSavedTrackTimeSec = nowSec
        motionWindow.removeAll()
        stationaryStreakSec = 0
        cadenceResumeStreakSec = 0
    }

    /// Minetti 能量成本模型：坡度 i 為小數（如 10% = 0.10）
    static func gapFactor(gradePercent: Double) -> Double {
        let clampedPct = max(-35.0, min(35.0, gradePercent))
        let i = clampedPct / 100.0
        let i2 = i * i
        let i3 = i2 * i
        let i4 = i3 * i
        let i5 = i4 * i
        let cost = 155.4 * i5 - 30.4 * i4 - 43.3 * i3 + 46.3 * i2 + 19.5 * i + 3.6
        let ratio = cost / 3.6
        if i >= 0 {
            return min(2.20, max(1.0, ratio))
        } else {
            return max(0.75, 1.0 + 0.5 * (ratio - 1.0))
        }
    }

    /// 每 1 秒心跳呼叫一次；回傳 (新狀態, 是否應存軌跡點, 原因, 是否觸發自動單圈)
    func tick(
        nowSec: Double,
        state: ActivityState,
        point: GeoPoint?,
        rawAltM: Double?,
        altSource: String,
        gpsAccuracyM: Double?,
        cadenceSpm: Int?,
        heartRateBpm: Int?
    ) -> (newState: ActivityState, shouldSaveTrack: Bool, reason: String, triggeredLap: LapRecord?) {
        guard state == .recording || state == .autoPaused || state == .paused else {
            return (state, false, "not_recording", nil)
        }

        // 1. 時間累計
        snapshot.elapsedTimeSec += 1
        snapshot.currentLapElapsedSec += 1
        if state == .recording {
            snapshot.movingTimeSec += 1
            snapshot.currentLapMovingSec += 1
        } else {
            snapshot.pausedTimeSec += 1
        }

        // 2. 更新海拔 EMA 平滑
        snapshot.altitudeSource = altSource
        var smoothedAlt = emaAltitude
        if let raw = rawAltM {
            if let prev = emaAltitude {
                smoothedAlt = prev + elevEmaAlpha * (raw - prev)
            } else {
                smoothedAlt = raw
            }
            emaAltitude = smoothedAlt
            snapshot.altitudeM = smoothedAlt
        }

        let gpsGood = point != nil && (gpsAccuracyM == nil || (gpsAccuracyM ?? 999) <= 25.0)
        var dh = 0.0
        var dz = 0.0
        var d3d = 0.0
        var eqFlat = 0.0

        // 3. 更新最近 8 秒位置歷史（供自動暫停與恢復判斷）
        if let p = point, gpsGood {
            recentAnchors.append(AnchorPoint(timestampSec: nowSec, point: p, altM: smoothedAlt))
            recentAnchors.removeAll { nowSec - $0.timestampSec > 8.5 }
        }

        let (horiz8s, altDelta8s) = recentDisplacement(windowSec: 8.0, nowSec: nowSec)
        let cad = cadenceSpm ?? 0

        // 4. 自動暫停／自動恢復判定（手動暫停優先）
        var nextState = state
        if state == .recording && settings.autoPauseEnabled {
            let noCadence = cad <= 0
            let smallHoriz = horiz8s < 3.0
            let smallAlt = altDelta8s < 2.0
            let lowSpeed = speed3dEma < 0.25
            if noCadence && smallHoriz && smallAlt && lowSpeed {
                stationaryStreakSec += 1
                if stationaryStreakSec >= max(3, settings.autoPauseStreakSec) {
                    nextState = .autoPaused
                    clearRollingWindowsOnPause()
                }
            } else {
                stationaryStreakSec = 0
            }
        } else if state == .autoPaused {
            if cad > 0 {
                cadenceResumeStreakSec += 1
            } else {
                cadenceResumeStreakSec = 0
            }
            if cadenceResumeStreakSec >= 2 || horiz8s >= 4.0 || altDelta8s >= 3.0 {
                nextState = .recording
                onResume(nowSec: nowSec, currentPoint: point, altM: smoothedAlt)
            }
        }

        // 5. 若處於暫停狀態，不累積距離／爬升／滾動視窗
        if nextState.isPausedState {
            recomputeDerivedMetrics(isPaused: true, gpsValid: gpsGood)
            let reason = nextState == .autoPaused ? "auto_paused" : "manual_paused"
            return (nextState, false, reason, nil)
        }

        // 6. 記錄心率／步頻供單圈平均
        if let hr = heartRateBpm, hr > 0 {
            lapHrSum += hr; lapHrCount += 1
        }
        if let c = cadenceSpm, c > 0 {
            lapCadSum += c; lapCadCount += 1
        }

        // 7. 累積解耦即時爬升／下降（2.0m 峰谷遲滯）
        if let e = smoothedAlt {
            if refEle == nil || extEle == nil {
                refEle = e
                extEle = e
                elevDir = 0
            } else if elevDir == 0 {
                let d = e - refEle!
                if d >= elevHysteresisM {
                    snapshot.ascentM += d
                    snapshot.currentLapAscentM += d
                    extEle = e
                    elevDir = 1
                } else if d <= -elevHysteresisM {
                    snapshot.descentM += -d
                    snapshot.currentLapDescentM += -d
                    extEle = e
                    elevDir = -1
                }
            } else if elevDir == 1 {
                if e > extEle! {
                    let gain = e - extEle!
                    snapshot.ascentM += gain
                    snapshot.currentLapAscentM += gain
                    extEle = e
                } else if (extEle! - e) >= elevHysteresisM {
                    let drop = extEle! - e
                    snapshot.descentM += drop
                    snapshot.currentLapDescentM += drop
                    extEle = e
                    elevDir = -1
                }
            } else {
                if e < extEle! {
                    let drop = extEle! - e
                    snapshot.descentM += drop
                    snapshot.currentLapDescentM += drop
                    extEle = e
                } else if (e - extEle!) >= elevHysteresisM {
                    let gain = e - extEle!
                    snapshot.ascentM += gain
                    snapshot.currentLapAscentM += gain
                    extEle = e
                    elevDir = 1
                }
            }
        }

        // 8. 錨點防漂移＋3D 距離增量
        if let p = point, gpsGood {
            if let ap = anchorPoint {
                let rawDh = ap.distanceMeters(to: p)
                let rawDz = (smoothedAlt != nil && anchorAltM != nil) ? (smoothedAlt! - anchorAltM!) : 0.0
                if rawDh >= anchorMinHorizM || abs(rawDz) >= 1.5 {
                    dh = rawDh
                    dz = rawDz
                    d3d = sqrt(dh * dh + dz * dz)
                    anchorPoint = p
                    anchorAltM = smoothedAlt

                    snapshot.distance2dM += dh
                    snapshot.distance3dM += d3d
                    snapshot.currentLapDist2dM += dh
                    snapshot.currentLapDist3dM += d3d

                    if let a = smoothedAlt {
                        gradeHistory.append(GradePoint(timestampSec: nowSec, cum2dM: snapshot.distance2dM, altM: a))
                        gradeHistory.removeAll { snapshot.distance2dM - $0.cum2dM > 120.0 }
                    }
                    updateGrade(nowSec: nowSec)

                    let factor = Self.gapFactor(gradePercent: snapshot.gradePercent ?? 0.0)
                    eqFlat = dh * factor
                    snapshot.equivalentFlatDistanceM += eqFlat
                    snapshot.currentLapEqFlatDistM += eqFlat
                }
            } else {
                anchorPoint = p
                anchorAltM = smoothedAlt
                if let a = smoothedAlt {
                    gradeHistory.append(GradePoint(timestampSec: nowSec, cum2dM: snapshot.distance2dM, altM: a))
                }
            }
        }

        // 9. 更新滾動視窗（保留最多 max(paceWindow, rollingGapWindow) 秒）
        motionWindow.append(MotionSample(timestampSec: nowSec, dtSec: 1.0, d2dM: dh, d3dM: d3d, eqFlatDistM: eqFlat, dzM: dz))
        let maxWin = Double(max(settings.paceWindowSec, settings.rollingGapWindowSec) + 2)
        motionWindow.removeAll { nowSec - $0.timestampSec > maxWin }

        let inst3dSpeed = d3d
        speed3dEma = 0.7 * speed3dEma + 0.3 * inst3dSpeed

        // 10. 更新配速／GAP／EP／Eph
        recomputeDerivedMetrics(isPaused: false, gpsValid: gpsGood)

        // 11. 判斷是否儲存軌跡點
        var shouldSave = false
        var reason = "filtered_stationary"
        if let p = point, gpsGood {
            if let lastP = lastSavedTrackPoint {
                let dHoriz = lastP.distanceMeters(to: p)
                let dAlt = (smoothedAlt != nil && lastSavedTrackAltM != nil) ? abs(smoothedAlt! - lastSavedTrackAltM!) : 0.0
                if dHoriz >= 4.0 {
                    shouldSave = true; reason = "distance>=4m"
                } else if dAlt >= 3.0 {
                    shouldSave = true; reason = "altitude>=3m"
                } else if (nowSec - lastSavedTrackTimeSec) >= 10.0 {
                    shouldSave = true; reason = "timeout10s"
                }
            } else {
                shouldSave = true; reason = "first_point"
            }
            if shouldSave {
                lastSavedTrackPoint = p
                lastSavedTrackAltM = smoothedAlt
                lastSavedTrackTimeSec = nowSec
            }
        } else {
            reason = "gps_quality_low"
        }

        // 12. 檢查自動單圈（以 3D 距離為準）
        var triggeredLap: LapRecord?
        if settings.autoLapMeters > 0 && snapshot.currentLapDist3dM >= Double(settings.autoLapMeters) {
            triggeredLap = finishCurrentLap()
            if shouldSave == false && point != nil && gpsGood {
                shouldSave = true
                reason = "lap"
                lastSavedTrackPoint = point
                lastSavedTrackAltM = smoothedAlt
                lastSavedTrackTimeSec = nowSec
            }
        }

        return (nextState, shouldSave, reason, triggeredLap)
    }

    func finishCurrentLap() -> LapRecord {
        let ep = (snapshot.currentLapDist3dM / 1000.0) + (snapshot.currentLapAscentM / 100.0)
        let eph: Double? = snapshot.currentLapMovingSec > 0 ? ep / (Double(snapshot.currentLapMovingSec) / 3600.0) : nil
        let lap = LapRecord(
            lapNumber: snapshot.currentLapNumber,
            elapsedTimeSec: snapshot.currentLapElapsedSec,
            movingTimeSec: snapshot.currentLapMovingSec,
            distance2dM: snapshot.currentLapDist2dM,
            distance3dM: snapshot.currentLapDist3dM,
            equivalentFlatDistanceM: snapshot.currentLapEqFlatDistM,
            ascentM: snapshot.currentLapAscentM,
            descentM: snapshot.currentLapDescentM,
            pace3dAvgSecPerKm: paceFrom(timeSec: Double(snapshot.currentLapMovingSec), distM: snapshot.currentLapDist3dM),
            pace2dAvgSecPerKm: paceFrom(timeSec: Double(snapshot.currentLapMovingSec), distM: snapshot.currentLapDist2dM),
            gapAvgSecPerKm: paceFrom(timeSec: Double(snapshot.currentLapMovingSec), distM: snapshot.currentLapEqFlatDistM),
            ep: ep,
            eph: eph,
            avgHr: lapHrCount > 0 ? lapHrSum / lapHrCount : nil,
            avgCadence: lapCadCount > 0 ? lapCadSum / lapCadCount : nil
        )
        completedLaps.insert(lap, at: 0)

        snapshot.currentLapNumber += 1
        snapshot.currentLapElapsedSec = 0
        snapshot.currentLapMovingSec = 0
        snapshot.currentLapDist2dM = 0
        snapshot.currentLapDist3dM = 0
        snapshot.currentLapEqFlatDistM = 0
        snapshot.currentLapAscentM = 0
        snapshot.currentLapDescentM = 0
        snapshot.currentLapPace3dAvgSecPerKm = nil
        snapshot.currentLapPace2dAvgSecPerKm = nil
        snapshot.currentLapGapAvgSecPerKm = nil
        snapshot.currentLapEp = 0
        snapshot.currentLapEph = nil
        lapHrSum = 0; lapHrCount = 0
        lapCadSum = 0; lapCadCount = 0
        return lap
    }

    private func updateGrade(nowSec: Double) {
        guard let latest = gradeHistory.last else {
            snapshot.gradePercent = nil
            return
        }
        // 取最近約 50m 水平距離內的起點
        let targetCum = latest.cum2dM - 50.0
        guard let base = gradeHistory.last(where: { $0.cum2dM <= targetCum }) ?? gradeHistory.first else {
            return
        }
        let dh = latest.cum2dM - base.cum2dM
        if dh >= 10.0 {
            let g = max(-35.0, min(35.0, ((latest.altM - base.altM) / dh) * 100.0))
            lastValidGrade = g
            lastValidGradeTimeSec = nowSec
            snapshot.gradePercent = g
        } else if let prevG = lastValidGrade, (nowSec - lastValidGradeTimeSec) <= 30.0 {
            snapshot.gradePercent = prevG
        } else {
            snapshot.gradePercent = nil
        }
    }

    private func recentDisplacement(windowSec: Double, nowSec: Double) -> (Double, Double) {
        guard let first = recentAnchors.first(where: { nowSec - $0.timestampSec <= windowSec }),
              let last = recentAnchors.last else {
            return (0, 0)
        }
        let dh = first.point.distanceMeters(to: last.point)
        let dz = (first.altM != nil && last.altM != nil) ? abs(last.altM! - first.altM!) : 0
        return (dh, dz)
    }

    private func recomputeDerivedMetrics(isPaused: Bool, gpsValid: Bool) {
        snapshot.totalEp = (snapshot.distance3dM / 1000.0) + (snapshot.ascentM / 100.0)
        snapshot.totalEph = snapshot.movingTimeSec >= 60 ? snapshot.totalEp / (Double(snapshot.movingTimeSec) / 3600.0) : nil

        snapshot.currentLapEp = (snapshot.currentLapDist3dM / 1000.0) + (snapshot.currentLapAscentM / 100.0)
        snapshot.currentLapEph = snapshot.currentLapMovingSec >= 60 ? snapshot.currentLapEp / (Double(snapshot.currentLapMovingSec) / 3600.0) : nil

        snapshot.pace3dAverageSecPerKm = paceFrom(timeSec: Double(snapshot.movingTimeSec), distM: snapshot.distance3dM)
        snapshot.pace2dAverageSecPerKm = paceFrom(timeSec: Double(snapshot.movingTimeSec), distM: snapshot.distance2dM)
        snapshot.gapAverageSecPerKm = paceFrom(timeSec: Double(snapshot.movingTimeSec), distM: snapshot.equivalentFlatDistanceM)

        snapshot.currentLapPace3dAvgSecPerKm = paceFrom(timeSec: Double(snapshot.currentLapMovingSec), distM: snapshot.currentLapDist3dM)
        snapshot.currentLapPace2dAvgSecPerKm = paceFrom(timeSec: Double(snapshot.currentLapMovingSec), distM: snapshot.currentLapDist2dM)
        snapshot.currentLapGapAvgSecPerKm = paceFrom(timeSec: Double(snapshot.currentLapMovingSec), distM: snapshot.currentLapEqFlatDistM)

        if isPaused {
            snapshot.pace3dCurrentSecPerKm = nil
            snapshot.pace2dCurrentSecPerKm = nil
            snapshot.gapCurrentSecPerKm = nil
            snapshot.gapRollingSecPerKm = nil
            snapshot.speed2dMps = 0
            snapshot.speed3dMps = 0
            snapshot.verticalSpeedMps = 0
            snapshot.paceInvalidReason = "paused"
            return
        }

        if !gpsValid {
            snapshot.pace3dCurrentSecPerKm = nil
            snapshot.pace2dCurrentSecPerKm = nil
            snapshot.gapCurrentSecPerKm = nil
            snapshot.gapRollingSecPerKm = nil
            snapshot.paceInvalidReason = "gps_quality_low"
            return
        }

        // 目前 15 秒視窗
        let pSlice = Array(motionWindow.suffix(settings.paceWindowSec))
        let pTime = pSlice.reduce(0.0) { $0 + $1.dtSec }
        let pD2d = pSlice.reduce(0.0) { $0 + $1.d2dM }
        let pD3d = pSlice.reduce(0.0) { $0 + $1.d3dM }
        let pDz = pSlice.reduce(0.0) { $0 + $1.dzM }

        snapshot.speed2dMps = pTime > 0 ? pD2d / pTime : 0
        snapshot.speed3dMps = pTime > 0 ? pD3d / pTime : 0
        snapshot.verticalSpeedMps = pTime > 0 ? pDz / pTime : 0

        snapshot.pace3dCurrentSecPerKm = pD3d >= 3.0 ? paceFrom(timeSec: pTime, distM: pD3d) : nil
        snapshot.pace2dCurrentSecPerKm = pD2d >= 3.0 ? paceFrom(timeSec: pTime, distM: pD2d) : nil

        if let p2 = snapshot.pace2dCurrentSecPerKm, let g = snapshot.gradePercent {
            let factor = Self.gapFactor(gradePercent: g)
            let gap = p2 / factor
            snapshot.gapCurrentSecPerKm = (gap >= 120 && gap <= 2400) ? gap : nil
            snapshot.paceInvalidReason = ""
        } else {
            snapshot.gapCurrentSecPerKm = nil
            snapshot.paceInvalidReason = pD2d < 3.0 ? "insufficient_distance" : "grade_unavailable"
        }

        // 滾動 GAP 視窗（30/60/120 秒）
        let rSlice = Array(motionWindow.suffix(settings.rollingGapWindowSec))
        let rTime = rSlice.reduce(0.0) { $0 + $1.dtSec }
        let rEqFlat = rSlice.reduce(0.0) { $0 + $1.eqFlatDistM }
        snapshot.gapRollingSecPerKm = rEqFlat >= 8.0 ? paceFrom(timeSec: rTime, distM: rEqFlat) : nil
    }

    private func paceFrom(timeSec: Double, distM: Double) -> Double? {
        guard timeSec > 0, distM >= 2.0 else { return nil }
        let secPerKm = timeSec / (distM / 1000.0)
        if secPerKm < 120 || secPerKm > 3600 { return nil } // 2:00 ~ 60:00 /km 之外視為異常
        return secPerKm
    }

    static func formatPace(_ secPerKm: Double?) -> String {
        guard let s = secPerKm, s.isFinite, s >= 120, s <= 3600 else { return "--:--" }
        let total = Int(s.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    static func formatDuration(_ sec: Int) -> String {
        let s = max(0, sec)
        let h = s / 3600
        let m = (s % 3600) / 60
        let r = s % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, r)
        }
        return String(format: "%02d:%02d", m, r)
    }
}
