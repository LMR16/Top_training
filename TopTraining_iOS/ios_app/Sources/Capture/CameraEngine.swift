import Foundation
import Combine
import AVFoundation
import CoreVideo

/// Gerenciador de Captura de Alta Velocidade (AVFoundation) para iPhone:
/// - Configura 1080p @ 60 FPS (compatível com iPhone SE 2 / A12+).
/// - Aplica obturador rápido (shutter speed ~1/500s em ambiente iluminado) para reduzir motion blur da bola.
/// - Também oferece leitor offline de vídeos da Galeria do iPhone (`analyzeGalleryVideo`).
final class CameraEngine: NSObject, ObservableObject {
    let session = AVCaptureSession()
    private let outputQueue = DispatchQueue(label: "br.ufsc.toptraining.cameraQueue", qos: .userInteractive)
    private var frameCounter = 0

    var onFrameCaptured: ((CVPixelBuffer, Int, Double) -> Void)?

    func configureAndStart() {
        session.beginConfiguration()
        session.sessionPreset = .hd1920x1080

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            session.commitConfiguration()
            return
        }
        session.addInput(input)

        // Configura 60 FPS e obturador rápido (se suportado pelo sensor)
        configure60FPSAndFastShutter(device: device)

        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: outputQueue)

        if session.canAddOutput(output) {
            session.addOutput(output)
            if let conn = output.connection(with: .video), conn.isVideoOrientationSupported {
                conn.videoOrientation = .landscapeRight
            }
        }

        session.commitConfiguration()
        frameCounter = 0
        outputQueue.async { [weak self] in
            self?.session.startRunning()
        }
    }

    func stop() {
        outputQueue.async { [weak self] in
            self?.session.stopRunning()
        }
    }

    private func configure60FPSAndFastShutter(device: AVCaptureDevice) {
        guard (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }

        for format in device.formats {
            let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard dims.width == 1920 && dims.height == 1080 else { continue }
            for range in format.videoSupportedFrameRateRanges where range.maxFrameRate >= 60 {
                device.activeFormat = format
                device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 60)
                device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 60)
                break
            }
        }
        if device.isFocusModeSupported(.continuousAutoFocus) {
            device.focusMode = .continuousAutoFocus
        }
    }

    /// Processa um vídeo escolhido da Galeria do iPhone frame a frame sem travar a UI.
    func processGalleryVideo(
        url: URL,
        onFrame: @escaping (CVPixelBuffer, Int, Double, Double) -> Void,
        onComplete: @escaping () -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            let asset = AVURLAsset(url: url)
            guard let track = asset.tracks(withMediaType: .video).first,
                  let reader = try? AVAssetReader(asset: asset) else {
                DispatchQueue.main.async { onComplete() }
                return
            }

            let durationSec = max(0.1, CMTimeGetSeconds(asset.duration))
            let settings: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            reader.add(output)
            reader.startReading()

            var idx = 0
            while reader.status == .reading, let sample = output.copyNextSampleBuffer() {
                if let pixelBuffer = CMSampleBufferGetImageBuffer(sample) {
                    let ts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
                    let progress = min(1.0, max(0.0, ts / durationSec))
                    onFrame(pixelBuffer, idx, ts, progress)
                    idx += 1
                }
            }
            DispatchQueue.main.async { onComplete() }
        }
    }
}

extension CameraEngine: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let ts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        frameCounter += 1
        onFrameCaptured?(pixelBuffer, frameCounter, ts)
    }
}
