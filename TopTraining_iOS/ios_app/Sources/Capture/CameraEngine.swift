import Foundation
import Combine
import AVFoundation
import CoreVideo
import CoreImage
import ImageIO
import UIKit

/// Gerenciador de Captura, Gravação Híbrida (AVAssetWriter HEVC/H.264) e Leitura de Vídeos da Galeria:
/// - Câmera 1080p @ 30 FPS (padrão p/ treinos longos de 5–15 min) ou 60 FPS.
/// - Gravação zero-copy em `.mp4` com relógio relativo (`0.0...duração`) sincronizado frame-a-frame
///   com a pré-análise WASB em paralelo.
/// - Leitura de vídeos da Galeria (ou trecho pendente após fallback térmico) protegida com `autoreleasepool`.
final class CameraEngine: NSObject, ObservableObject {
    let session = AVCaptureSession()
    private let outputQueue = DispatchQueue(label: "br.ufsc.toptraining.cameraQueue", qos: .userInteractive)
    private var videoOutput: AVCaptureVideoDataOutput?
    private var captureDevice: AVCaptureDevice?
    private var isConfigured = false
    private var galleryCancelFlag = false
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    // Snapshot do último frame para Recalibrar IA e Lupa 3× ao ajustar a quadra
    private var latestPixelBuffer: CVPixelBuffer?

    // Estado da Gravação (AVAssetWriter)
    private var assetWriter: AVAssetWriter?
    private var videoWriterInput: AVAssetWriterInput?
    private var isRecordingActive: Bool = false
    private var isWritingStarted: Bool = false
    private var recordingStartPTS: CMTime?
    private var recordingURL: URL?
    private var recordedFrameCount: Int = 0
    private var recordingTargetFPS: Int = 30

    /// Callback disparado durante a gravação com o timestamp relativo (`0.0...duração`) igual ao do `.mp4`.
    var onRecordingFrame: ((CVPixelBuffer, Int, Double) -> Void)?

    /// Callback disparado uma única vez no primeiro frame da câmera (para auto-calibrar a quadra).
    var onFirstPreviewFrame: ((CVPixelBuffer, CGSize) -> Void)?
    private var didDeliverFirstPreview = false

