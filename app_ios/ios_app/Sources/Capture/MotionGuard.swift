import Foundation
import CoreMotion

/// Monitora o giroscópio do iPhone no tripé (CoreMotion a 10 Hz).
/// Mantém o Detector de Quadra desligado (0% GPU/ANE) enquanto o celular não mexer;
/// dispara recalibração automática se o ângulo do tripé variar > 0.5°.
final class MotionGuard {
    private let motionManager = CMMotionManager()
    private var referenceAttitude: CMAttitude?
    private let angleThresholdRadians: Double = 0.5 * .pi / 180.0 // 0.5°

    var onTripodMoved: (() -> Void)?

    func lockCurrentPosition() {
        referenceAttitude = motionManager.deviceMotion?.attitude.copy() as? CMAttitude
    }

    func startMonitoring() {
        guard motionManager.isDeviceMotionAvailable else { return }
        motionManager.deviceMotionUpdateInterval = 0.1 // 10 Hz
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            guard let ref = self.referenceAttitude else {
                self.referenceAttitude = motion.attitude.copy() as? CMAttitude
                return
            }
            let current = motion.attitude.copy() as! CMAttitude
            current.multiply(byInverseOf: ref)
            let delta = max(abs(current.pitch), max(abs(current.roll), abs(current.yaw)))
            if delta > self.angleThresholdRadians {
                self.referenceAttitude = motion.attitude.copy() as? CMAttitude
                self.onTripodMoved?()
            }
        }
    }

    func stopMonitoring() {
        motionManager.stopDeviceMotionUpdates()
        referenceAttitude = nil
    }
}
