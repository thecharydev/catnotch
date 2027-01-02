import AppKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers
import CatNotchCore

/// A picture of the file itself where macOS has one (image, video frame, PDF page), else its native icon.
private struct FileThumb: View {
    let url: URL?
    let side: CGFloat
    var pinned: Bool = false
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Group {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                } else if let url {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                        .resizable()
                        .scaledToFit()
                        .padding(4)
                } else {
                    Image(systemName: "questionmark.square.dashed")
                        .resizable()
                        .scaledToFit()
                        .padding(10)
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            if let url, Screenshots.isVideo(url) {
                Image(systemName: "play.fill")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(4)
                    .background(Circle().fill(.black.opacity(0.58)))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(3)
            }

            if pinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(3)
                    .background(Circle().fill(.black.opacity(0.58)))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(3)
            }
        }
        .frame(width: side, height: side)
        .task(id: url) {
            guard let url else { image = nil; return }
            if let cached = FileThumbnailCache.shared.cachedThumbnail(for: url, side: side) {
                image = cached
                return
            }
            image = await FileThumbnailCache.shared.thumbnail(for: url, side: side)
        }
        .onDisappear {
            if let url { FileThumbnailCache.shared.cancel(for: url, side: side) }
        }
    }
}

/// A mouse wheel only turns vertically, so a sideways row never moved for it (a trackpad sends sideways scrolls itself).
private struct WheelScrollsSideways: NSViewRepresentable {
    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) {}

    final class Anchor: NSView {
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                let wheel = !event.hasPreciseScrollingDeltas && event.scrollingDeltaX == 0 && event.scrollingDeltaY != 0
                let delta = event.scrollingDeltaY, point = event.locationInWindow, inWindow = event.window
                let used = MainActor.assumeIsolated { wheel && (self?.scroll(by: delta, at: point, in: inWindow) ?? false) }
                return used ? nil : event
            }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil, let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        }

        @MainActor private func scroll(by delta: CGFloat, at point: NSPoint, in eventWindow: NSWindow?) -> Bool {
            guard let scroll = enclosingScrollView, let document = scroll.documentView, eventWindow === scroll.window,
                  scroll.bounds.contains(scroll.convert(point, from: nil)) else { return false }
            let clip = scroll.contentView
            let room = document.frame.width - clip.bounds.width
            guard room > 0 else { return false }
            var origin = clip.bounds.origin
            origin.x = min(max(origin.x - delta * 12, 0), room)
            clip.setBoundsOrigin(origin)
            scroll.reflectScrolledClipView(clip)
            return true
        }
    }
}

/// Scrolls the tiles while a selection box is pulled past their edge, as Finder does. Sits inside the scroll view's content.
struct BoxScroller: NSViewRepresentable {
    /// Points per frame; nil when no box is being dragged.
    let pull: CGVector?

    /// The view whose box is being dragged, so its Notch stays open while the pointer is pulled past it.
    @MainActor private static weak var active: Anchor?
    @MainActor static func holds(_ window: NSWindow) -> Bool {
        active?.window === window && NSEvent.pressedMouseButtons & 1 == 1
    }

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) {
        if pull != nil { Self.active = view } else if Self.active === view { Self.active = nil }
        view.pull = pull ?? .zero
    }

    final class Anchor: NSView {
        private var timer: Timer?
        var pull = CGVector.zero {
            didSet {
                if pull == .zero { stop() } else if timer == nil {
                    let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.step() } }
                    RunLoop.main.add(timer, forMode: .common) // also while the mouse is being tracked
                    self.timer = timer
                }
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewWillMove(toWindow newWindow: NSWindow?) { if newWindow == nil { stop() } }

        private func stop() { timer?.invalidate(); timer = nil }

        private func step() {
            guard NSEvent.pressedMouseButtons & 1 == 1 else { return stop() } // a drag that never reported its end
            guard let scroll = enclosingScrollView, let document = scroll.documentView else { return }
            let clip = scroll.contentView
            var origin = clip.bounds.origin
            origin.x = min(max(origin.x + pull.dx, 0), max(document.frame.width - clip.bounds.width, 0))
            origin.y = min(max(origin.y + (document.isFlipped ? pull.dy : -pull.dy), 0), max(document.frame.height - clip.bounds.height, 0))
            guard origin != clip.bounds.origin else { return } // at the end
            clip.setBoundsOrigin(origin)
            scroll.reflectScrolledClipView(clip)
        }
    }
}

