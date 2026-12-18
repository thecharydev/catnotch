import AppKit
import CatNotchCore
import SwiftUI

/// Notch-native drag-and-drop experience to move CatNotch into `/Applications`.
struct MoveToApplicationsView: View {
    var onSuccessCollapse: () -> Void
    var onDismiss: () -> Void

    enum Phase: Equatable {
        case idle
        case installing
        case success
        case failed(String)
    }

    @State private var phase: Phase = .idle
    @State private var dragOffset: CGSize = .zero
    @State private var isDragging = false
    @State private var isHoveringIcon = false
    @State private var isNearFolder = false
    @State private var iconCenter: CGPoint = .zero
    @State private var folderCenter: CGPoint = .zero
    @State private var iconAbsorbed = false

    @State private var eyeLook: CGPoint = .zero
    @State private var isBlinking = false
    @State private var eyesCenterGlobal: CGPoint = .zero

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let iconSize: CGFloat = 54
    private let folderSize: CGFloat = 56
    private let dropRadius: CGFloat = 58

    var body: some View {
        VStack(spacing: 8) {
            // Glowing cat eyes directly beneath the physical notch
            GlowingCatEyes(
                look: eyeLook,
                blinking: isBlinking,
                happy: phase == .success
            )
            .frame(height: 20)
            .background(
                GeometryReader { geo in
                    Color.clear.onAppear {
                        let frame = geo.frame(in: .global)
                        eyesCenterGlobal = CGPoint(x: frame.midX, y: frame.midY)
                    }
                    .onChange(of: geo.frame(in: .global)) { _, frame in
                        eyesCenterGlobal = CGPoint(x: frame.midX, y: frame.midY)
                    }
                }
            )

            // Main interactive row: App Icon -> Animated Dotted Arrow -> Applications Folder
            HStack(spacing: 0) {
                appIconView
                    .frame(width: iconSize, height: iconSize)
                    .background(
                        GeometryReader { geo in
                            Color.clear
                                .onAppear { iconCenter = CGPoint(x: geo.frame(in: .named("installStage")).midX, y: geo.frame(in: .named("installStage")).midY) }
                                .onChange(of: geo.frame(in: .named("installStage"))) { _, f in
                                    iconCenter = CGPoint(x: f.midX, y: f.midY)
                                }
                        }
                    )

                Spacer(minLength: 14)

                DottedArrow(reduceMotion: reduceMotion)
                    .opacity(phase == .idle ? 1 : 0.35)

                Spacer(minLength: 14)

                applicationsFolderView
                    .frame(width: folderSize, height: folderSize)
                    .background(
                        GeometryReader { geo in
                            Color.clear
                                .onAppear { folderCenter = CGPoint(x: geo.frame(in: .named("installStage")).midX, y: geo.frame(in: .named("installStage")).midY) }
                                .onChange(of: geo.frame(in: .named("installStage"))) { _, f in
                                    folderCenter = CGPoint(x: f.midX, y: f.midY)
                                }
                        }
                    )
            }
            .padding(.horizontal, 24)
            .coordinateSpace(name: "installStage")

            // Minimal feedback strip (empty during idle so no headings/descriptions/chrome appear)
            feedbackStrip
                .frame(height: 20)
        }
        .padding(.vertical, 6)
        .frame(width: 320, height: 122)
        .contentShape(Rectangle())
        .task {
            await runEyeBlinkLoop()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in }
        .background(
            PointerTrackerView { screenPoint in
                updateEyeTracking(screenPoint: screenPoint)
            }
        )
        .onKeyPress(.escape) {
            onDismiss()
            return .handled
        }
        .onKeyPress(.return) {
            if case .idle = phase {
                performInstall()
                return .handled
            } else if case .failed = phase {
                performInstall()
                return .handled
            }
            return .ignored
        }
    }

