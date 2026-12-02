import Foundation
import CoreML
import CoreVideo
import CoreGraphics
import ImageIO

/// Wrapper CoreML seguro (FP16/FP32) para `WASB_BallTracker.mlpackage` no Apple Neural Engine.
final class BallTrackerCoreML {
    private var model: MLModel?
    private let ringBuffer = FrameRingBuffer(width: 512, height: 288)
    let confidenceThreshold: Float = 0.45

    var isModelLoaded: Bool { model != nil }

    init() {
        self.model = CoreMLArrayReader.loadBundledModel(named: "WASB_BallTracker", computeUnits: .all)
    }

    func reset() {
        ringBuffer.reset()
    }

    func detectBall(
        in pixelBuffer: CVPixelBuffer,
        frameIndex: Int,
        timestampSec: Double,
        orientation: CGImagePropertyOrientation = .up
    ) -> BallObservation? {
        guard let model = self.model,
              let inputTensor = ringBuffer.pushAndBuildTensor(pixelBuffer: pixelBuffer, orientation: orientation),
              let provider = try? MLDictionaryFeatureProvider(dictionary: ["frames_3xRGB": MLFeatureValue(multiArray: inputTensor)]),
              let output = try? model.prediction(from: provider),
              let heatmap = output.featureValue(for: "ball_heatmap")?.multiArrayValue else {
            return nil
        }

        // Seleciona o último canal de saída caso o tensor tenha forma (1, C, H, W)
        let numChannels = heatmap.shape.count == 4 ? heatmap.shape[1].intValue : 1
        let targetChannel = max(0, numChannels - 1)

        guard let peak = CoreMLArrayReader.extractSubpixelPeak(
            from: heatmap,
            channel: targetChannel,
            height: ringBuffer.height,
            width: ringBuffer.width,
            threshold: confidenceThreshold
        ) else {
            return nil
        }

        return BallObservation(
            frameIndex: frameIndex,
            timestampSec: timestampSec,
            point: CGPoint(x: peak.x, y: peak.y),
            confidence: peak.conf
        )
    }
}