/// Shared tile with Finder-like selection, keyboard-focus ring, hover feedback, native full-name tooltip, and AppKit drag bridge.
private struct FileTile<Menu: View>: View {
    @Environment(\.companionAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let url: URL?
    let name: String
    var pinned: Bool = false
    var selected = false
    var selectionFocused = true
    var focused = false
    var onRemove: (() -> Void)?
    var onSelect: (_ command: Bool, _ shift: Bool) -> Void
    var onDoubleClick: () -> Void
    var onRightClick: () -> Void
    var dragOut: (() -> Void)?
    @ViewBuilder let menu: Menu

    @State private var overTile = false
    @State private var overCross = false
    @State private var pressed = false

    private var hovering: Bool { overTile || overCross }

    var body: some View {
        let borderColor: Color = {
            if selected { return selectionFocused ? accent : .white.opacity(0.32) }
            if focused { return .white.opacity(0.65) }
            return .white.opacity(0.14)
        }()
        let borderWidth: CGFloat = selected ? (selectionFocused ? 2 : 1.5) : (focused ? 1.5 : 1)
        let selectionFill: Color = {
            if selected { return selectionFocused ? accent.opacity(0.16) : .white.opacity(0.07) }
            return .white.opacity(hovering && url != nil ? 0.08 : 0)
        }()

        let tile = VStack(spacing: 5) {
            FileThumb(url: url, side: 52, pinned: pinned)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: borderWidth)
                )
                .overlay {
                    if focused && !selected {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(accent.opacity(0.75), lineWidth: 1.5)
                            .padding(-2)
                    }
                }
            Text(name)
                .font(.system(size: 10, weight: selected && selectionFocused ? .semibold : .medium))
                .foregroundStyle(.white.opacity(selected ? (selectionFocused ? 0.95 : 0.72) : 0.72))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 70)
        }
        .frame(width: 74)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(selectionFill)
                .padding(.horizontal, -2)
                .padding(.vertical, -4)
        )
        .scaleEffect(reduceMotion ? 1 : (pressed ? 0.95 : (hovering && url != nil ? 1.04 : 1)))
        .opacity(url == nil ? 0.45 : (pressed ? 0.82 : 1))
        .animation(reduceMotion ? NotchMotion.micro(reduceMotion: true) : .spring(duration: 0.22), value: hovering)
        .animation(NotchMotion.micro(reduceMotion: reduceMotion), value: selected)
        .animation(NotchMotion.press, value: pressed)
        .contentShape(Rectangle())
        .onHover { overTile = $0 }
        .onDisappear { pressed = false; overTile = false; overCross = false }
        .help(url == nil ? "\(name) (missing)" : name)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(url == nil ? "\(name), missing" : name)
        .accessibilityAddTraits(selected ? [.isSelected] : [])

        tile
            .overlay {
                FileDragMouseView(
                    onHover: { overTile = $0 },
                    onPress: { pressed = $0 },
                    onSelect: onSelect,
                    onDoubleClick: onDoubleClick,
                    onRightClick: onRightClick,
                    onDrag: url != nil && dragOut != nil ? { event in
                        pressed = false
                        FileDrag.shared.withEvent(event) { dragOut?() }
                    } : nil
                )
            }
            .contextMenu { menu } // outside the AppKit overlay, which would otherwise cover it
            .overlay(alignment: .topTrailing) {
                if let onRemove, hovering {
                    Button(action: onRemove) {
                        Image(systemName: "xmark")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.white.opacity(overCross ? 1 : 0.85))
                            .frame(width: 17, height: 17)
                            .background(Circle().fill(Color(white: overCross ? 0.28 : 0.17)))
                            .overlay(Circle().strokeBorder(.white.opacity(0.14)))
                            .scaleEffect(!reduceMotion && overCross ? 1.15 : 1)
                    }
                    .buttonStyle(.tactile(.icon, destructive: true))
                    .onHover { overCross = $0 }
                    .animation(NotchMotion.micro(reduceMotion: reduceMotion), value: overCross)
                    .padding(.trailing, 5)
                    .offset(y: -6)
                    .accessibilityLabel("Remove \(name)")
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.5).combined(with: .opacity))
                }
            }
            .pointerCursor()
    }
}

/// Drags files out through AppKit with crisp Retina thumbnails (or native icons) and multi-item count badges.
/// Also tracks active shelf reorder source ID and keeps the Notch expanded during the entire drag session.
@MainActor
final class FileDrag: NSObject, NSDraggingSource {
    static let shared = FileDrag()
    private var onCommandDrop: (() -> Void)?
    private(set) var isDragging = false
    private(set) var activeShelfSourceId: String?
    private(set) var sourceDisplayID: UInt32?
    private var command = false
    private var lastMouseEvent: NSEvent?

    private override init() {
        super.init()
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged]) { [weak self] event in
            MainActor.assumeIsolated { self?.lastMouseEvent = event }
            return event
        }
    }

    func withEvent(_ event: NSEvent, _ body: () -> Void) {
        lastMouseEvent = event
        body()
    }

    func warmUp() {}

    func start(_ urls: [URL], shelfSourceId: String? = nil, onCommandDrop: @escaping () -> Void) {
        let current = NSApp.currentEvent
        let isMouse: (NSEvent?) -> Bool = {
            guard let t = $0?.type else { return false }
            return t == .leftMouseDown || t == .leftMouseDragged
        }
        guard !isDragging,
              !urls.isEmpty,
              let event = isMouse(lastMouseEvent) ? lastMouseEvent : (isMouse(current) ? current : nil),
              let view = event.window?.contentView else { return }

        isDragging = true
        activeShelfSourceId = shelfSourceId
        sourceDisplayID = view.window?.screen?.displayID
        command = event.modifierFlags.contains(.command)
        self.onCommandDrop = onCommandDrop

        let point = view.convert(event.locationInWindow, from: nil)
        let total = urls.count
        let visibleStackLimit = 4

        let items: [NSDraggingItem] = urls.enumerated().map { index, url in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let stackIndex = min(index, visibleStackLimit - 1)
            let offset = CGFloat(stackIndex) * 4

            if index < visibleStackLimit {
                let badge = (index == 0 && total > 1) ? total : nil
                let preview = FileThumbnailCache.shared.immediateDragPreview(for: url, maxSide: 58, badgeCount: badge)
                let frame = NSRect(
                    x: point.x - preview.size.width / 2 + offset,
                    y: point.y - preview.size.height / 2 - offset,
                    width: preview.size.width,
                    height: preview.size.height
                )
                item.setDraggingFrame(frame, contents: preview.image)
            } else {
                let frame = NSRect(x: point.x - 28 + offset, y: point.y - 28 - offset, width: 56, height: 56)
                item.setDraggingFrame(frame, contents: nil)
            }
            return item
        }

        let session = view.beginDraggingSession(with: items, event: event, source: self)
        session.draggingFormation = total > 1 ? .stack : .none
    }

    nonisolated func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        command = command || NSEvent.modifierFlags.contains(.command)
        return .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        isDragging = false
        activeShelfSourceId = nil
        sourceDisplayID = nil
        if !operation.isEmpty && command {
            onCommandDrop?()
        }
        onCommandDrop = nil
    }
}

