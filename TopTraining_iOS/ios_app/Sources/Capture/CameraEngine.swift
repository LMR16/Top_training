import Foundation
import Combine
import AVFoundation
import CoreVideo
import CoreImage
import ImageIO
import UIKit

/// Gerenciador de Captura de Alta Velocidade (AVFoundation) e Leitura de Vídeos da Galeria:
/// - Câmera 1080p @ 60 FPS com adaptação automática à orientação física (Retrato ou Paisagem).
/// - Leitura de vídeos da Galeria protegida com `autoreleasepool` (RAM estável em 3 GB do iPhone SE 2)
///   + suporte a cancelamento limpo e extração do 1º frame para calibração prévia.
final class CameraEngine: NSObject, ObservableObject {
    let session = AVCaptureSession()
    private let outputQueue = DispatchQueue(label: "br.ufsc.toptraining.cameraQueue", qos: .userInteractive)
    private var videoOutput: AVCaptureVideoDataOutput?
    private var frameCounter = 0
    private var isConfigured = false
    private var galleryCancelFlag = false

    var onFrameCaptured: ((CVPixelBuffer, Int, Double) -> Void)?

    func configureAndStart() {
        outputQueue.async { [weak self] in
            guard let self else { return }
            if !self.isConfigured {
                self.session.beginConfiguration()
                self.session.sessionPreset = .hd1920x1080

                if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                   let input = try? AVCaptureDeviceInput(device: device),
                   self.session.canAddInput(input) {
                    self.session.addInput(input)
                    self.configure60FPS(device: device)
                }

                let output = AVCaptureVideoDataOutput()
                output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelBufferPixelFormatType_32BGRA]
                output.alwaysDiscardsLateVideoFrames = true
                output.setSampleBufferDelegate(self, queue: self.outputQueue)

                if self.session.canAddOutput(output) {
                    self.session.addOutput(output)
                    self.videoOutput = output
                }

                self.session.commitConfiguration()
                self.isConfigured = true
            }
            self.updateVideoOrientation()
            self.frameCounter = 0
            if !self.session.isRunning {
                self.session.startRunning()
            }
        }
    }

    func updateVideoOrientation() {
        let interfaceOrientation: UIInterfaceOrientation = {
            if Thread.isMainThread {
                return (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.interfaceOrientation ?? .portrait
            }
            return DispatchQueue.main.sync {
                (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.interfaceOrientation ?? .portrait
            }
        }()

        let avOrient: AVCaptureVideoOrientation
        switch interfaceOrientation {
        case .landscapeLeft: avOrient = .landscapeLeft
        case .landscapeRight: avOrient = .landscapeRight
        case .portraitUpsideDown: avOrient = .portraitUpsideDown
        default: avOrient = .portrait
        }

        if let conn = videoOutput?.connection(with: .video), conn.isVideoOrientationSupported {
            conn.videoOrientation = avOrient
        }
    }

    func stop() {
        galleryCancelFlag = true
        outputQueue.async { [weak self] in
            if self?.session.isRunning == true {
                self?.session.stopRunning()
            }
        }
    }

    private func configure60FPS(device: AVCaptureDevice) {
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

    /// Converte `track.preferredTransform` em `CGImagePropertyOrientation` para que vídeos gravados
    /// no iPhone (Retrato ou Paisagem invertida) tenham a mesma orientação do `AVPlayerLayer`.
    static func orientation(for transform: CGAffineTransform) -> CGImagePropertyOrientation {
        if transform.a == 0 && transform.b == 1 && transform.c == -1 && transform.d == 0 {
            return .right
        } else if transform.a == 0 && transform.b == -1 && transform.c == 1 && transform.d == 0 {
            return .left
        } else if transform.a == -1 && transform.b == 0 && transform.c == 0 && transform.d == -1 {
            return .down
        }
        return .up
    }

    /// Extrai o primeiro frame do vídeo da Galeria (como UIImage, CVPixelBuffer, tamanho e orientação) para pré-visualização e auto-calibração.
    func extractPreviewFrame(url: URL, completion: @escaping (UIImage?, CVPixelBuffer?, CGSize, CGImagePropertyOrientation) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let asset = AVURLAsset(url: url)
            guard let track = asset.tracks(withMediaType: .video).first,
                  let reader = try? AVAssetReader(asset: asset) else {
                DispatchQueue.main.async { completion(nil, nil, CGSize(width: 16, height: 9), .up) }
                return
            }

            let orient = CameraEngine.orientation(for: track.preferredTransform)
            let natural = track.naturalSize.applying(track.preferredTransform)
            let displaySize = CGSize(width: abs(natural.width), height: abs(natural.height))

            let settings: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelBufferPixelFormatType_32BGRA]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            reader.add(output)
            reader.startReading()

            var foundImage: UIImage? = nil
            var foundBuffer: CVPixelBuffer? = nil
            var count = 0

            while reader.status == .reading, let sample = output.copyNextSampleBuffer() {
                if let buf = CMSampleBufferGetImageBuffer(sample) {
                    foundBuffer = buf
                    if count >= 5 { break }
                }
                count += 1
            }
            reader.cancelReading()

            if let buf = foundBuffer {
                var ciImg = CIImage(cvPixelBuffer: buf)
                if orient != .up {
                    ciImg = ciImg.oriented(orient)
                }
                let ctx = CIContext()
                if let cgImg = ctx.createCGImage(ciImg, from: ciImg.extent) {
                    foundImage = UIImage(cgImage: cgImg)
                }
            }

            DispatchQueue.main.async {
                completion(foundImage, foundBuffer, displaySize, orient)
            }
        }
    }

    /// Processa vídeo da Galeria frame a frame com `autoreleasepool` para manter RAM baixa no iPhone SE 2.
    func processGalleryVideo(
        url: URL,
        onFrame: @escaping (CVPixelBuffer, Int, Double, Double, CGImagePropertyOrientation) -> Void,
        onComplete: @escaping (Double) -> Void
    ) {
        galleryCancelFlag = false
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let asset = AVURLAsset(url: url)
            guard let track = asset.tracks(withMediaType: .video).first,
                  let reader = try? AVAssetReader(asset: asset) else {
                DispatchQueue.main.async { onComplete(0) }
                return
            }

            let orient = CameraEngine.orientation(for: track.preferredTransform)
            let durationSec = max(0.1, CMTimeGetSeconds(asset.duration))
            let settings: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelBufferPixelFormatType_32BGRA]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            output.alwaysCopiesSampleData = false
            reader.add(output)
            reader.startReading()

            var idx = 0
            while reader.status == .reading && self?.galleryCancelFlag == false {
                var shouldBreak = false
                autoreleasepool {
                    guard let sample = output.copyNextSampleBuffer() else {
                        shouldBreak = true
                        return
                    }
                    if let pixelBuffer = CMSampleBufferGetImageBuffer(sample) {
                        let ts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
                        let progress = min(1.0, max(0.0, ts / durationSec))
                        onFrame(pixelBuffer, idx, ts, progress, orient)
                        idx += 1
                    }
                }
                if shouldBreak { break }
            }

            if self?.galleryCancelFlag == true {
                reader.cancelReading()
                return
            }

            DispatchQueue.main.async { onComplete(durationSec) }
        }
    }
}

extension CameraEngine: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let ts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        frameCounter += 1
        autoreleasepool {
            onFrameCaptured?(pixelBuffer, frameCounter, ts)
        }
    }
}