    @ViewBuilder
    private var appIconView: some View {
        let icon = NSApp.applicationIconImage ?? NSImage(named: NSImage.applicationIconName) ?? NSImage()
        Image(nsImage: icon)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(width: iconSize, height: iconSize)
            .scaleEffect(iconAbsorbed ? 0.28 : (isDragging ? 1.07 : (isHoveringIcon ? 1.05 : 1.0)))
            .opacity(iconAbsorbed ? 0 : 1)
            .offset(
                x: iconAbsorbed ? (folderCenter.x - iconCenter.x) : dragOffset.width,
                y: iconAbsorbed ? (folderCenter.y - iconCenter.y) : (isHoveringIcon && !isDragging ? dragOffset.height - 3 : dragOffset.height)
            )
            .shadow(color: .black.opacity(isDragging ? 0.55 : 0.25), radius: isDragging ? 8 : 3, y: isDragging ? 4 : 2)
            .animation(reduceMotion ? .easeOut(duration: 0.15) : NotchMotion.openSpring, value: dragOffset)
            .animation(reduceMotion ? .easeOut(duration: 0.15) : NotchMotion.micro, value: isHoveringIcon)
            .animation(reduceMotion ? .easeOut(duration: 0.15) : .easeIn(duration: 0.24), value: iconAbsorbed)
            .onHover { hovering in
                isHoveringIcon = hovering
                if !isDragging {
                    if hovering { NSCursor.openHand.push() } else { NSCursor.pop() }
                }
            }
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .named("installStage"))
                    .onChanged { value in
                        guard phase == .idle || isFailed else { return }
                        if !isDragging {
                            isDragging = true
                            NSCursor.closedHand.push()
                        }
                        dragOffset = value.translation
                        let current = CGPoint(x: iconCenter.x + value.translation.width, y: iconCenter.y + value.translation.height)
                        let dist = hypot(current.x - folderCenter.x, current.y - folderCenter.y)
                        isNearFolder = dist <= dropRadius
                    }
                    .onEnded { value in
                        if isDragging {
                            NSCursor.pop()
                            isDragging = false
                        }
                        let current = CGPoint(x: iconCenter.x + value.translation.width, y: iconCenter.y + value.translation.height)
                        let dist = hypot(current.x - folderCenter.x, current.y - folderCenter.y)
                        if dist <= dropRadius {
                            performInstall()
                        } else {
                            isNearFolder = false
                            withAnimation(reduceMotion ? .easeOut(duration: 0.15) : NotchMotion.openSpring) {
                                dragOffset = .zero
                            }
                        }
                    }
            )
            .focusable()
            .focusEffectDisabled()
            .accessibilityElement()
            .accessibilityLabel("CatNotch application icon")
            .accessibilityHint("Activate to move CatNotch to the Applications folder")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                performInstall()
            }
            .accessibilityAction(named: "Dismiss") {
                onDismiss()
            }
    }

    @ViewBuilder
    private var applicationsFolderView: some View {
        let folderIcon = NSWorkspace.shared.icon(forFile: "/Applications")
        ZStack {
            Circle()
                .fill(Color(red: 0.38, green: 0.65, blue: 0.98).opacity(isNearFolder ? 0.28 : 0))
                .blur(radius: 10)
                .frame(width: folderSize + 14, height: folderSize + 14)

            Image(nsImage: folderIcon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: folderSize, height: folderSize)
                .rotation3DEffect(.degrees(isNearFolder ? -10 : 0), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
                .scaleEffect(isNearFolder ? 1.14 : 1.0)
                .brightness(isNearFolder ? 0.08 : 0)
        }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.26, dampingFraction: 0.72), value: isNearFolder)
        .accessibilityElement()
        .accessibilityLabel("Applications folder")
        .accessibilityHint("Drop CatNotch here to install")
    }

    @ViewBuilder
    private var feedbackStrip: some View {
        switch phase {
        case .idle:
            Color.clear
        case .installing:
            ProgressView()
                .controlSize(.small)
                .tint(Color(hex: 0xcba6f7))
                .accessibilityLabel("Installing CatNotch")
        case .success:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color(hex: 0xa6e3a1))
                .transition(.scale.combined(with: .opacity))
                .accessibilityLabel("Installed in Applications")
        case .failed(let message):
            HStack(spacing: 8) {
                Text(message)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color(hex: 0xf38ba8))
                    .lineLimit(1)
                Button("Retry") {
                    performInstall()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(Capsule().fill(.white.opacity(0.16)))
                .pointerCursor()
            }
            .transition(.opacity)
        }
    }

    private var isFailed: Bool {
        if case .failed = phase { return true }
        return false
    }

    private func updateEyeTracking(screenPoint: NSPoint) {
        guard phase != .success else { return }
        let dx = max(-1, min(1, (screenPoint.x - eyesCenterGlobal.x) / 220))
        let dy = max(-1, min(1, (eyesCenterGlobal.y - screenPoint.y) / 140))
        eyeLook = CGPoint(x: dx, y: dy)
    }

    private func runEyeBlinkLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(Double.random(in: 2.8...4.6)))
            guard !Task.isCancelled, !reduceMotion, phase != .success else { continue }
            isBlinking = true
            try? await Task.sleep(for: .milliseconds(130))
            isBlinking = false
        }
    }

    private func performInstall() {
        guard phase != .installing && phase != .success else { return }
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .easeIn(duration: 0.24)) {
            iconAbsorbed = true
            phase = .installing
            isNearFolder = true
        }

        let source = Bundle.main.bundleURL
        Task {
            do {
                let installedURL: URL
                do {
                    installedURL = try await Task.detached {
                        try AppInstall.install(from: source, to: AppInstall.systemApplications)
                    }.value
                } catch AppInstallError.permissionDenied {
                    installedURL = try await Self.installWithAdminPrompt(from: source)
                }

                withAnimation(reduceMotion ? .easeOut(duration: 0.15) : NotchMotion.swapSpring) {
                    isNearFolder = false
                    phase = .success
                }

                try? await Task.sleep(for: .milliseconds(750))
                onSuccessCollapse()
                try? await Task.sleep(for: .milliseconds(380))

                let cmd = AppInstall.relaunchCommand(installedApp: installedURL, pid: ProcessInfo.processInfo.processIdentifier)
                let process = Process()
                process.executableURL = URL(fileURLWithPath: cmd.executable)
                process.arguments = cmd.arguments
                try? process.run()
                NSApp.terminate(nil)
            } catch {
                withAnimation(reduceMotion ? .easeOut(duration: 0.15) : NotchMotion.openSpring) {
                    iconAbsorbed = false
                    isNearFolder = false
                    dragOffset = .zero
                    phase = .failed("Move failed — check permissions")
                }
            }
        }
    }

    private static func installWithAdminPrompt(from source: URL) async throws -> URL {
        let target = AppInstall.targetURL(for: source, in: AppInstall.systemApplications)
        let srcEscaped = source.path.replacingOccurrences(of: "'", with: "'\\''")
        let dstEscaped = target.path.replacingOccurrences(of: "'", with: "'\\''")
        let shell = "rm -rf '\(dstEscaped)' && cp -R '\(srcEscaped)' '\(dstEscaped)' && xattr -dr com.apple.quarantine '\(dstEscaped)' || true"
        let script = "do shell script \"\(shell.replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges"
        return try await MainActor.run {
            var errorInfo: NSDictionary?
            let appleScript = NSAppleScript(source: script)
            guard appleScript?.executeAndReturnError(&errorInfo) != nil else {
                throw AppInstallError.permissionDenied
            }
            return target
        }
    }
}