/// AppKit mouse-event overlay for `FileTile` supporting single-click select, double-click open,
/// right-click selection preservation, and AppKit `NSDraggingSession` drag-out.
private struct FileDragMouseView: NSViewRepresentable {
    let onHover: (Bool) -> Void
    let onPress: (Bool) -> Void
    let onSelect: (_ command: Bool, _ shift: Bool) -> Void
    let onDoubleClick: () -> Void
    let onRightClick: () -> Void
    let onDrag: ((NSEvent) -> Void)?

    func makeNSView(context: Context) -> MouseView {
        let view = MouseView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: MouseView, context: Context) {
        view.onHover = onHover
        view.onPress = onPress
        view.onSelect = onSelect
        view.onDoubleClick = onDoubleClick
        view.onRightClick = onRightClick
        view.onDrag = onDrag
    }

    final class MouseView: NSView {
        var onHover: (Bool) -> Void = { _ in }
        var onPress: (Bool) -> Void = { _ in }
        var onSelect: (_ command: Bool, _ shift: Bool) -> Void = { _, _ in }
        var onDoubleClick: () -> Void = {}
        var onRightClick: () -> Void = {}
        var onDrag: ((NSEvent) -> Void)?
        private var trackingArea: NSTrackingArea?
        private var downPoint: NSPoint?
        private var downModifiers: NSEvent.ModifierFlags = []
        private var dragged = false

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea { removeTrackingArea(trackingArea) }
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
            addTrackingArea(area)
            trackingArea = area
        }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: HandCursor.cursor)
        }

        override func mouseEntered(with event: NSEvent) {
            super.mouseEntered(with: event)
            onHover(true)
        }

        override func mouseExited(with event: NSEvent) {
            super.mouseExited(with: event)
            onHover(false)
        }

        override func mouseDown(with event: NSEvent) {
            // A control-click is a right-click; AppKit leaves that to a view that handles its own clicks.
            if event.modifierFlags.contains(.control) { return rightMouseDown(with: event) }
            window?.makeKey()
            downPoint = event.locationInWindow
            downModifiers = event.modifierFlags
            dragged = false
            onPress(true)
        }

        override func rightMouseDown(with event: NSEvent) {
            window?.makeKey()
            onRightClick()
            super.rightMouseDown(with: event)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let downPoint, !dragged, let onDrag else { return }
            let dx = event.locationInWindow.x - downPoint.x
            let dy = event.locationInWindow.y - downPoint.y
            if hypot(dx, dy) >= 3 {
                dragged = true
                onPress(false)
                onDrag(event)
            }
        }

        override func mouseUp(with event: NSEvent) {
            guard downPoint != nil else { return } // the up of a control-click, which must not select again
            onPress(false)
            let wasDragged = dragged
            let cmd = downModifiers.contains(.command) || event.modifierFlags.contains(.command)
            let shift = downModifiers.contains(.shift) || event.modifierFlags.contains(.shift)
            downPoint = nil
            downModifiers = []
            dragged = false
            guard !wasDragged, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
            if event.clickCount >= 2 && !cmd && !shift {
                onDoubleClick()
            } else {
                onSelect(cmd, shift)
            }
        }
    }
}

/// A round icon button for the card headers.
private struct CardIcon: View {
    let symbol: String
    let help: String
    var destructive = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.65))
                .frame(width: 22, height: 22)
                .background(Circle().fill(.white.opacity(0.08)))
        }
        .buttonStyle(.tactile(.icon, destructive: destructive))
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Shared top header for the Shelf and Screenshots card.
private struct FilesCardHeader: View {
    var title: String? = nil
    var statusMessage: String? = nil
    let showActions: Bool
    let showExpand: Bool
    var showAdd: Bool = false
    let selectionCount: Int
    var allSelected: Bool = false
    let expanded: Bool
    var onAdd: (() -> Void)? = nil
    let onSelectAll: () -> Void
    let onRemove: () -> Void
    let onToggleExpand: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            if let title {
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.4)
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
            }
            if let statusMessage {
                Text(statusMessage)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(.white.opacity(0.14)))
                    .transition(.opacity)
            }
            Spacer(minLength: 0)
            if showActions && selectionCount > 0 {
                Text(selectionCount > 1 ? "\(selectionCount) selected" : "1 selected")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.55))
            }
            if showAdd, let onAdd {
                CardIcon(symbol: "plus", help: "Add files to shelf…", action: onAdd)
            }
            if showActions {
                CardIcon(
                    symbol: allSelected ? "checkmark.circle.fill" : "checkmark.circle",
                    help: allSelected ? "Deselect all" : "Select all (⌘A)",
                    action: onSelectAll
                )
                CardIcon(
                    symbol: "trash",
                    help: selectionCount == 0 ? "Clear unpinned items" : "Remove \(selectionCount) from Notch",
                    destructive: true,
                    action: onRemove
                )
            }
            if showExpand {
                CardIcon(
                    symbol: expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                    help: expanded ? "Minimize" : "Show all",
                    action: onToggleExpand
                )
            }
        }
        .frame(height: 22)
    }
}

