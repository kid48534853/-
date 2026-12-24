import Foundation

/**
 * 1:1 移植 Android 版 RoutePreviewAnalyzer：
 * - 3 點對稱平滑（0.25 / 0.5 / 0.25）
 * - 3.0m 峰谷極值遲滯（反轉路線後爬升與下降嚴格互換）
 * - EP = 3D 距離(km) + 總爬升(m) / 100
 */
enum ElevationAndEpEngine {
    static let elevHysteresisM: Double = 3.0
    static let minSegLengthKm: Double = 0.08
    static let minSegDeltaM: Double = 15.0

    static func analyze(
        routeName: String,
        rawPoints: [GeoPoint],
        ephTarget: Double = 6.0
    ) -> RoutePreviewAnalysis {
        guard rawPoints.count >= 2 else {
            return RoutePreviewAnalysis(
                routeName: routeName,
                distance3dKm: 0,
                distance2dKm: 0,
                ascentM: 0,
                descentM: 0,
                ep: 0,
                epPerKm: 0,
                estimatedMinutes: 0,
                estimatedEph: 0,
                startAltM: rawPoints.first?.ele,
                endAltM: rawPoints.last?.ele,
                minAltM: rawPoints.first?.ele,
                maxAltM: rawPoints.last?.ele,
                minAltIndex: -1,
                maxAltIndex: -1,
                hasMissingElevation: true,
                missingPointCount: rawPoints.count,
                samples: [],
                climbSegments: []
            )
        }

        let rawEles = rawPoints.map { $0.ele }
        let missingCount = rawEles.filter { $0 == nil }.count

        // 3 點對稱平滑
        var smoothed = [Double?](repeating: nil, count: rawPoints.count)
        for i in 0..<rawPoints.count {
            guard let cur = rawEles[i] else { continue }
            if i == 0 || i == rawPoints.count - 1 {
                smoothed[i] = cur
            } else if let prev = rawEles[i - 1], let next = rawEles[i + 1] {
                smoothed[i] = 0.25 * prev + 0.5 * cur + 0.25 * next
            } else {
                smoothed[i] = cur
            }
        }

        var cum2dM = 0.0
        var cum3dM = 0.0
        var cumAsc = 0.0
        var cumDesc = 0.0

        var refEle: Double?
        var extEle: Double?
        var dir = 0 // 0=未定, 1=爬升, -1=下降

        var minAlt: Double?
        var maxAlt: Double?
        var minIdx = -1
        var maxIdx = -1

        var c2d = [Double](repeating: 0, count: rawPoints.count)
        var c3d = [Double](repeating: 0, count: rawPoints.count)
        var cAsc = [Double](repeating: 0, count: rawPoints.count)
        var cDesc = [Double](repeating: 0, count: rawPoints.count)
        var grades = [Double](repeating: 0, count: rawPoints.count)

        for i in 0..<rawPoints.count {
            let ele = smoothed[i]
            if i > 0 {
                let dh = rawPoints[i - 1].distanceMeters(to: rawPoints[i])
                let dz: Double
                if let e0 = smoothed[i - 1], let e1 = ele {
                    dz = e1 - e0
                } else {
                    dz = 0.0
                }
                cum2dM += dh
                cum3dM += sqrt(dh * dh + dz * dz)
                if dh >= 2.0, smoothed[i - 1] != nil, ele != nil {
                    grades[i] = max(-60.0, min(60.0, (dz / dh) * 100.0))
                } else {
                    grades[i] = grades[i - 1]
                }
            }

            if let e = ele {
                if minAlt == nil || e < minAlt! { minAlt = e; minIdx = i }
                if maxAlt == nil || e > maxAlt! { maxAlt = e; maxIdx = i }

                if refEle == nil || extEle == nil {
                    refEle = e
                    extEle = e
                    dir = 0
                } else if dir == 0 {
                    let delta = e - refEle!
                    if delta >= elevHysteresisM {
                        cumAsc += delta
                        extEle = e
                        dir = 1
                    } else if delta <= -elevHysteresisM {
                        cumDesc += -delta
                        extEle = e
                        dir = -1
                    }
                } else if dir == 1 {
                    if e > extEle! {
                        cumAsc += e - extEle!
                        extEle = e
                    } else if (extEle! - e) >= elevHysteresisM {
                        cumDesc += extEle! - e
                        extEle = e
                        dir = -1
                    }
                } else {
                    if e < extEle! {
                        cumDesc += extEle! - e
                        extEle = e
                    } else if (e - extEle!) >= elevHysteresisM {
                        cumAsc += e - extEle!
                        extEle = e
                        dir = 1
                    }
                }
            }

            c2d[i] = cum2dM / 1000.0
            c3d[i] = cum3dM / 1000.0
            cAsc[i] = cumAsc
            cDesc[i] = cumDesc
        }

        let total2dKm = cum2dM / 1000.0
        let total3dKm = cum3dM / 1000.0
        let samples: [PreviewProfilePoint] = (0..<rawPoints.count).map { i in
            PreviewProfilePoint(
                id: i,
                cumDist3dKm: c3d[i],
                cumDist2dKm: c2d[i],
                lat: rawPoints[i].lat,
                lon: rawPoints[i].lon,
                elevationM: smoothed[i],
                gradePercent: grades[i],
                cumAscentM: cAsc[i],
                cumDescentM: cDesc[i],
                remainingDist3dKm: max(0.0, total3dKm - c3d[i]),
                remainingAscentM: max(0.0, cumAsc - cAsc[i]),
                remainingDescentM: max(0.0, cumDesc - cDesc[i])
            )
        }

        let ep = total3dKm + (cumAsc / 100.0)
        let epPerKm = total3dKm > 0.01 ? ep / total3dKm : 0.0
        let estHours = (ephTarget > 0.1 && ep > 0.0) ? ep / ephTarget : 0.0
        let estMin = Int(estHours * 60.0)
        let estEph = estHours > 0.0 ? ep / estHours : 0.0

        return RoutePreviewAnalysis(
            routeName: routeName,
            distance3dKm: total3dKm,
            distance2dKm: total2dKm,
            ascentM: cumAsc,
            descentM: cumDesc,
            ep: ep,
            epPerKm: epPerKm,
            estimatedMinutes: estMin,
            estimatedEph: estEph,
            startAltM: smoothed.first(where: { $0 != nil }) ?? nil,
            endAltM: smoothed.last(where: { $0 != nil }) ?? nil,
            minAltM: minAlt,
            maxAltM: maxAlt,
            minAltIndex: minIdx,
            maxAltIndex: maxIdx,
            hasMissingElevation: missingCount > 0,
            missingPointCount: missingCount,
            samples: samples,
            climbSegments: extractClimbSegments(samples)
        )
    }

