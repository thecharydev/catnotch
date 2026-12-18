import CatNotchCore
import SwiftUI

/// One-time cinematic welcome animation on first launch using the exact `CompanionRenderer` Catppuccin cat.
/// Glides smoothly from the center of the welcome notch into its resting Home tile without duplicate cats.
struct WelcomeAnimationView: View {
    var flavor: Flavor
    var coat: UInt32?
    var closedHeight: CGFloat
    var homePageSize: CGSize
    var targetFrame: CGRect?
    var onBeginHomeTransition: () -> Void
    var onComplete: () -> Void

    @State private var startDate = Date()
    @State private var beganHomeTransition = false
    @State private var finished = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let startBox: CGFloat = 76
    private let endBox: CGFloat = 68
    private let transitionDuration: TimeInterval = 1.05
    private let transitionStart: TimeInterval = 2.30

    var body: some View {
        Group {
            if reduceMotion {
                reduceMotionBody
            } else {
                animatedBody
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { skip() }
        .onKeyPress(.escape) {
            skip()
            return .handled
        }
        .accessibilityElement()
        .accessibilityLabel("CatNotch welcome animation")
        .accessibilityHint("Tap or press Escape to skip")
    }

    private var animatedBody: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60)) { timeline in
            let elapsed = timeline.date.timeIntervalSince(startDate)
            let pose = WelcomeCatPose.evaluate(at: min(elapsed, transitionStart))
            let rawT = max(0, min(1, (elapsed - transitionStart) / transitionDuration))
            let glideT = smootherstep(rawT)

            Canvas { context, size in
                drawCompanion(context: context, size: size, timelinePose: pose, glideT: glideT)
            }
            .onChange(of: elapsed >= transitionStart) { _, reached in
                if reached && !beganHomeTransition {
                    beganHomeTransition = true
                    onBeginHomeTransition()
                }
            }
            .onChange(of: elapsed >= (transitionStart + transitionDuration)) { _, done in
                if done && !finished {
                    finished = true
                    onComplete()
                }
            }
        }
        .onAppear {
            startDate = Date()
        }
    }

    private var reduceMotionBody: some View {
        Canvas { context, size in
            var pose = WelcomeCatPose()
            pose.notchStretch = 1
            pose.eyeOpen = 1
            pose.peekProgress = 1
            pose.pawProgress = 1
            drawCompanion(context: context, size: size, timelinePose: pose, glideT: 0)
        }
        .task {
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            if !beganHomeTransition {
                beganHomeTransition = true
                onBeginHomeTransition()
            }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            if !finished {
                finished = true
                onComplete()
            }
        }
    }

    private func skip() {
        guard !finished else { return }
        finished = true
        if !beganHomeTransition {
            beganHomeTransition = true
            onBeginHomeTransition()
        }
        onComplete()
    }

    private func smootherstep(_ t: Double) -> Double {
        t * t * t * (t * (t * 6 - 15) + 10)
    }

    private func drawCompanion(context: GraphicsContext, size: CGSize, timelinePose: WelcomeCatPose, glideT: Double) {
        let fadeIn = min(1, timelinePose.notchStretch * 1.5)
        guard fadeIn > 0.01 else { return }

        var cPose = CompanionPose(rest: .idle)
        let lidClosed = max(1 - timelinePose.eyeOpen, timelinePose.blink)
        cPose.blinkL = lidClosed
        cPose.blinkR = lidClosed

        let peekY = (1 - timelinePose.peekProgress) * 42
        let hopY = -timelinePose.waveLift * 10
        cPose.y = (peekY + hopY) * (1 - glideT)

        cPose.yaw = timelinePose.lookX * 0.28 * (1 - glideT)
        cPose.lookX = timelinePose.lookX * 4.5 * (1 - glideT)

        cPose.roll = (timelinePose.waveAngle * .pi / 180) * 0.28 * (1 - glideT)
        let cheer = timelinePose.waveLift * 0.55 * (1 - glideT)
        cPose.laugh = cheer
        cPose.w = [1 - cheer, cheer, 0]

        let box = startBox + (endBox - startBox) * glideT
        let look = CompanionLook(character: .catppuccin, flavor: flavor, coat: coat)
        let side = box * CompanionRenderer.overscan

        // Start centered in the top-aligned welcome area in root coordinates; glide smoothly to CompanionTile's exact center.
        let topOffset = closedHeight + NotchLayout.topGap
        let startCenter = CGPoint(x: size.width / 2, y: topOffset + 55)
        let endCenter: CGPoint
        if let targetFrame, homePageSize.width > 0 {
            // CompanionCat offsets itself by -CompanionRenderer.rise * box inside its frame.
            endCenter = CGPoint(
                x: size.width / 2 + (targetFrame.midX - homePageSize.width / 2),
                y: topOffset + targetFrame.midY - CompanionRenderer.rise * endBox
            )
        } else {
            endCenter = startCenter
        }

        let currentCenter = CGPoint(
            x: startCenter.x + (endCenter.x - startCenter.x) * glideT,
            y: startCenter.y + (endCenter.y - startCenter.y) * glideT
        )

        var ctx = context
        ctx.opacity = fadeIn
        ctx.translateBy(x: currentCenter.x - side / 2, y: currentCenter.y - side / 2)
        ctx.withCGContext { cg in
            CompanionRenderer.draw(cg, box: box, pose: cPose, look: look)
        }
    }
}
