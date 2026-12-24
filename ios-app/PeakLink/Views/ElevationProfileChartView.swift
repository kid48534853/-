import SwiftUI

struct ElevationProfileChartView: View {
    let analysis: RoutePreviewAnalysis
    @State private var selectedIndex: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Canvas { context, size in
                let rect = CGRect(origin: .zero, size: size)
                context.fill(Path(rect), with: .color(PeakLinkTheme.bgPrimary))

                let pts = analysis.samples
                let valid = pts.compactMap { $0.elevationM }
                guard pts.count >= 2, valid.count >= 2 else { return }

                let padL: CGFloat = 12
                let padR: CGFloat = 12
                let padT: CGFloat = 22
                let padB: CGFloat = 18
                let plotW = max(10, size.width - padL - padR)
                let plotH = max(10, size.height - padT - padB)
                let baseY = padT + plotH

                let maxDist = max(0.01, analysis.distance3dKm)
                let minEle = analysis.minAltM ?? valid.min() ?? 0
                let maxEle = analysis.maxAltM ?? valid.max() ?? 100
                let span = max(20.0, maxEle - minEle)

                let step = pts.count > 260 ? pts.count / 260 : 1
                var prev = 0
                var i = step
                while i < pts.count {
                    let p0 = pts[prev]
                    let p1 = pts[i]
                    if let e0 = p0.elevationM, let e1 = p1.elevationM {
                        let x0 = padL + CGFloat(p0.cumDist3dKm / maxDist) * plotW
                        let y0 = baseY - CGFloat((e0 - minEle) / span) * plotH
                        let x1 = padL + CGFloat(p1.cumDist3dKm / maxDist) * plotW
                        let y1 = baseY - CGFloat((e1 - minEle) / span) * plotH

                        let col = gradeColor(p1.gradePercent)
                        var fillPath = Path()
                        fillPath.move(to: CGPoint(x: x0, y: baseY))
                        fillPath.addLine(to: CGPoint(x: x0, y: y0))
                        fillPath.addLine(to: CGPoint(x: x1, y: y1))
                        fillPath.addLine(to: CGPoint(x: x1, y: baseY))
                        fillPath.closeSubpath()
                        context.fill(fillPath, with: .color(col.opacity(0.28)))

                        var linePath = Path()
                        linePath.move(to: CGPoint(x: x0, y: y0))
                        linePath.addLine(to: CGPoint(x: x1, y: y1))
                        context.stroke(linePath, with: .color(col), lineWidth: 2.2)
                    }
                    prev = i
                    i = (i == pts.count - 1) ? pts.count : min(pts.count - 1, i + step)
                }

                if let sel = selectedIndex, sel < pts.count {
                    let sp = pts[sel]
                    let sx = padL + CGFloat(sp.cumDist3dKm / maxDist) * plotW
                    var cursor = Path()
                    cursor.move(to: CGPoint(x: sx, y: padT))
                    cursor.addLine(to: CGPoint(x: sx, y: baseY))
                    context.stroke(cursor, with: .color(PeakLinkTheme.accentOrange), lineWidth: 1.5)
                    if let se = sp.elevationM {
                        let sy = baseY - CGFloat((se - minEle) / span) * plotH
                        context.fill(Path(ellipseIn: CGRect(x: sx - 4, y: sy - 4, width: 8, height: 8)), with: .color(PeakLinkTheme.accentOrange))
                    }
                }
            }
            .frame(height: 175)
            .cornerRadius(10)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let pts = analysis.samples
                        guard pts.count >= 2 else { return }
                        let frac = max(0, min(1, value.location.x / max(1, 320)))
                        selectedIndex = min(pts.count - 1, max(0, Int(Double(frac) * Double(pts.count - 1))))
                    }
            )

            if let idx = selectedIndex, idx < analysis.samples.count {
                let p = analysis.samples[idx]
                Text(String(
                    format: "%.2f km · 海拔 %@ · 坡度 %+.1f%% · 剩餘 %.2f km ↑%.0fm",
                    p.cumDist3dKm,
                    p.elevationM.map { String(format: "%.0fm", $0) } ?? "--",
                    p.gradePercent,
                    p.remainingDist3dKm,
                    p.remainingAscentM
                ))
                .font(.caption2)
                .foregroundColor(PeakLinkTheme.accentOrange)
            } else {
                Text(String(format: "↑ %.0f 公尺  ↓ %.0f 公尺（手指拖曳可檢視各點坡度與海拔）", analysis.ascentM, analysis.descentM))
                    .font(.caption2)
                    .foregroundColor(PeakLinkTheme.textSecondary)
            }
        }
    }

    private func gradeColor(_ g: Double) -> Color {
        if g >= 10 { return Color(hex: 0xF97316) }
        if g >= 2 { return PeakLinkTheme.accentGreen }
        if g <= -10 { return PeakLinkTheme.accentPurple }
        if g <= -2 { return Color(hex: 0x6366F1) }
        return PeakLinkTheme.accentBlue
    }
}