private extension View {
    /// On the scrolling content: names the space the tiles' frames are in, reports where it sits in the card, and scrolls for the box.
    func tileContent(space: String, scroll: Binding<TileScroll>, box: SelectionBox?) -> some View {
        contentShape(Rectangle())
            .background(BoxScroller(pull: box?.pull(scroll.wrappedValue)))
            .coordinateSpace(name: space)
            .onGeometryChange(for: TileScroll.self) {
                TileScroll(origin: $0.frame(in: .named(space + "Card")).origin, visible: $0.bounds(of: .scrollView) ?? .zero)
            } action: { scroll.wrappedValue = $0 }
    }

    /// The selection box over a whole card, header and margins included: a drag from empty space draws it, a drag from
    /// a tile is the tile's own (it drags the file out), a click on empty space clears the selection. Pulled past the
    /// edge, it scrolls and goes on selecting.
    func selectableTiles<ID: Hashable>(
        space: String,
        items: [ID],
        frames: [ID: CGRect],
        scroll: TileScroll,
        selection: Binding<Set<ID>>,
        box: Binding<SelectionBox?>,
        accent: Color,
        onFocus: @escaping () -> Void,
        onEmptyTap: @escaping () -> Void
    ) -> some View {
        func select(_ box: SelectionBox) {
            selection.wrappedValue = Screenshots.touched(by: box.onContent(scroll), frames: frames.filter { items.contains($0.key) })
        }
        return contentShape(Rectangle())
            .coordinateSpace(name: space + "Card")
            .overlay {
                GeometryReader { card in
                    // Held inside the card's border, however far out the pointer goes. 7pt also clears its rounded corners
                    // (a clip here cut the box's own right and bottom edges off).
                    if let rect = box.wrappedValue?.inCard(scroll).intersection(CGRect(origin: .zero, size: card.size).insetBy(dx: 7, dy: 7)), !rect.isNull {
                        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
                        shape.fill(accent.opacity(0.15)).overlay(shape.strokeBorder(accent.opacity(0.7)))
                            .frame(width: rect.width, height: rect.height).offset(x: rect.minX, y: rect.minY)
                            .transition(.opacity)
                    }
                }
                .allowsHitTesting(false)
            }
            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(space + "Card"))
                .onChanged { drag in
                    if box.wrappedValue == nil { onFocus() }
                    var next = box.wrappedValue ?? SelectionBox(from: drag.startLocation, scroll: scroll)
                    next.pointer = drag.location
                    box.wrappedValue = next
                    select(next)
                }
                .onEnded { _ in
                    withAnimation(.easeOut(duration: 0.12)) { box.wrappedValue = nil }
                }, including: items.isEmpty ? .subviews : .all)
            .onChange(of: scroll) { if let box = box.wrappedValue { select(box) } } // the tiles moved under a still pointer
            .gesture(SpatialTapGesture(coordinateSpace: .named(space + "Card"))
                .onEnded { tap in
                    let point = CGPoint(x: tap.location.x - scroll.origin.x, y: tap.location.y - scroll.origin.y)
                    let hitTile = scroll.visible.contains(point) && items.contains { frames[$0]?.contains(point) == true }
                    if !hitTile { onEmptyTap() }
                })
    }
}