private struct GlowingCatEyes: View {
    var look: CGPoint
    var blinking: Bool
    var happy: Bool

    private let mauve = Color(hex: 0xcba6f7)

    var body: some View {
        Canvas { context, size in
            let midX = size.width / 2
            let midY = size.height / 2
            let eyeSpacing: CGFloat = 11

            if happy {
                for sign in [-1.0, 1.0] {
                    let cx = midX + sign * eyeSpacing
                    var arc = Path()
                    arc.move(to: CGPoint(x: cx - 5, y: midY + 2))
                    arc.addQuadCurve(to: CGPoint(x: cx + 5, y: midY + 2), control: CGPoint(x: cx, y: midY - 5))
                    context.stroke(arc, with: .color(mauve), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                }
            } else {
                let dx = look.x * 3.5
                let dy = look.y * 2.2
                let rx: CGFloat = 3.3
                let ry: CGFloat = blinking ? 0.6 : 4.4
                for sign in [-1.0, 1.0] {
                    let rect = CGRect(
                        x: midX + sign * eyeSpacing + dx - rx,
                        y: midY + dy - ry,
                        width: rx * 2,
                        height: ry * 2
                    )
                    context.fill(Path(ellipseIn: rect), with: .color(mauve))
                }
            }
        }
        .frame(width: 56, height: 20)
        .shadow(color: mauve.opacity(0.65), radius: 5)
    }
}

private struct DottedArrow: View {
    var reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            let phase = reduceMotion ? 0.0 : -timeline.date.timeIntervalSinceReferenceDate * 24
            Canvas { context, size in
                let y = size.height / 2
                var line = Path()
                line.move(to: CGPoint(x: 4, y: y))
                line.addLine(to: CGPoint(x: size.width - 10, y: y))
                context.stroke(
                    line,
                    with: .color(.white.opacity(0.42)),
                    style: StrokeStyle(lineWidth: 2.2, lineCap: .round, dash: [4, 7], dashPhase: phase)
                )

                var head = Path()
                head.move(to: CGPoint(x: size.width - 14, y: y - 5))
                head.addLine(to: CGPoint(x: size.width - 6, y: y))
                head.addLine(to: CGPoint(x: size.width - 14, y: y + 5))
                context.stroke(
                    head,
                    with: .color(.white.opacity(0.68)),
                    style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
                )
            }
        }
        .frame(width: 78, height: 20)
    }
}

/// Bridges global/local mouse move events into SwiftUI for smooth eye tracking.
private struct PointerTrackerView: NSViewRepresentable {
    var onMove: (NSPoint) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.start(onMove: onMove)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onMove = onMove
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    final class Coordinator {
        var onMove: (NSPoint) -> Void = { _ in }
        nonisolated(unsafe) private var localMonitor: Any?
        nonisolated(unsafe) private var globalMonitor: Any?

        func start(onMove: @escaping (NSPoint) -> Void) {
            self.onMove = onMove
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
                MainActor.assumeIsolated { self?.onMove(NSEvent.mouseLocation) }
                return event
            }
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
                MainActor.assumeIsolated { self?.onMove(NSEvent.mouseLocation) }
            }
        }

        deinit {
            if let localMonitor { NSEvent.removeMonitor(localMonitor) }
            if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        }
    }
}
