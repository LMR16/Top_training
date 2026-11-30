import Foundation
import CoreVideo
import CoreImage
import CoreML

/// Mantém um buffer circular dos últimos 3 frames consecutivos redimensionados para 512×288
/// e empilha em um tensor CoreML `MLMultiArray` (1, 9, 288, 512) para o modelo WASB.
final class FrameRingBuffer {
    let width: Int
    let height: Int
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private var framesRGB: [[Float]] = []

    init(width: Int = 512, height: Int = 288) {
        self.width = width
        self.height = height
    }

    func reset() {
        framesRGB.removeAll()
    }

    /// Adiciona o frame atual e retorna o tensor 9-canais (3 frames RGB) quando o buffer estiver cheio.
    func pushAndBuildTensor(pixelBuffer: CVPixelBuffer) -> MLMultiArray? {
        guard let rgb = extractNormalizedRGB(from: pixelBuffer) else { return nil }
        framesRGB.append(rgb)
        if framesRGB.count > 3 { framesRGB.removeFirst() }
        guard framesRGB.count == 3 else { return nil }

        guard let tensor = try? MLMultiArray(shape: [1, 9, NSNumber(value: height), NSNumber(value: width)], dataType: .float32) else {
            return nil
        }

        let planeSize = width * height
        let dstPtr = tensor.dataPointer.bindMemory(to: Float.self, capacity: 9 * planeSize)
        for f in 0..<3 {
            framesRGB[f].withUnsafeBufferPointer { src in
                dstPtr.advanced(by: f * 3 * planeSize).update(from: src.baseAddress!, count: 3 * planeSize)
            }
        }
        return tensor
    }

    private func extractNormalizedRGB(from pixelBuffer: CVPixelBuffer) -> [Float]? {
        let ciImg = CIImage(cvPixelBuffer: pixelBuffer)
        let sx = CGFloat(width) / ciImg.extent.width
        let sy = CGFloat(height) / ciImg.extent.height
        let scaled = ciImg.transformed(by: CGAffineTransform(scaleX: sx, y: sy))

        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        ciContext.render(
            scaled,
            toBitmap: &rgba,
            rowBytes: width * 4,
            bounds: CGRect(x: 0, y: 0, width: width, height: height),
            format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )

        let planeSize = width * height
        var planar = [Float](repeating: 0, count: 3 * planeSize)
        let inv255: Float = 1.0 / 255.0
        for i in 0..<planeSize {
            let base = i * 4
            planar[i] = Float(rgba[base]) * inv255
            planar[planeSize + i] = Float(rgba[base + 1]) * inv255
            planar[2 * planeSize + i] = Float(rgba[base + 2]) * inv255
        }
        return planar
    }
}