/// Shared native Finder-style context menu items for file URLs.
@MainActor @ViewBuilder
private func sharedFinderMenu(
    urls: [URL],
    isPinned: Bool,
    onQuickLook: @escaping () -> Void,
    onTogglePin: @escaping () -> Void,
    onRemove: @escaping () -> Void,
    onTrash: @escaping () -> Void
) -> some View {
    if !urls.isEmpty {
        Button { FileActions.open(urls) } label: {
            Label("Open", systemImage: "arrow.up.forward.app")
        }

        let apps = FileActions.openWithApps(for: urls)
        if !apps.isEmpty {
            Menu {
                ForEach(apps, id: \.self) { appURL in
                    let appName = appURL.deletingPathExtension().lastPathComponent
                    Button(appName) { FileActions.open(urls, withApp: appURL) }
                }
            } label: {
                Label("Open With", systemImage: "macwindow")
            }
        }

        Button(action: onQuickLook) {
            Label("Quick Look", systemImage: "eye")
        }

        Button { FileActions.revealInFinder(urls) } label: {
            Label("Reveal in Finder", systemImage: "folder")
        }

        Divider()

        Button { FileActions.copyFiles(urls) } label: {
            Label("Copy", systemImage: "doc.on.doc")
        }

        Button { FileActions.copyFilePaths(urls) } label: {
            Label(urls.count > 1 ? "Copy File Paths" : "Copy File Path", systemImage: "link")
        }

        Divider()

        Button { FileActions.share(urls) } label: {
            Label("Share…", systemImage: "square.and.arrow.up")
        }

        if FileActions.canAirDrop(urls) {
            Button { FileActions.airDrop(urls) } label: {
                Label("AirDrop", systemImage: "airplayaudio")
            }
        }

        Divider()
    }

    Button(action: onTogglePin) {
        Label(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin")
    }

    Button(action: onRemove) {
        Label("Remove from Shelf", systemImage: "xmark.circle")
    }

    if !urls.isEmpty {
        Button(role: .destructive, action: onTrash) {
            Label("Move to Trash", systemImage: "trash")
        }
    }
}

/// The persistent file shelf well: supports drop-in, drag-out, manual reordering, pinning, and Finder actions.
private struct ShelfWell: View {
    @Environment(\.companionAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: NotchModel
    let shelf: ShelfModel
    let lit: Bool
    @State private var frames: [String: CGRect] = [:]
    @State private var box: SelectionBox?
    @State private var scroll = TileScroll()
    @State private var reorderTargetId: String?

    private var expanded: Bool { model.shelfShowAll }
    private var isSectionFocused: Bool { model.activeFilesSection == .shelf }

    private func focusShelf() {
        model.activeFilesSection = .shelf
        NSApp.keyWindow?.makeKey()
    }

    private func remove(_ entries: [ShelfEntry]) {
        withAnimation(NotchMotion.springList(reduceMotion: reduceMotion)) {
            shelf.remove(entries)
        }
    }

    private func drag(from entry: ShelfEntry) {
        let picked = shelf.selection.selected.contains(entry.id)
            ? shelf.entries.filter { shelf.selection.selected.contains($0.id) }
            : [entry]
        let urls = picked.compactMap(\.url)
        guard !urls.isEmpty else { return }
        FileDrag.shared.start(urls, shelfSourceId: picked.count == 1 ? entry.id : nil) {
            remove(picked.filter { $0.url != nil })
        }
    }

    private func quickLook(startingAt entry: ShelfEntry) {
        let selectedURLs = shelf.selectedURLs
        let allURLs = shelf.entries.compactMap(\.url)
        guard !allURLs.isEmpty else { return }
        if selectedURLs.count > 1, shelf.selection.selected.contains(entry.id) {
            QuickLookCoordinator.shared.toggle(urls: selectedURLs, initialIndex: 0, from: NSApp.keyWindow) {}
        } else if let url = entry.url, let idx = allURLs.firstIndex(of: url) {
            QuickLookCoordinator.shared.toggle(urls: allURLs, initialIndex: idx, from: NSApp.keyWindow) {}
        }
    }

    private func tile(_ entry: ShelfEntry) -> some View {
        let ids = shelf.entries.map(\.id)
        let targetEntries: [ShelfEntry] = shelf.selection.selected.contains(entry.id)
            ? shelf.selectedEntries
            : [entry]
        let targetURLs = targetEntries.compactMap(\.url)
        let allPinned = targetEntries.allSatisfy(\.pinned)

        return FileTile(
            url: entry.url,
            name: entry.name,
            pinned: entry.pinned,
            selected: shelf.selection.selected.contains(entry.id),
            selectionFocused: isSectionFocused,
            focused: isSectionFocused && shelf.selection.focused == entry.id,
            onRemove: { remove([entry]) },
            onSelect: { cmd, shift in
                focusShelf()
                shelf.selection.click(id: entry.id, command: cmd, shift: shift, orderedIDs: ids)
            },
            onDoubleClick: {
                focusShelf()
                if let url = entry.url { FileActions.open([url]) }
            },
            onRightClick: {
                focusShelf()
                shelf.selection.rightClick(id: entry.id)
            },
            dragOut: { drag(from: entry) }
        ) {
            if entry.url == nil {
                Button { shelf.locateMissing(entry) } label: {
                    Label("Locate File…", systemImage: "magnifyingglass")
                }
                Divider()
            }
            sharedFinderMenu(
                urls: targetURLs,
                isPinned: allPinned,
                onQuickLook: { quickLook(startingAt: entry) },
                onTogglePin: { shelf.setPinned(targetEntries, pinned: !allPinned) },
                onRemove: { remove(targetEntries) },
                onTrash: { shelf.trash(targetEntries) }
            )
        }
        .overlay(alignment: landsAfter(entry) ? .trailing : .leading) {
            if reorderTargetId == entry.id, staysInGroup(entry) {
                Capsule()
                    .fill(accent)
                    .frame(width: 2.5, height: 48)
                    .offset(x: landsAfter(entry) ? 3 : -3)
                    .transition(.opacity)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: Binding(
            get: { reorderTargetId == entry.id },
            set: { targeted in
                if targeted, FileDrag.shared.activeShelfSourceId != nil {
                    reorderTargetId = entry.id
                } else if !targeted && reorderTargetId == entry.id {
                    reorderTargetId = nil
                }
            }
        )) { providers in
            if let sourceId = FileDrag.shared.activeShelfSourceId {
                withAnimation(NotchMotion.springList(reduceMotion: reduceMotion)) {
                    shelf.move(from: sourceId, to: entry.id)
                }
                reorderTargetId = nil
                return true
            }
            return handleExternalDrop(providers)
        }
        .id(entry.id)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("shelf")) } action: { frames[entry.id] = $0 }
        .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
    }

    /// A file dragged rightwards takes the target's place, so it ends up after it.
    private func landsAfter(_ target: ShelfEntry) -> Bool {
        let ids = shelf.entries.map(\.id)
        guard let source = FileDrag.shared.activeShelfSourceId, let from = ids.firstIndex(of: source), let to = ids.firstIndex(of: target.id) else { return false }
        return from < to
    }

    /// Pinned files stay in front, so a drop across that line lands at the group's edge, not at the target.
    private func staysInGroup(_ target: ShelfEntry) -> Bool {
        shelf.entries.first { $0.id == FileDrag.shared.activeShelfSourceId }?.pinned == target.pinned
    }

    private func handleExternalDrop(_ providers: [NSItemProvider]) -> Bool {
        guard providers.contains(where: { $0.hasItemConformingToTypeIdentifier("public.file-url") }) else { return false }
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { [shelf] url, _ in
                guard let url, url.isFileURL else { return }
                Task { @MainActor in shelf.add([url]) }
            }
        }
        return true
    }

    private var selectionBinding: Binding<Set<String>> {
        Binding(
            get: { shelf.selection.selected },
            set: { shelf.selection.selected = $0 }
        )
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        let entries = shelf.entries
        let ids = entries.map(\.id)

        let collapsedWidth = NotchLayout.filesContent.width - 216 - NotchLayout.gap
        VStack(alignment: .leading, spacing: 6) {
            if expanded || !entries.isEmpty {
                FilesCardHeader(
                    showActions: !entries.isEmpty,
                    showExpand: expanded || !entries.isEmpty,
                    showAdd: true,
                    selectionCount: shelf.selection.selected.count,
                    allSelected: shelf.selection.allSelected(ids),
                    expanded: expanded,
                    onAdd: { focusShelf(); shelf.pickFiles() },
                    onSelectAll: { focusShelf(); shelf.selection.toggleSelectAll(ids) },
                    onRemove: {
                        focusShelf()
                        if shelf.selection.selected.isEmpty {
                            withAnimation(NotchMotion.springList(reduceMotion: reduceMotion)) { shelf.removeUnpinned() }
                        } else {
                            remove(shelf.selectedEntries)
                        }
                    },
                    onToggleExpand: {
                        withAnimation(NotchMotion.page(reduceMotion: reduceMotion)) { model.shelfShowAll.toggle() }
                    }
                )
            }
            if entries.isEmpty {
                VStack(spacing: 5) {
                    Image(systemName: lit ? "arrow.down.circle.fill" : "arrow.down.to.line")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(lit ? accent : .white.opacity(0.35))
                        .symbolEffect(.bounce, value: reduceMotion ? false : lit)
                    Text(lit ? "Drop to keep it here" : "Drop files here")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(lit ? 1 : 0.4))
                    Button("Add Files…") {
                        focusShelf()
                        shelf.pickFiles()
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .buttonStyle(.plain)
                    .pointerCursor()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { focusShelf() }
                .transition(.opacity)
            } else if expanded {
                ScrollView(.vertical) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 74, maximum: 74), spacing: 4)], alignment: .leading, spacing: 4) {
                        ForEach(entries) { tile($0) }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .tileContent(space: "shelf", scroll: $scroll, box: box)
                }
                .scrollIndicators(.never)
                .transition(.opacity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 4) {
                            ForEach(entries) { tile($0) }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 10)
                        .frame(minWidth: 360, alignment: .leading)
                        .background(WheelScrollsSideways())
                        .tileContent(space: "shelf", scroll: $scroll, box: box)
                    }
                    .scrollIndicators(.never)
                    .onChange(of: entries.last?.id) { _, last in
                        if let last { withAnimation(NotchMotion.list(reduceMotion: reduceMotion)) { proxy.scrollTo(last, anchor: .trailing) } }
                    }
                    .onChange(of: shelf.selection.focused) { _, focused in
                        if let focused, isSectionFocused {
                            withAnimation(NotchMotion.list(reduceMotion: reduceMotion)) { proxy.scrollTo(focused) }
                        }
                    }
                }
                .mask(HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 10)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 10)
                })
                .transition(.opacity)
            }
        }
        .padding(10)
        .frame(width: expanded ? NotchLayout.filesContent.width : collapsedWidth, alignment: .topLeading)
        .frame(maxHeight: .infinity)
        .selectableTiles(
            space: "shelf",
            items: ids,
            frames: frames,
            scroll: scroll,
            selection: selectionBinding,
            box: $box,
            accent: accent,
            onFocus: focusShelf,
            onEmptyTap: {
                focusShelf()
                shelf.selection.clear()
            }
        )
        .background(shape.fill(accent.opacity(lit ? 0.14 : 0)))
        .overlay(shape.strokeBorder(lit ? accent.opacity(0.85) : (isSectionFocused ? accent.opacity(0.35) : .white.opacity(0.18)), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
        .animation(NotchMotion.springList(reduceMotion: reduceMotion), value: ids)
        .animation(NotchMotion.page(reduceMotion: reduceMotion), value: expanded)
        .animation(NotchMotion.micro(reduceMotion: reduceMotion), value: lit)
        .onDisappear {
            box = nil
            if !QuickLookCoordinator.shared.isOpen {
                shelf.selection.clear()
            }
        }
    }
}

