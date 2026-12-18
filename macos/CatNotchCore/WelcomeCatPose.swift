import CoreGraphics
import Foundation

/// Pure timeline evaluation for the 2.8-second first-launch welcome animation.
public struct WelcomeCatPose: Equatable, Sendable {
    public static let totalDuration: TimeInterval = 2.8

    /// 0..1: Notch stretches downward (0–300ms).
    public var notchStretch: Double = 0
    /// 0..1: Sleeping eyes curve (0) -> open eyes (1) (300–700ms).
    public var eyeOpen: Double = 0
    /// 0..1: Cat head & ears peek up into view (700–1200ms).
    public var peekProgress: Double = 0
    /// 0..1: Paws settle onto the notch edge (750–1150ms).
    public var pawProgress: Double = 0
    /// -1..1: Horizontal glance & subtle head yaw (1200–1700ms).
    public var lookX: Double = 0
    /// 0..1: Right paw lift for waving (1700–2300ms).
    public var waveLift: Double = 0
    /// Degrees: Right paw rotation during wave (1700–2300ms).
    public var waveAngle: Double = 0
    /// Degrees: Subtle secondary ear wiggle.
    public var earWiggle: Double = 0
    /// 0..1: Transition from welcome cat into open Notch Home (2300–2800ms).
    public var transitionToHome: Double = 0
    /// Occasional quick blink during wave.
    public var blink: Double = 0

    public init() {}

    public static func evaluate(at elapsed: TimeInterval) -> WelcomeCatPose {
        let t = max(0, min(totalDuration, elapsed))
        var pose = WelcomeCatPose()

        pose.notchStretch = easeOut(clamp01(t / 0.30))
        pose.eyeOpen = smoothstep(clamp01((t - 0.30) / 0.40))
        pose.peekProgress = easeOut(clamp01((t - 0.70) / 0.50))
        pose.pawProgress = easeOut(clamp01((t - 0.75) / 0.40))

        if t >= 1.20 && t < 1.70 {
            let p = (t - 1.20) / 0.50
            pose.lookX = -sin(p * .pi * 2)
        }

        if t >= 1.70 && t < 2.30 {
            let wp = (t - 1.70) / 0.60
            pose.waveLift = sin(wp * .pi)
            pose.waveAngle = sin(wp * .pi * 4) * 18
            pose.earWiggle = sin(wp * .pi * 2) * 4
            // Quick natural blink near the peak of the wave
            if wp > 0.42 && wp < 0.62 {
                let bp = (wp - 0.42) / 0.20
                pose.blink = sin(bp * .pi)
            }
        }

        if t >= 2.30 {
            pose.transitionToHome = easeOut(clamp01((t - 2.30) / 0.50))
        }

        return pose
    }

    private static func clamp01(_ v: Double) -> Double { max(0, min(1, v)) }
    private static func easeOut(_ t: Double) -> Double { 1 - pow(1 - t, 3) }
    private static func smoothstep(_ t: Double) -> Double { t * t * (3 - 2 * t) }
}