    func configureAndStart(targetFPS: Int = 30) {
        outputQueue.async { [weak self] in
            guard let self else { return }
            self.didDeliverFirstPreview = false
            self.recordingTargetFPS = targetFPS

            if !self.isConfigured {
                self.session.beginConfiguration()
                self.session.sessionPreset = .hd1920x1080

                if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                   let input = try? AVCaptureDeviceInput(device: device),
                   self.session.canAddInput(input) {
                    self.session.addInput(input)
                    self.captureDevice = device
                    self.configureFPS(device: device, fps: targetFPS)
                }

                let output = AVCaptureVideoDataOutput()
                output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                output.alwaysDiscardsLateVideoFrames = true
                output.setSampleBufferDelegate(self, queue: self.outputQueue)

                if self.session.canAddOutput(output) {
                    self.session.addOutput(output)
                    self.videoOutput = output
                }

                self.session.commitConfiguration()
                self.isConfigured = true
            } else if let device = self.captureDevice {
                self.configureFPS(device: device, fps: targetFPS)
            }

            self.updateVideoOrientation()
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

    /// Captura o frame atual da câmera (como `UIImage` + `CVPixelBuffer` + `CGSize`) para Recalibrar IA ou Lupa 3×.
    func captureCurrentSnapshot(completion: @escaping (UIImage?, CVPixelBuffer?, CGSize) -> Void) {
        outputQueue.async { [weak self] in
            guard let self, let buf = self.latestPixelBuffer else {
                DispatchQueue.main.async { completion(nil, nil, CGSize(width: 16, height: 9)) }
                return
            }
            let w = CVPixelBufferGetWidth(buf)
            let h = CVPixelBufferGetHeight(buf)
            let ciImg = CIImage(cvPixelBuffer: buf)
            var uiImg: UIImage? = nil
            if let cg = self.ciContext.createCGImage(ciImg, from: ciImg.extent) {
                uiImg = UIImage(cgImage: cg)
            }
            DispatchQueue.main.async {
                completion(uiImg, buf, CGSize(width: w, height: h))
            }
        }
    }

    // MARK: - Gravação em Arquivo (.mp4 HEVC/H.264)
    func startRecording(targetFPS: Int = 30) {
        outputQueue.async { [weak self] in
            guard let self else { return }
            self.updateVideoOrientation()
            self.recordingTargetFPS = targetFPS
            let outURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("TopTraining_Rec_\(Int(Date().timeIntervalSince1970)).mp4")
            try? FileManager.default.removeItem(at: outURL)

            self.recordingURL = outURL
            self.assetWriter = nil
            self.videoWriterInput = nil
            self.isWritingStarted = false
            self.recordingStartPTS = nil
            self.recordedFrameCount = 0
            self.isRecordingActive = true
        }
    }

    func stopRecording(completion: @escaping (URL?, Double) -> Void) {
        outputQueue.async { [weak self] in
            guard let self else {
                DispatchQueue.main.async { completion(nil, 0) }
                return
            }
            self.isRecordingActive = false
            let url = self.recordingURL
            guard let writer = self.assetWriter, let input = self.videoWriterInput, self.isWritingStarted else {
                self.assetWriter = nil
                self.videoWriterInput = nil
                self.isWritingStarted = false
                DispatchQueue.main.async { completion(nil, 0) }
                return
            }

            input.markAsFinished()
            writer.finishWriting { [weak self] in
                self?.assetWriter = nil
                self?.videoWriterInput = nil
                self?.isWritingStarted = false
                let finalURL = (writer.status == .completed) ? url : nil
                var dur: Double = 0
                if let finalURL {
                    let asset = AVURLAsset(url: finalURL)
                    dur = max(0.1, CMTimeGetSeconds(asset.duration))
                }
                DispatchQueue.main.async {
                    completion(finalURL, dur)
                }
            }
        }
    }

    private func setupWriterIfNeeded(for pixelBuffer: CVPixelBuffer, at pts: CMTime) -> Bool {
        guard let url = recordingURL else { return false }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        guard width > 0 && height > 0 else { return false }

        do {
            let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
            let bitrate = (recordingTargetFPS >= 60) ? 10_000_000 : 5_500_000
            let compression: [String: Any] = [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoExpectedSourceFrameRateKey: recordingTargetFPS
            ]
            let settings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.hevc,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: compression
            ]
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            input.expectsMediaDataInRealTime = true

            guard writer.canAdd(input) else { return false }
            writer.add(input)
            guard writer.startWriting() else { return false }
            writer.startSession(atSourceTime: pts)

            self.assetWriter = writer
            self.videoWriterInput = input
            self.recordingStartPTS = pts
            self.isWritingStarted = true
            return true
        } catch {
            return false
        }
    }

    func stop() {
        galleryCancelFlag = true
        outputQueue.async { [weak self] in
            guard let self else { return }
            if self.isRecordingActive {
                self.isRecordingActive = false
                self.assetWriter?.cancelWriting()
                self.assetWriter = nil
                self.videoWriterInput = nil
                self.isWritingStarted = false
            }
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    private func configureFPS(device: AVCaptureDevice, fps: Int) {
        guard (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }

        let target = Double(fps)
        for format in device.formats {
            let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard dims.width == 1920 && dims.height == 1080 else { continue }
            for range in format.videoSupportedFrameRateRanges where range.maxFrameRate >= target {
                device.activeFormat = format
                let duration = CMTime(value: 1, timescale: CMTimeScale(fps))
                device.activeVideoMinFrameDuration = duration
                device.activeVideoMaxFrameDuration = duration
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

    /// Extrai um frame do vídeo da Galeria (como UIImage, CVPixelBuffer, tamanho e orientação) para pré-visualização e auto-calibração.
    func extractPreviewFrame(url: URL, atSec: Double = 0.2, completion: @escaping (UIImage?, CVPixelBuffer?, CGSize, CGImagePropertyOrientation) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let asset = AVURLAsset(url: url)
            guard let track = asset.tracks(withMediaType: .video).first,
                  let reader = try? AVAssetReader(asset: asset) else {
                DispatchQueue.main.async { completion(nil, nil, CGSize(width: 16, height: 9), .up) }
                return
            }

            let orient = CameraEngine.orientation(for: track.preferredTransform)
            let natural = track.naturalSize.applying(track.preferredTransform)
            let displaySize = CGSize(width: abs(natural.width), height: abs(natural.height))
            let totalDur = max(0.1, CMTimeGetSeconds(asset.duration))
            let seekSec = min(max(0, atSec), max(0, totalDur - 0.1))

            if seekSec > 0.05 {
                reader.timeRange = CMTimeRange(
                    start: CMTime(seconds: seekSec, preferredTimescale: 600),
                    duration: CMTime(seconds: 1.5, preferredTimescale: 600)
                )
            }

            let settings: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            reader.add(output)
            reader.startReading()

            var foundImage: UIImage? = nil
            var foundBuffer: CVPixelBuffer? = nil
            var count = 0

            while reader.status == .reading, let sample = output.copyNextSampleBuffer() {
                if let buf = CMSampleBufferGetImageBuffer(sample) {
                    foundBuffer = buf
                    if count >= 2 { break }
                }
                count += 1
            }
            reader.cancelReading()

            if let buf = foundBuffer {
                var ciImg = CIImage(cvPixelBuffer: buf)
                if orient != .up {
                    ciImg = ciImg.oriented(orient)
                }
                let ctx = self?.ciContext ?? CIContext()
                if let cgImg = ctx.createCGImage(ciImg, from: ciImg.extent) {
                    foundImage = UIImage(cgImage: cgImg)
                }
            }

            DispatchQueue.main.async {
                completion(foundImage, foundBuffer, displaySize, orient)
            }
        }
    }

    /// Processa vídeo da Galeria (ou trecho pendente após fallback térmico) frame a frame com `autoreleasepool`.
    func processVideoRange(
        url: URL,
        startTimeSec: Double = 0.0,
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
            let effectiveStart = min(max(0, startTimeSec), durationSec)
            let spanSec = max(0.1, durationSec - effectiveStart)

            if effectiveStart > 0.05 {
                reader.timeRange = CMTimeRange(
                    start: CMTime(seconds: effectiveStart, preferredTimescale: 600),
                    duration: .positiveInfinity
                )
            }

            let settings: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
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
                        let progress = min(1.0, max(0.0, (ts - effectiveStart) / spanSec))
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
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        latestPixelBuffer = pixelBuffer

        if !didDeliverFirstPreview {
            didDeliverFirstPreview = true
            let size = CGSize(width: CVPixelBufferGetWidth(pixelBuffer), height: CVPixelBufferGetHeight(pixelBuffer))
            onFirstPreviewFrame?(pixelBuffer, size)
        }

        if isRecordingActive {
            if !isWritingStarted {
                _ = setupWriterIfNeeded(for: pixelBuffer, at: pts)
            }
            if isWritingStarted, let input = videoWriterInput, input.isReadyForMoreMediaData {
                input.append(sampleBuffer)
            }
            if let startPTS = recordingStartPTS {
                let relSec = max(0, CMTimeGetSeconds(CMTimeSubtract(pts, startPTS)))
                recordedFrameCount += 1
                autoreleasepool {
                    onRecordingFrame?(pixelBuffer, recordedFrameCount, relSec)
                }
            }
        }
    }
}
