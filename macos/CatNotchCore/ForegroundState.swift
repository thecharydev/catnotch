import CoreGraphics

/// One on-screen window, as CGWindowList reports it.
public struct WindowInfo: Equatable, Sendable {
    public var pid: Int32
    public var layer: Int
    public var bounds: CGRect
    public init(pid: Int32, layer: Int, bounds: CGRect) {
        self.pid = pid; self.layer = layer; self.bounds = bounds
    }
}

/// A display and its bounds, in the same top-left-origin space as window bounds (CGDisplayBounds).
public struct DisplayBounds: Equatable, Sendable {
    public var id: UInt32
    public var bounds: CGRect
    /// Height of the hardware notch. A fullscreen window starts below it, not at the display's top edge.
    public var topInset: CGFloat
    public init(id: UInt32, bounds: CGRect, topInset: CGFloat = 0) {
        self.id = id; self.bounds = bounds; self.topInset = topInset
    }
}

/// Where a Claude Code question came from. A terminal in front already shows the CLI's own prompt.
/// Where a Session runs. `codex` is the Codex desktop app (and its VS Code extension), `codexCLI` the Codex CLI in a terminal.
public enum ClaudeSource: Sendable { case cli, vscode, antigravity, codex, codexCLI, unknown }

/// The frontmost app and the displays currently covered by a fullscreen app.
public struct ForegroundState: Equatable, Sendable {
    public var fullscreen: Bool { !fullscreenDisplays.isEmpty }
    public var fullscreenDisplays: Set<UInt32>
    public var display: UInt32
    public var bundle: String

    public init(fullscreenDisplays: Set<UInt32>, display: UInt32, bundle: String) {
        self.fullscreenDisplays = fullscreenDisplays
        self.display = display
        self.bundle = bundle
    }

    /// Terminals a CLI session runs in, by lower case bundle id.
    private static let terminals: Set<String> = [
        "com.apple.terminal", "com.googlecode.iterm2", "dev.warp.warp-stable", "com.mitchellh.ghostty",
        "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm",
    ]

    /// Reads all on-screen layer-0 windows to find every display covered by a fullscreen app (issue #71),
    /// and picks the frontmost app's display as the one its layer-0 windows overlap most.
    public static func detect(
        pid: Int32,
        bundle: String,
        windows: [WindowInfo],
        displays: [DisplayBounds],
        mainDisplay: UInt32,
        ignoringPID: Int32? = nil
    ) -> ForegroundState {
        var display = mainDisplay
        var best = 0.0
        for window in windows where window.pid == pid && window.layer == 0 {
            for d in displays {
                let overlap = d.bounds.intersection(window.bounds)
                let area = overlap.isNull ? 0 : Double(overlap.width * overlap.height)
                if area > best { best = area; display = d.id }
            }
        }
        let fullscreenDisplays = detectFullscreenDisplays(windows: windows, displays: displays, ignoringPID: ignoringPID)
        return ForegroundState(fullscreenDisplays: fullscreenDisplays, display: display, bundle: bundle)
    }

    /// Returns every display whose bounds are covered by a single app's layer-0 window(s) (within 2pt,
    /// accounting for a hardware notch via `topInset`). Windows are grouped by owner PID so two separate
    /// apps tiled side-by-side do not union into a false fullscreen.
    public static func detectFullscreenDisplays(
        windows: [WindowInfo],
        displays: [DisplayBounds],
        ignoringPID: Int32? = nil
    ) -> Set<UInt32> {
        var result = Set<UInt32>()
        // ponytail: 2pt edge tolerance and the terminal list are fixed; widen if a fullscreen app stops short of the top.
        // ponytail: on a notched display a Dock set to auto-hide makes a maximised window look like this too; no window-list tell exists.
        // Some apps (Ghostty) split a fullscreen window in two, a tab bar and the content: only together do they reach both edges.
        // ponytail: the union is a bounding box, so two tiled windows of one app reaching opposite edges also count; add a gap check if that bites.
        for d in displays {
            let b = d.bounds
            var byPID: [Int32: CGRect] = [:]
            for w in windows where w.layer == 0 && w.pid != ignoringPID && !b.intersection(w.bounds).isNull {
                byPID[w.pid] = byPID[w.pid].map { $0.union(w.bounds) } ?? w.bounds
            }
            for r in byPID.values {
                if r.minX <= b.minX + 2 && r.minY <= b.minY + d.topInset + 2 && r.maxX >= b.maxX - 2 && r.maxY >= b.maxY - 2 {
                    result.insert(d.id)
                    break
                }
            }
        }
        return result
    }

    /// The Notch hides on every display a fullscreen app fills.
    public func hides(display id: UInt32) -> Bool { fullscreenDisplays.contains(id) }

    /// Whether the window that already shows this session's own prompt is in front: a terminal, or the Codex app for a
    /// Codex desktop session. VS Code questions are never skipped: its prompt sits in a side panel.
    public func isTerminalInFront(for source: ClaudeSource) -> Bool { Self.isTerminalInFront(bundle: bundle, for: source) }

    public static func isTerminalInFront(bundle: String, for source: ClaudeSource) -> Bool {
        switch source {
        case .vscode: false
        case .codex: bundle.lowercased() == "com.openai.codex"
        default: terminals.contains(bundle.lowercased())
        }
    }
}
