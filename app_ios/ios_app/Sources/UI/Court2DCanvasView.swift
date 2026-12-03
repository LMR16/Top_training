import SwiftUI

/// Quadra 2D Vertical Interativa em SwiftUI Canvas:
/// - Modo Seleção (Tela de Preparação): toque em qualquer zona para defini-la como Zona-Foco.
/// - Modo Mapa de Calor (Tela de Treino & Resumo): colore cada zona por densidade de Acertos/Erros e plota os quiques numerados.
struct Court2DCanvasView: View {
    let level: DifficultyLevel
    let targetZone: Int
    var events: [BounceEvent] = []
    var zoneStats: [ZoneStat] = []
    var onSelectZone: ((Int) -> Void)? = nil

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let padX: CGFloat = 12
            let padY: CGFloat = 12
            let courtRect = CGRect(x: padX, y: padY, width: w - padX * 2, height: h - padY * 2)
            let W = HomographyEngine.courtWidthMeters
            let L = HomographyEngine.courtLengthMeters
            let S = HomographyEngine.serviceLineYMeters
            let zones = GameEngine.zones(for: level)
            let statsById = Dictionary(uniqueKeysWithValues: zoneStats.map { ($0.id, $0) })

            Canvas { ctx, size in
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(StealthTheme.courtOuter))
                ctx.fill(Path(courtRect), with: .color(StealthTheme.courtInner))

                func toCanvas(_ xm: Double, _ ym: Double) -> CGPoint {
                    let cx = courtRect.minX + CGFloat(xm / W) * courtRect.width
                    let cy = courtRect.minY + CGFloat((L - ym) / L) * courtRect.height
                    return CGPoint(x: cx, y: cy)
                }

                for z in zones {
                    let topLeft = toCanvas(z.x1, z.y2)
                    let botRight = toCanvas(z.x2, z.y1)
                    let zRect = CGRect(
                        x: topLeft.x,
                        y: topLeft.y,
                        width: botRight.x - topLeft.x,
                        height: botRight.y - topLeft.y
                    )

                    let isTarget = z.id == targetZone
                    let stat = statsById[z.id]

                    if let stat, stat.total > 0 {
                        if stat.hits > 0 {
                            let alpha = min(0.50, 0.20 + Double(stat.hits) * 0.08)
                            ctx.fill(Path(zRect), with: .color(StealthTheme.emerald.opacity(alpha)))
                        } else {
                            let alpha = min(0.45, 0.16 + Double(stat.misses) * 0.08)
                            ctx.fill(Path(zRect), with: .color(StealthTheme.danger.opacity(alpha)))
                        }
                    } else if isTarget {
                        ctx.fill(Path(zRect), with: .color(StealthTheme.emerald.opacity(0.24)))
                    }

                    ctx.stroke(
                        Path(zRect),
                        with: .color(isTarget ? StealthTheme.emerald : Color.white.opacity(0.16)),
                        style: StrokeStyle(lineWidth: isTarget ? 2 : 1, dash: [4, 4])
                    )

                    let label = Text(z.name)
                        .font(.system(size: 9.5, weight: isTarget ? .bold : .medium))
                        .foregroundColor(isTarget ? .white : .white.opacity(0.6))
                    ctx.draw(label, at: CGPoint(x: zRect.midX, y: zRect.midY - (stat != nil ? 6 : 0)))

                    if let stat, stat.total > 0 {
                        let countTxt = Text("✓\(stat.hits)  ✗\(stat.misses)")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundColor(stat.hits > 0 ? StealthTheme.emerald : StealthTheme.danger)
                        ctx.draw(countTxt, at: CGPoint(x: zRect.midX, y: zRect.midY + 9))
                    }
                }

                ctx.stroke(Path(courtRect), with: .color(.white.opacity(0.8)), lineWidth: 1.8)

                var netPath = Path()
                netPath.move(to: CGPoint(x: courtRect.minX - 5, y: courtRect.minY))
                netPath.addLine(to: CGPoint(x: courtRect.maxX + 5, y: courtRect.minY))
                ctx.stroke(netPath, with: .color(StealthTheme.emerald), lineWidth: 3.5)

                let srvLeft = toCanvas(0, S)
                let srvRight = toCanvas(W, S)
                let srvMid = toCanvas(W / 2, S)
                var lines = Path()
                lines.move(to: srvLeft)
                lines.addLine(to: srvRight)
                lines.move(to: CGPoint(x: srvMid.x, y: courtRect.minY))
                lines.addLine(to: srvMid)
                ctx.stroke(lines, with: .color(.white.opacity(0.55)), lineWidth: 1.4)

                for (idx, ev) in events.enumerated() {
                    let pt = toCanvas(ev.xMeters, ev.yMeters)
                    let color = ev.isHit ? StealthTheme.emerald : StealthTheme.danger
                    if idx == events.count - 1 {
                        let glow = CGRect(x: pt.x - 11, y: pt.y - 11, width: 22, height: 22)
                        ctx.fill(Path(ellipseIn: glow), with: .color(color.opacity(0.32)))
                    }
                    let dot = CGRect(x: pt.x - 7, y: pt.y - 7, width: 14, height: 14)
                    ctx.fill(Path(ellipseIn: dot), with: .color(color))
                    ctx.stroke(Path(ellipseIn: dot), with: .color(StealthTheme.obsidian), lineWidth: 1.4)
                    ctx.draw(
                        Text("\(ev.shotNumber)").font(.system(size: 8, weight: .bold)).foregroundColor(.black),
                        at: pt
                    )
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onEnded { value in
                        guard let onSelectZone else { return }
                        let loc = value.location
                        let xm = Double((loc.x - courtRect.minX) / courtRect.width) * W
                        let ym = L - Double((loc.y - courtRect.minY) / courtRect.height) * L
                        if let z = zones.first(where: { xm >= $0.x1 && xm <= $0.x2 && ym >= $0.y1 && ym <= $0.y2 }) {
                            onSelectZone(z.id)
                        }
                    }
            )
        }
    }
}