/// Recent screenshots & screen recordings card beside the shelf (or expanded to full grid).
private struct ScreenshotsCard: View {
    @Environment(\.companionAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: NotchModel
    let shelf: ShelfModel
    let screenshots: ScreenshotModel
    @State private var frames: [URL: CGRect] = [:]
    @State private var box: SelectionBox?
    @State private var scroll = TileScroll()

    private var expanded: Bool { model.screenshotsShowAll }
    private var isSectionFocused: Bool { model.activeFilesSection == .screenshots }

    private func focusScreenshots() {
        model.activeFilesSection = .screenshots
        NSApp.keyWindow?.makeKey()
    }

    private func remove(_ urls: [URL]) {
        withAnimation(NotchMotion.springList(reduceMotion: reduceMotion)) {
            screenshots.remove(urls)
        }
    }

    private func drag(from url: URL) {
        let urls = screenshots.selection.selected.contains(url)
            ? screenshots.items.filter(screenshots.selection.selected.contains)
            : [url]
        FileDrag.shared.start(urls) { remove(urls) }
    }

    private func quickLook(startingAt url: URL) {
        let selected = screenshots.selectedURLs
        let items = screenshots.items
        guard !items.isEmpty else { return }
        if selected.count > 1, screenshots.selection.selected.contains(url) {
            QuickLookCoordinator.shared.toggle(urls: selected, initialIndex: 0, from: NSApp.keyWindow) {}
        } else if let idx = items.firstIndex(of: url) {
            QuickLookCoordinator.shared.toggle(urls: items, initialIndex: idx, from: NSApp.keyWindow) {}
        }
    }

    private func tile(_ url: URL) -> some View {
        let items = screenshots.items
        let targetURLs = screenshots.selection.selected.contains(url)
            ? screenshots.selectedURLs
            : [url]
        let allPinned = targetURLs.allSatisfy { screenshots.isPinned($0) }
        let singleImage = targetURLs.count == 1 && !Screenshots.isVideo(url)

        return FileTile(
            url: url,
            name: url.deletingPathExtension().lastPathComponent,
            pinned: screenshots.isPinned(url),
            selected: screenshots.selection.selected.contains(url),
            selectionFocused: isSectionFocused,
            focused: isSectionFocused && screenshots.selection.focused == url,
            onRemove: { remove([url]) },
            onSelect: { cmd, shift in
                focusScreenshots()
                screenshots.selection.click(id: url, command: cmd, shift: shift, orderedIDs: items)
            },
            onDoubleClick: {
                focusScreenshots()
                FileActions.open([url])
            },
            onRightClick: {
                focusScreenshots()
                screenshots.selection.rightClick(id: url)
            },
            dragOut: { drag(from: url) }
        ) {
            Button { FileActions.open(targetURLs) } label: {
                Label("Open", systemImage: "arrow.up.forward.app")
            }

            let apps = FileActions.openWithApps(for: targetURLs)
            if !apps.isEmpty {
                Menu {
                    ForEach(apps, id: \.self) { appURL in
                        let appName = appURL.deletingPathExtension().lastPathComponent
                        Button(appName) { FileActions.open(targetURLs, withApp: appURL) }
                    }
                } label: {
                    Label("Open With", systemImage: "macwindow")
                }
            }

            if singleImage {
                Button { screenshots.openInMarkup(url) } label: {
                    Label("Open in Markup", systemImage: "pencil.tip.crop.circle")
                }
            }

            Button { quickLook(startingAt: url) } label: {
                Label("Quick Look", systemImage: "eye")
            }

            Button { FileActions.revealInFinder(targetURLs) } label: {
                Label("Reveal in Finder", systemImage: "folder")
            }

            Divider()

            Button { shelf.add(targetURLs) } label: {
                Label("Add to Files", systemImage: "tray.and.arrow.down")
            }

            Button { FileActions.copyFiles(targetURLs) } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }

            if singleImage {
                Button { screenshots.copyAsImage(url) } label: {
                    Label("Copy as Image", systemImage: "photo")
                }
                Button { screenshots.extractTextOCR(url) } label: {
                    Label("Extract Text (OCR)", systemImage: "text.viewfinder")
                }
            }

            Button { FileActions.copyFilePaths(targetURLs) } label: {
                Label(targetURLs.count > 1 ? "Copy File Paths" : "Copy File Path", systemImage: "link")
            }

            if targetURLs.count == 1, screenshots.isClipboardCapture(url) {
                Button { screenshots.saveClipboardCapture(url) } label: {
                    Label("Save as File…", systemImage: "square.and.arrow.down")
                }
            }

            Divider()

            Button { FileActions.share(targetURLs) } label: {
                Label("Share…", systemImage: "square.and.arrow.up")
            }

            if FileActions.canAirDrop(targetURLs) {
                Button { FileActions.airDrop(targetURLs) } label: {
                    Label("AirDrop", systemImage: "airplayaudio")
                }
            }

            Divider()

            Button { screenshots.setPinned(targetURLs, pinned: !allPinned) } label: {
                Label(allPinned ? "Unpin" : "Pin", systemImage: allPinned ? "pin.slash" : "pin")
            }

            Button { remove(targetURLs) } label: {
                Label("Remove from History", systemImage: "xmark.circle")
            }

            Button(role: .destructive) { screenshots.trash(targetURLs) } label: {
                Label("Move to Trash", systemImage: "trash")
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("shots")) } action: { frames[url] = $0 }
        .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
    }

