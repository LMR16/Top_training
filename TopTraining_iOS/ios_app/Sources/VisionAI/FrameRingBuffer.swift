import Foundation
import CoreVideo
import CoreImage
import CoreML
import ImageIO

/// Mantém um buffer circular dos últimos 3 frames consecutivos redimensionados para 512×288
/// e empilha em um tensor CoreML `MLMultiArray` (1, 9, 288, 512) reutilizando buffers de memória
/// (zero vazamento de RAM no iPhone SE 2).
final class FrameRingBuffer {
    let width: Int
    let height: Int
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private var framesRGB: [[Float]] = []
    private var rgbaScratch: [UInt8]
    private var reusableTensor: MLMultiArray?

    init(width: Int = 512, height: Int = 288) {
        self.width = width
        self.height = height
        self.rgbaScratch = [UInt8](repeating: 0, count: width * height * 4)
        self.reusableTensor = try? MLMultiArray(
            shape: [1, 9, NSNumber(value: height), NSNumber(value: width)],
            dataType: .float32
        )
    }

    func reset() {
        framesRGB.removeAll(keepingCapacity: true)
    }

    func pushAndBuildTensor(pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation = .up) -> MLMultiArray? {
        guard let rgb = extractNormalizedRGB(from: pixelBuffer, orientation: orientation) else { return nil }
        framesRGB.append(rgb)
        if framesRGB.count > 3 { framesRGB.removeFirst() }
        guard framesRGB.count == 3 else { return nil }

        guard let tensor = reusableTensor ?? (try? MLMultiArray(
            shape: [1, 9, NSNumber(value: height), NSNumber(value: width)],
            dataType: .float32
        )) else { return nil }
        reusableTensor = tensor

        let planeSize = width * height
        let strides = tensor.strides.map { $0.intValue }
        let cStride = strides.count == 4 ? strides[1] : planeSize
        let yStride = strides.count == 4 ? strides[2] : width
        let dstPtr = tensor.dataPointer.assumingMemoryBound(to: Float.self)

        if cStride == planeSize && yStride == width {
            for f in 0..<3 {
                framesRGB[f].withUnsafeBufferPointer { src in
                    dstPtr.advanced(by: f * 3 * planeSize).update(from: src.baseAddress!, count: 3 * planeSize)
                }
            }
        } else {
            for f in 0..<3 {
                let frame = framesRGB[f]
                for c in 0..<3 {
                    let dstChBase = (f * 3 + c) * cStride
                    let srcChBase = c * planeSize
                    for y in 0..<height {
                        let dstRow = dstChBase + y * yStride
                        let srcRow = srcChBase + y * width
                        for x in 0..<width {
                            dstPtr[dstRow + x] = frame[srcRow + x]
                        }
                    }
                }
            }
        }
        return tensor
    }

    private func extractNormalizedRGB(from pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) -> [Float]? {
        var ciImg = CIImage(cvPixelBuffer: pixelBuffer)
        if orientation != .up {
            ciImg = ciImg.oriented(orientation)
        }
        let ext = ciImg.extent
        guard ext.width > 0 && ext.height > 0 else { return nil }

        let sx = CGFloat(width) / ext.width
        let sy = CGFloat(height) / ext.height
        let translated = ciImg.transformed(by: CGAffineTransform(translationX: -ext.origin.x, y: -ext.origin.y))
        let scaled = translated.transformed(by: CGAffineTransform(scaleX: sx, y: sy))

        ciContext.render(
            scaled,
            toBitmap: &rgbaScratch,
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
            planar[i] = Float(rgbaScratch[base]) * inv255
            planar[planeSize + i] = Float(rgbaScratch[base + 1]) * inv255
            planar[2 * planeSize + i] = Float(rgbaScratch[base + 2]) * inv255
        }
        return planar
    }
}