    private static func extractClimbSegments(_ samples: [PreviewProfilePoint]) -> [ClimbSegment] {
        guard samples.count >= 3 else { return [] }
        var rawRuns: [(Int, Int, Bool)] = []
        var runStart = 0
        var runClimb: Bool?

        for i in 1..<samples.count {
            guard let e0 = samples[i - 1].elevationM, let e1 = samples[i].elevationM else { continue }
            let dz = e1 - e0
            if abs(dz) < 0.15 { continue }
            let isClimb = dz > 0
            if let rc = runClimb {
                if rc != isClimb {
                    rawRuns.append((runStart, i - 1, rc))
                    runStart = i - 1
                    runClimb = isClimb
                }
            } else {
                runClimb = isClimb
                runStart = i - 1
            }
        }
        if let rc = runClimb {
            rawRuns.append((runStart, samples.count - 1, rc))
        }

        var merged: [(Int, Int, Bool)] = []
        for run in rawRuns {
            let s = samples[run.0]
            let e = samples[run.1]
            let lenKm = e.cumDist3dKm - s.cumDist3dKm
            let dEle = abs((e.elevationM ?? 0) - (s.elevationM ?? 0))
            if lenKm < minSegLengthKm || dEle < minSegDeltaM { continue }
            if let last = merged.last, last.2 == run.2 {
                merged[merged.count - 1] = (last.0, run.1, last.2)
            } else {
                merged.append(run)
            }
        }

        return merged.enumerated().compactMap { idx, item in
            let s = samples[item.0]
            let e = samples[item.1]
            guard let se = s.elevationM, let ee = e.elevationM else { return nil }
            let lenKm = max(0.001, e.cumDist3dKm - s.cumDist3dKm)
            let len2dM = max(1.0, (e.cumDist2dKm - s.cumDist2dKm) * 1000.0)
            let delta = ee - se
            let avgG = (delta / len2dM) * 100.0
            var maxG = avgG
            for k in item.0...item.1 {
                let g = samples[k].gradePercent
                if item.2 && g > maxG { maxG = g }
                if !item.2 && g < maxG { maxG = g }
            }
            let absDelta = abs(delta)
            let epPart = lenKm + (item.2 ? absDelta / 100.0 : 0.0)
            return ClimbSegment(
                id: idx,
                isClimb: item.2,
                startDistKm: s.cumDist3dKm,
                endDistKm: e.cumDist3dKm,
                lengthKm: lenKm,
                elevationDeltaM: absDelta,
                startAltM: se,
                endAltM: ee,
                avgGradePct: avgG,
                maxGradePct: maxG,
                epContribution: epPart,
                startSampleIndex: item.0,
                endSampleIndex: item.1
            )
        }
    }
}