    private var selectionBinding: Binding<Set<URL>> {
        Binding(
            get: { screenshots.selection.selected },
            set: { screenshots.selection.selected = $0 }
        )
    }

    var body: some View {
        let items = screenshots.items
        VStack(alignment: .leading, spacing: 6) {
            FilesCardHeader(
                title: "SCREENSHOTS",
                statusMessage: screenshots.statusMessage,
                showActions: !screenshots.blocked && !items.isEmpty,
                showExpand: expanded || (!screenshots.blocked && !items.isEmpty),
                selectionCount: screenshots.selection.selected.count,
                allSelected: screenshots.selection.allSelected(items),
                expanded: expanded,
                onSelectAll: { focusScreenshots(); screenshots.selection.toggleSelectAll(items) },
                onRemove: {
                    focusScreenshots()
                    if screenshots.selection.selected.isEmpty {
                        withAnimation(NotchMotion.springList(reduceMotion: reduceMotion)) { screenshots.clearUnpinnedHistory() }
                    } else {
                        remove(screenshots.selectedURLs)
                    }
                },
                onToggleExpand: {
                    withAnimation(NotchMotion.page(reduceMotion: reduceMotion)) { model.screenshotsShowAll.toggle() }
                }
            )
            if screenshots.blocked {
                VStack(spacing: 8) {
                    Text("CatNotch can't open \(screenshots.folder?.lastPathComponent ?? "your screenshot folder")")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.5))
                        .multilineTextAlignment(.center)
                    Button { screenshots.askForAccess() } label: {
                        Text("Allow Access…")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(accent))
                    }
                    .buttonStyle(.tactile(.pill))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if items.isEmpty {
                Text("No screenshots yet")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.4))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { focusScreenshots() }
            } else if expanded {
                ScrollView(.vertical) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 74, maximum: 74), spacing: 4)], alignment: .leading, spacing: 4) {
                        ForEach(items, id: \.self) { tile($0) }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .tileContent(space: "shots", scroll: $scroll, box: box)
                }
                .animation(NotchMotion.springList(reduceMotion: reduceMotion), value: items)
                .scrollIndicators(.never)
                .transition(.opacity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 4) {
                            ForEach(items, id: \.self) { tile($0) }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 10)
                        .frame(minWidth: 196, alignment: .leading)
                        .background(WheelScrollsSideways())
                        .tileContent(space: "shots", scroll: $scroll, box: box)
                    }
                    .onChange(of: screenshots.selection.focused) { _, focused in
                        if let focused, isSectionFocused {
                            withAnimation(NotchMotion.list(reduceMotion: reduceMotion)) { proxy.scrollTo(focused) }
                        }
                    }
                }
                .animation(NotchMotion.springList(reduceMotion: reduceMotion), value: items)
                .scrollIndicators(.never)
                .transition(.opacity)
            }
        }
        .padding(10)
        .frame(width: expanded ? NotchLayout.filesContent.width : 216, alignment: .topLeading)
        .frame(maxHeight: .infinity)
        .selectableTiles(
            space: "shots",
            items: screenshots.blocked ? [] : items,
            frames: frames,
            scroll: scroll,
            selection: selectionBinding,
            box: $box,
            accent: accent,
            onFocus: focusScreenshots,
            onEmptyTap: {
                focusScreenshots()
                screenshots.selection.clear()
            }
        )
        .background {
            let card = RoundedRectangle(cornerRadius: 18, style: .continuous)
            card.fill(.white.opacity(0.06))
                .overlay(card.strokeBorder(isSectionFocused ? accent.opacity(0.4) : .white.opacity(0.1), lineWidth: isSectionFocused ? 1.5 : 1))
        }
        .animation(NotchMotion.page(reduceMotion: reduceMotion), value: expanded)
        .onDisappear {
            box = nil
            if !QuickLookCoordinator.shared.isOpen {
                screenshots.selection.clear()
            }
        }
    }
}

/// The Files view: the shelf you drop onto, and the screenshots.
struct FilesPage: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: NotchModel
    let shelf: ShelfModel
    let screenshots: ScreenshotModel
    /// A file is over the Notch, or being dragged toward it.
    let targeted: Bool

    var body: some View {
        let expanded = model.screenshotsShowAll || model.shelfShowAll
        let size = expanded ? NotchLayout.screenshotsContent : NotchLayout.filesContent
        HStack(spacing: NotchLayout.gap) {
            if !model.screenshotsShowAll {
                ShelfWell(model: model, shelf: shelf, lit: targeted)
                    .transition(.opacity)
            }
            if !model.shelfShowAll {
                ScreenshotsCard(model: model, shelf: shelf, screenshots: screenshots)
                    .transition(.opacity)
            }
        }
        .animation(NotchMotion.page(reduceMotion: reduceMotion), value: expanded)
        .frame(width: size.width, height: size.height)
        .onAppear {
            FileDrag.shared.warmUp()
            shelf.refresh()
            screenshots.refresh()
        }
        .onDisappear {
            if !QuickLookCoordinator.shared.isOpen {
                model.screenshotsShowAll = false
                model.shelfShowAll = false
                model.activeFilesSection = nil
            }
        }
    }
}
