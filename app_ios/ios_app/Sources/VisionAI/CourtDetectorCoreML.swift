import Foundation
import CoreML
import CoreVideo
import CoreImage
import CoreGraphics
import ImageIO
import simd

/// Wrapper CoreML seguro (FP16/FP32) para `CourtKeypoints.mlpackage` (TennisCourtDetector — 14 pontos).
/// Usa as mesmas 12 combinações oficiais do `CourtReference` (homografia global sobre todos os 14 keypoints)
/// validadas em Python, carregando sob demanda e liberando da RAM após calibrar (ideal p/ iPhone SE 2).
final class CourtDetectorCoreML {
    private let width = 640
    private let height = 360
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    // Coordenadas de referência oficiais dos 14 pontos-chave do TennisCourtDetector
    private let refKeypoints: [CGPoint] = [
        CGPoint(x: 286, y: 561),   // 0: Duplas Fundo Distante Esq
        CGPoint(x: 1379, y: 561),  // 1: Duplas Fundo Distante Dir
        CGPoint(x: 286, y: 2935),  // 2: Duplas Fundo Próximo Esq
        CGPoint(x: 1379, y: 2935), // 3: Duplas Fundo Próximo Dir
        CGPoint(x: 423, y: 561),   // 4: Simples Fundo Distante Esq
        CGPoint(x: 423, y: 2935),  // 5: Simples Fundo Próximo Esq
        CGPoint(x: 1242, y: 561),  // 6: Simples Fundo Distante Dir
        CGPoint(x: 1242, y: 2935), // 7: Simples Fundo Próximo Dir
        CGPoint(x: 423, y: 1110),  // 8: Saque Distante Esq
        CGPoint(x: 1242, y: 1110), // 9: Saque Distante Dir
        CGPoint(x: 423, y: 2386),  // 10: Saque Próximo Esq
        CGPoint(x: 1242, y: 2386), // 11: Saque Próximo Dir
        CGPoint(x: 832, y: 1110),  // 12: T Saque Distante
        CGPoint(x: 832, y: 2386)   // 13: T Saque Próximo
    ]

    // As 12 combinações oficiais de 4 pontos para encontrar a melhor homografia global
    private let courtConfigs: [[Int]] = [
        [0, 1, 2, 3],
        [4, 6, 5, 7],
        [4, 1, 5, 3],
        [0, 6, 2, 7],
        [8, 9, 10, 11],
        [8, 9, 5, 7],
        [4, 6, 10, 11],
        [6, 1, 7, 3],
        [0, 4, 2, 5],
        [8, 12, 10, 13],
        [12, 9, 13, 11],
        [10, 11, 5, 7]
    ]

    /// Detecta os 14 keypoints e projeta os 4 cantos normalizados (0..1) da meia-quadra próxima:
    /// [Fundo Esquerdo, Fundo Direito, Rede Direita, Rede Esquerda].
    func detectHalfCourtCorners(
        in pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation = .up
    ) -> (corners: [CGPoint], detectedCount: Int)? {
        guard let model = CoreMLArrayReader.loadBundledModel(named: "CourtKeypoints", computeUnits: .all),
              let tensor = buildInputTensor(pixelBuffer: pixelBuffer, orientation: orientation),
              let provider = try? MLDictionaryFeatureProvider(dictionary: ["court_frame": MLFeatureValue(multiArray: tensor)]),
              let out = try? model.prediction(from: provider),
              let heatmaps = out.featureValue(for: "keypoints_heatmap")?.multiArrayValue else {
            return nil
        }

        var detected: [CGPoint?] = Array(repeating: nil, count: 14)
        var count = 0
        for k in 0..<14 {
            if let pk = CoreMLArrayReader.extractSubpixelPeak(
                from: heatmaps,
                channel: k,
                height: height,
                width: width,
                threshold: 0.35
            ) {
                detected[k] = CGPoint(x: pk.x, y: pk.y)
                count += 1
            }
        }

        guard count >= 4 else { return nil }

        // Escolhe entre as 12 combinações a homografia global (ref -> imagem 0..1) com menor erro médio
        var bestH: simd_double3x3? = nil
        var bestMeanErr = Double.greatestFiniteMagnitude

        for inds in courtConfigs {
            guard let p0 = detected[inds[0]], let p1 = detected[inds[1]],
                  let p2 = detected[inds[2]], let p3 = detected[inds[3]] else {
                continue
            }
            let srcRef = inds.map { refKeypoints[$0] }
            let dstImg = [p0, p1, p2, p3]
            guard let H = solveHomography4(src: srcRef, dst: dstImg) else { continue }

            var errs: [Double] = []
            for i in 0..<12 where !inds.contains(i) {
                if let obs = detected[i] {
                    let proj = project(refKeypoints[i], with: H)
                    errs.append(hypot(Double(obs.x - proj.x), Double(obs.y - proj.y)))
                }
            }
            if !errs.isEmpty {
                let meanErr = errs.reduce(0, +) / Double(errs.count)
                if meanErr < bestMeanErr {
                    bestMeanErr = meanErr
                    bestH = H
                }
            } else if bestH == nil {
                bestH = H
            }
        }

        guard let H = bestH else { return nil }

        // Projeta os 4 cantos oficiais da meia-quadra próxima de simples até a linha da rede (y = 1748 no CourtReference)
        let nearHalfRef = [
            CGPoint(x: 423, y: 2935),  // Fundo Esquerdo
            CGPoint(x: 1242, y: 2935), // Fundo Direito
            CGPoint(x: 1242, y: 1748), // Rede Direita
            CGPoint(x: 423, y: 1748)   // Rede Esquerda
        ]
        let corners = nearHalfRef.map { p -> CGPoint in
            let q = project(p, with: H)
            return CGPoint(
                x: min(max(q.x, 0.01), 0.99),
                y: min(max(q.y, 0.01), 0.99)
            )
        }
        return (corners, count)
    }

