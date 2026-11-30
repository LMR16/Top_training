import Foundation
import Combine
import AVFoundation
import Vision
import CoreML
import CoreMotion
import AudioToolbox

struct BallObservation {
    let frame: Int
    let timestamp: Double
    let u: Double
    let v: Double
}

final class CameraVisionManager: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let visionQueue = DispatchQueue(label: "br.ufsc.toptraining.vision", qos: .userInteractive)
    private let motionManager = CMMotionManager()

    private var coreMLRequest: VNCoreMLRequest?
    private let bodyPoseRequest = VNDetectHumanBodyPoseRequest()

    @Published var isRunning = false
    @Published var modelLoaded = false
    @Published var fastShutterEnabled = false
    @Published var tripodMovedWarning = false
    @Published var currentBallPixel: CGPoint? = nil
    @Published var frameSize: CGSize = CGSize(width: 1920, height: 1080)

    private var trajectory: [BallObservation] = []
    private var frameCounter = 0
    private var lastBounceFrame = -999
    private var referencePitch: Double?

    var onBounceDetected: ((BallObservation) -> Void)?

    override init() {
        super.init()
        setupCoreMLModel()
        configureSession()
    }

    private func setupCoreMLModel() {
        guard let modelURL = Bundle.main.url(forResource: "yolov8_best_2", withExtension: "mlmodelc")
                ?? Bundle.main.url(forResource: "yolov8_best_2", withExtension: "mlpackage") else {
            modelLoaded = false
            return
        }

        do {
            let compiledURL = modelURL.pathExtension == "mlpackage"
                ? try MLModel.compileModel(at: modelURL)
                : modelURL
            let config = MLModelConfiguration()
            config.computeUnits = .all
            let mlModel = try MLModel(contentsOf: compiledURL, configuration: config)
            let vnModel = try VNCoreMLModel(for: mlModel)

            let req = VNCoreMLRequest(model: vnModel)
            req.imageCropAndScaleOption = .scaleFill
            self.coreMLRequest = req
            self.modelLoaded = true
        } catch {
            self.modelLoaded = false
        }
    }

    private func configureSession() {
        session.beginConfiguration()
        session.sessionPreset = .hd1920x1080

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            session.commitConfiguration()
            return
        }
        session.addInput(input)

        if let format60 = device.formats.first(where: { fmt in
            let dims = CMVideoFormatDescriptionGetDimensions(fmt.formatDescription)
            let has60 = fmt.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= 60 }
            return dims.width == 1920 && dims.height == 1080 && has60
        }) {
            try? device.lockForConfiguration()
            device.activeFormat = format60
            device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 60)
            device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 60)
            device.unlockForConfiguration()
        }

        videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: visionQueue)

        if session.canAddOutput(videoOutput) {
            session.addOutput(videoOutput)
        }
        session.commitConfiguration()
    }

    func toggleFastShutter(_ enabled: Bool) {
        fastShutterEnabled = enabled
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else { return }
        try? device.lockForConfiguration()
        if enabled {
            let minDur = device.activeFormat.minExposureDuration
            let targetDur = CMTime(value: 1, timescale: 500)
            let clampedDur = CMTimeMaximum(minDur, targetDur)
            let iso = min(max(400.0, device.activeFormat.minISO), device.activeFormat.maxISO)
            device.setExposureModeCustom(duration: clampedDur, iso: iso)
        } else if device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposureMode = .continuousAutoExposure
        }
        device.unlockForConfiguration()
    }

    func startSession() {
        trajectory.removeAll()
        frameCounter = 0
        lastBounceFrame = -999
        startTripodMonitor()

        visionQueue.async {
            if !self.session.isRunning {
                self.session.startRunning()
                DispatchQueue.main.async { self.isRunning = true }
            }
        }
    }

    func stopSession() {
        motionManager.stopDeviceMotionUpdates()
        visionQueue.async {
            if self.session.isRunning {
                self.session.stopRunning()
                DispatchQueue.main.async {
                    self.isRunning = false
                    self.currentBallPixel = nil
                }
            }
        }
    }

    private func startTripodMonitor() {
        referencePitch = nil
        tripodMovedWarning = false
        guard motionManager.isDeviceMotionAvailable else { return }
        motionManager.deviceMotionUpdateInterval = 0.25
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let self, let attitude = data?.attitude else { return }
            let deg = attitude.pitch * 180.0 / .pi
            if let ref = self.referencePitch {
                if abs(deg - ref) > 0.5 {
                    self.tripodMovedWarning = true
                }
            } else {
                self.referencePitch = deg
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let width = Double(CVPixelBufferGetWidth(pixelBuffer))
        let height = Double(CVPixelBufferGetHeight(pixelBuffer))

        frameCounter += 1
        let fIdx = frameCounter
        let ts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds

        var requests: [VNRequest] = [bodyPoseRequest]
        if let mlReq = coreMLRequest {
            requests.insert(mlReq, at: 0)
        }

        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        try? handler.perform(requests)

        var wristPoints: [CGPoint] = []
        if let poses = bodyPoseRequest.results {
            for pose in poses {
                for joint in [VNHumanBodyPoseObservation.JointName.leftWrist, .rightWrist] {
                    if let pt = try? pose.recognizedPoint(joint), pt.confidence > 0.3 {
                        wristPoints.append(CGPoint(x: pt.location.x * width, y: (1.0 - pt.location.y) * height))
                    }
                }
            }
        }

        guard let dets = coreMLRequest?.results as? [VNRecognizedObjectObservation],
              let best = dets.max(by: { $0.confidence < $1.confidence }),
              best.confidence >= 0.32 else {
            DispatchQueue.main.async {
                self.frameSize = CGSize(width: width, height: height)
                self.currentBallPixel = nil
            }
            return
        }

        let u = best.boundingBox.midX * width
        let v = (1.0 - best.boundingBox.midY) * height
        let obs = BallObservation(frame: fIdx, timestamp: ts, u: u, v: v)

        DispatchQueue.main.async {
            self.frameSize = CGSize(width: width, height: height)
            self.currentBallPixel = CGPoint(x: u, y: v)
        }

        trajectory.append(obs)
        if trajectory.count > 24 {
            trajectory.removeFirst()
        }

        evaluateBounceCandidate(wristPoints: wristPoints)
    }

    private func evaluateBounceCandidate(wristPoints: [CGPoint]) {
        guard trajectory.count >= 7 else { return }
        let n = trajectory.count
        let p0 = trajectory[n - 7]
        let pMid = trajectory[n - 4]
        let pEnd = trajectory[n - 1]

        guard (pEnd.timestamp - p0.timestamp) < 0.45 else { return }
        let dropPx = pMid.v - p0.v
        let risePx = pMid.v - pEnd.v

        if dropPx > 6.0 && risePx > 5.0 && (pMid.frame - lastBounceFrame) >= 12 {
            let nearRacket = wristPoints.contains { w in
                hypot(Double(w.x) - pMid.u, Double(w.y) - pMid.v) < 85.0
            }
            guard !nearRacket else { return }

            lastBounceFrame = pMid.frame
            DispatchQueue.main.async {
                self.onBounceDetected?(pMid)
            }
        }
    }

    static func playFeedbackSound(isHit: Bool) {
        AudioServicesPlaySystemSound(isHit ? 1057 : 1073)
    }
}
