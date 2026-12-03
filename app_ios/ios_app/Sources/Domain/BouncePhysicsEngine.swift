import Foundation
import CoreGraphics

/// Motor Cinemático de Detecção de Quiques e Filtro Físico Anti-Rebatida.
/// Portado diretamente do `trackers/ball_tracker.py` validado no Top Training:
///   - Opera sobre coordenadas normalizadas (0..1), independentes da resolução da câmera.
///   - Detecta tanto quiques verticais clássicos quanto quiques em perspectiva (bola vindo para a câmera).
///   - Descarta rebatidas de raquete usando a lei de restituição física (e < 1) e inversão horizontal Δx.
final class BouncePhysicsEngine {
    private var buffer: [BallObservation] = []
    private let maxBufferSize = 45
    private var lastBounceFrame = -999
    private let cooldownFrames = 12

    // Limiares equivalentes aos validados em 1080p convertidos para escala normalizada (0..1)
    private let minDropNorm: Double = 0.0055     // ~6 px em 1080p
    private let minRiseNorm: Double = 0.0046     // ~5 px em 1080p
    private let perspectiveDropNorm: Double = 0.025 // ~28 px em 1080p
    private let maxStepJumpNorm: Double = 0.20   // ~220 px (descarta troca de bola/corte)

    func reset() {
        buffer.removeAll()
        lastBounceFrame = -999
    }

    /// Recebe uma nova observação da bola e verifica se o frame `buffer.count - 5`
    /// foi um quique real no solo (latência de apenas 4 frames = ~130ms a 30 FPS).
    func appendAndDetectBounce(_ obs: BallObservation) -> BallObservation? {
        buffer.append(obs)
        if buffer.count > maxBufferSize {
            buffer.removeFirst()
        }

        // Precisamos de 4 frames antes e 4 frames depois do candidato `i`
        guard buffer.count >= 9 else { return nil }
        let i = buffer.count - 5
        let candidate = buffer[i]

        if (candidate.frameIndex - lastBounceFrame) < cooldownFrames {
            return nil
        }

        // 1. Verifica continuidade temporal e espacial (descarta saltos de corte ou nova bola)
        for k in (i - 3)..<(i + 4) {
            let p1 = buffer[k].point
            let p2 = buffer[k + 1].point
            if hypot(Double(p2.x - p1.x), Double(p2.y - p1.y)) > maxStepJumpNorm {
                return nil
            }
            if (buffer[k + 1].frameIndex - buffer[k].frameIndex) > 5 {
                return nil
            }
        }

        let currY = Double(candidate.point.y)
        let currX = Double(candidate.point.x)
        let prev3Y = Double(buffer[i - 3].point.y)
        let prev1Y = Double(buffer[i - 1].point.y)
        let next1Y = Double(buffer[i + 1].point.y)
        let next2Y = Double(buffer[i + 2].point.y)
        let next3Y = Double(buffer[i + 3].point.y)

        let drop3 = currY - prev3Y
        guard drop3 >= minDropNorm, currY >= prev1Y else { return nil }

        let minAfter = min(next1Y, next2Y, next3Y)
        let rise3 = currY - minAfter

        let winMaxY = ((i - 3)...(i + 3)).map { Double(buffer[$0].point.y) }.max() ?? currY
        let isClassicBounce = (currY >= winMaxY - 0.0005) && (rise3 >= minRiseNorm)

        let dyAfter1 = next1Y - currY
        let dyAfter2 = next2Y - next1Y
        let isPerspectiveBounce =
            drop3 >= perspectiveDropNorm &&
            currY >= prev1Y &&
            currY >= next1Y &&
            rise3 >= 0.0005 &&
            dyAfter1 <= 0.0 &&
            dyAfter2 <= 0.0014

        guard isClassicBounce || isPerspectiveBounce else { return nil }

        // --- FILTRO FÍSICO ANTI-REBATIDA (DESCARTE DE GOLPES DE RAQUETE) ---
        let drop4 = currY - Double(buffer[i - 4].point.y)
        let rise4 = currY - Double(buffer[i + 4].point.y)
        let dxBefore = currX - Double(buffer[i - 3].point.x)
        let dxAfter = Double(buffer[i + 3].point.x) - currX

        // 1) Super-aceleração pós-impacto: raquete injeta velocidade muito superior à queda livre
        if rise4 > 0.088 && rise4 > 1.32 * max(drop4, 0.0074) {
            return nil
        }

        // 2) Inversão brusca do sentido horizontal Δx combinada com disparo para a outra quadra
        if abs(dxBefore) >= 0.0063 && abs(dxAfter) >= 0.0052 && (dxBefore * dxAfter < 0) && rise3 >= 0.042 {
            return nil
        }

        lastBounceFrame = candidate.frameIndex
        return candidate
    }
}