    private func project(_ pt: CGPoint, with H: simd_double3x3) -> CGPoint {
        let r = H * simd_double3(Double(pt.x), Double(pt.y), 1.0)
        guard abs(r.z) > 1e-9 else { return .zero }
        return CGPoint(x: r.x / r.z, y: r.y / r.z)
    }

    private func solveHomography4(src: [CGPoint], dst: [CGPoint]) -> simd_double3x3? {
        var A = Array(repeating: Array(repeating: 0.0, count: 9), count: 8)
        for i in 0..<4 {
            let u = Double(src[i].x), v = Double(src[i].y)
            let x = Double(dst[i].x), y = Double(dst[i].y)
            A[2 * i]     = [u, v, 1, 0, 0, 0, -u * x, -v * x, x]
            A[2 * i + 1] = [0, 0, 0, u, v, 1, -u * y, -v * y, y]
        }
        for col in 0..<8 {
            var pivot = col
            for row in (col + 1)..<8 where abs(A[row][col]) > abs(A[pivot][col]) { pivot = row }
            guard abs(A[pivot][col]) > 1e-12 else { return nil }
            if pivot != col { A.swapAt(col, pivot) }
            let div = A[col][col]
            for c in col..<9 { A[col][c] /= div }
            for row in 0..<8 where row != col {
                let factor = A[row][col]
                for c in col..<9 { A[row][c] -= factor * A[col][c] }
            }
        }
        let h = (0..<8).map { A[$0][8] }
        return simd_double3x3(
            simd_double3(h[0], h[3], h[6]),
            simd_double3(h[1], h[4], h[7]),
            simd_double3(h[2], h[5], 1.0)
        )
    }

    private func buildInputTensor(pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) -> MLMultiArray? {
        var ciImg = CIImage(cvPixelBuffer: pixelBuffer)
        if orientation != .up {
            ciImg = ciImg.oriented(orientation)
        }
        let ext = ciImg.extent
        guard ext.width > 0 && ext.height > 0 else { return nil }
        let translated = ciImg.transformed(by: CGAffineTransform(translationX: -ext.origin.x, y: -ext.origin.y))
        let scaled = translated.transformed(by: CGAffineTransform(
            scaleX: CGFloat(width) / ext.width,
            y: CGFloat(height) / ext.height
        ))
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        ciContext.render(
            scaled,
            toBitmap: &rgba,
            rowBytes: width * 4,
            bounds: CGRect(x: 0, y: 0, width: width, height: height),
            format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        guard let tensor = try? MLMultiArray(shape: [1, 3, NSNumber(value: height), NSNumber(value: width)], dataType: .float32) else {
            return nil
        }
        let planeSize = width * height
        let strides = tensor.strides.map { $0.intValue }
        let cStride = strides.count == 4 ? strides[1] : planeSize
        let yStride = strides.count == 4 ? strides[2] : width
        let dst = tensor.dataPointer.assumingMemoryBound(to: Float.self)
        let inv: Float = 1.0 / 255.0

        for y in 0..<height {
            let dstRow = y * yStride
            let srcRow = y * width
            for x in 0..<width {
                let b = (srcRow + x) * 4
                let off = dstRow + x
                dst[off] = Float(rgba[b]) * inv
                dst[cStride + off] = Float(rgba[b + 1]) * inv
                dst[2 * cStride + off] = Float(rgba[b + 2]) * inv
            }
        }
        return tensor
    }
}
