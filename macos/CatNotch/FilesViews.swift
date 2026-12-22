import AppKit
import QuickLookThumbnailing
import SwiftUI
import CatNotchCore

/// A picture of the file itself where macOS has one (image, video frame, PDF page), else its icon.
private struct FileThumb: View {
    let url: URL?
    let side: CGFloat
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().scaledToFill() }
            else if let url { Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().scaledToFit() }
            else { Image(systemName: "questionmark.square.dashed").resizable().scaledToFit().foregroundStyle(.white.opacity(0.5)) }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .task(id: url) {
            guard let url else { image = nil; return }
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: side, height: side), scale: 2, representationTypes: .thumbnail)
            // The completion form: the async one returns a non-Sendable QLThumbnailRepresentation, which Xcode 16.4 rejects.
            image = await withCheckedContinuation { (done: CheckedContinuation<NSImage?, Never>) in
                QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { rep, _ in done.resume(returning: rep?.nsImage) }
            }
        }
    }
}

/// A mouse wheel only turns vertically, so a sideways row never moved for it (a trackpad sends sideways scrolls itself).
/// Placed inside a horizontal scroll view's content, it turns the wheel over that view into a sideways scroll.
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
            guard room > 0 else { return false } // all in view: nothing to move
            var origin = clip.bounds.origin
            origin.x = min(max(origin.x - delta * 12, 0), room)
            clip.setBoundsOrigin(origin)
            scroll.reflectScrolledClipView(clip)
            return true
        }
    }
}

/// A file you can open (click), drag into another app, and act on from its menu. A missing file shows dimmed and does nothing.
/// With `onRemove`, a cross on its corner appears on hover (the Electron shelf's chip) and grows when pointed at, like the tile.
private struct FileTile<Menu: View>: View {
    @Environment(\.companionAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let url: URL?
    let name: String
    var onRemove: (() -> Void)?
    var selected = false
    /// Command-click: toggles the tile in a selection instead of opening it.
    var onCommandClick: (() -> Void)?
    /// Starts an AppKit drag (several files, Command to remove); nil keeps the plain SwiftUI one file drag.
    var dragOut: (() -> Void)?
    @ViewBuilder let menu: Menu
    @State private var overTile = false
    @State private var overCross = false
    @State private var pressed = false

    private var hovering: Bool { overTile || overCross }

    var body: some View {
        let tile = VStack(spacing: 5) {
            FileThumb(url: url, side: 52)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(selected ? accent : .white.opacity(0.14), lineWidth: selected ? 2 : 1))
            Text(name).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                .lineLimit(1).truncationMode(.middle).frame(width: 70)
        }
        .frame(width: 74)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(hovering && url != nil ? 0.08 : 0)).padding(.horizontal, -2).padding(.vertical, -4))
        .scaleEffect(reduceMotion ? 1 : (pressed ? 0.95 : (hovering && url != nil ? 1.05 : 1)))
        .opacity(url == nil ? 0.4 : (pressed ? 0.80 : 1))
        .animation(reduceMotion ? NotchMotion.micro(reduceMotion: true) : .spring(duration: 0.25), value: hovering)
        .animation(NotchMotion.press, value: pressed)
        .contentShape(Rectangle())
        .onHover { overTile = $0 }
        .onDisappear { pressed = false; overTile = false; overCross = false }
        .help(url == nil ? "\(name) can't be found" : "\(name)\nClick to open, drag out to use it elsewhere"
              + (dragOut == nil ? "" : "\n⌘-click to select, ⌘-drag to take it off the Notch"))
        .contextMenu { menu }
        if let url {
            if let dragOut {
                tile
                    .overlay {
                        FileDragMouseView(
                            onHover: { overTile = $0 },
                            onPress: { pressed = $0 },
                            onTap: { cmd in
                                if let onCommandClick, cmd { onCommandClick() } else { NSWorkspace.shared.open(url) }
                            },
                            onDrag: { event in
                                pressed = false
                                FileDrag.shared.withEvent(event) { dragOut() }
                            }
                        )
                    }
                    .overlay(alignment: .topTrailing) {
                        if let onRemove, hovering {
                            Button(action: onRemove) {
                                Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.white.opacity(overCross ? 1 : 0.85))
                                    .frame(width: 17, height: 17).background(Circle().fill(Color(white: overCross ? 0.28 : 0.17)))
                                    .overlay(Circle().strokeBorder(.white.opacity(0.14)))
                                    .scaleEffect(!reduceMotion && overCross ? 1.15 : 1)
                            }
                            .buttonStyle(.tactile(.icon, destructive: true)).onHover { overCross = $0 }
                            .animation(NotchMotion.micro(reduceMotion: reduceMotion), value: overCross).padding(.trailing, 5).offset(y: -6).accessibilityLabel("Remove \(name)")
                            .transition(reduceMotion ? .opacity : .scale(scale: 0.5).combined(with: .opacity))
                        }
                    }
                    .pointerCursor()
            } else {
                tile
                    .onTapGesture {
                        if let onCommandClick, NSEvent.modifierFlags.contains(.command) { onCommandClick() } else { NSWorkspace.shared.open(url) }
                    }
                    .pointerCursor()
                    .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() } // the real file, so any app can take it
            }
        } else if let onCommandClick {
            tile.onTapGesture {
                if NSEvent.modifierFlags.contains(.command) { onCommandClick() }
            }
        } else {
            tile
        }
    }
}

/// The shelf, after the Electron one: a dashed well you drop onto, or with Show All the whole page as a grid.
/// Select with Command-click, Select All or a box dragged from empty space; selected ones drag out together,
/// and Command-drag or Remove takes them (or all) off the shelf without touching files on disk.
private struct ShelfWell: View {
    @Environment(\.companionAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let shelf: ShelfModel
    let lit: Bool
    @State private var selection: Set<String> = []
    @State private var frames: [String: CGRect] = [:]
    @State private var box: CGRect?

    private var expanded: Bool { shelf.showAll }

    private func remove(_ entries: [ShelfEntry]) {
        withAnimation(NotchMotion.springList(reduceMotion: reduceMotion)) { shelf.remove(entries) }
        selection.subtract(entries.map(\.id))
    }

    /// A selected tile takes the whole selection along; any other goes alone. Missing entries are skipped.
    private func drag(from entry: ShelfEntry) {
        let picked = selection.contains(entry.id) ? shelf.entries.filter { selection.contains($0.id) } : [entry]
        let urls = picked.compactMap(\.url)
        guard !urls.isEmpty else { return }
        FileDrag.shared.start(urls) { remove(picked.filter { $0.url != nil }) }
    }

    private func tile(_ entry: ShelfEntry) -> some View {
        FileTile(url: entry.url, name: entry.name, onRemove: { remove([entry]) },
                 selected: selection.contains(entry.id),
                 onCommandClick: { selection.formSymmetricDifference([entry.id]) },
                 dragOut: { drag(from: entry) }) {
            if let url = entry.url { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
            Button("Remove from Shelf") { remove([entry]) }
        }
        .id(entry.id)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("shelf")) } action: { frames[entry.id] = $0 }
        .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        let entries = shelf.entries
        let ids = entries.map(\.id)
        VStack(alignment: .leading, spacing: 6) {
            if expanded || !entries.isEmpty {
                FilesCardHeader(
                    showActions: !entries.isEmpty,
                    showExpand: expanded || !entries.isEmpty,
                    selectionCount: selection.count,
                    expanded: expanded,
                    onSelectAll: { selection = Set(ids) },
                    onRemove: { remove(selection.isEmpty ? entries : entries.filter { selection.contains($0.id) }) },
                    onToggleExpand: {
                        withAnimation(NotchMotion.page(reduceMotion: reduceMotion)) { shelf.showAll.toggle() }
                    }
                )
            }
            if entries.isEmpty {
                VStack(spacing: 5) {
                    Image(systemName: lit ? "arrow.down.circle.fill" : "arrow.down.to.line").font(.system(size: 18, weight: .medium))
                        .foregroundStyle(lit ? accent : .white.opacity(0.35)).symbolEffect(.bounce, value: reduceMotion ? false : lit)
                    Text(lit ? "Drop to keep it here" : "Drop files here").font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(lit ? 1 : 0.4))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity)
            } else if expanded {
                ScrollView(.vertical) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 74, maximum: 74), spacing: 4)], alignment: .leading, spacing: 4) {
                        ForEach(entries) { tile($0) }
                    }
                    .padding(.horizontal, 6).padding(.vertical, 10) // room for the cross, which sits past the thumbnail's corner
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .selectableTiles(space: "shelf", items: ids, frames: frames, selection: $selection, box: $box, accent: accent)
                }
                .scrollIndicators(.never)
                .transition(.opacity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 4) {
                            ForEach(entries) { tile($0) }
                        }
                        .padding(.horizontal, 6).padding(.vertical, 10) // room for the cross, which sits past the thumbnail's corner
                        .frame(minWidth: 360, alignment: .leading) // empty space past the last tile starts a box too
                        .background(WheelScrollsSideways())
                        .selectableTiles(space: "shelf", items: ids, frames: frames, selection: $selection, box: $box, accent: accent)
                    }
                    .scrollIndicators(.never)
                    .onChange(of: entries.last?.id) { _, last in
                        if let last { withAnimation(NotchMotion.list(reduceMotion: reduceMotion)) { proxy.scrollTo(last, anchor: .trailing) } }
                    }
                }
                .mask(HStack(spacing: 0) { // fades at the edges once there is more than fits
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 10)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 10)
                })
                .transition(.opacity)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(shape.fill(accent.opacity(lit ? 0.14 : 0)))
        // Grey dashes at rest, the accent while a file is on its way in.
        .overlay(shape.strokeBorder(lit ? accent.opacity(0.85) : .white.opacity(0.18), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
        .animation(NotchMotion.springList(reduceMotion: reduceMotion), value: ids)
        .animation(NotchMotion.swap(reduceMotion: reduceMotion), value: expanded)
        .animation(NotchMotion.micro(reduceMotion: reduceMotion), value: lit)
        .onChange(of: ids) { _, now in selection.formIntersection(now) }
        .onDisappear { selection = [] }
    }
}

/// Drags files out through AppKit: SwiftUI's drag carries one file and never says how the drop went.
/// Several files go at once; with Command held they leave the Notch after an accepted drop. The drag only ever offers a copy, so the user's files are never moved.
@MainActor final class FileDrag: NSObject, NSDraggingSource {
    static let shared = FileDrag()
    private var onCommandDrop: (() -> Void)?
    private(set) var isDragging = false
    private(set) var sourceDisplayID: UInt32?
    /// Command was down at the last look during the drag: letting go of it just before the drop still counts.
    private var command = false
    private var lastMouseEvent: NSEvent?

    private override init() {
        super.init()
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged]) { [weak self] event in
            MainActor.assumeIsolated { self?.lastMouseEvent = event }
            return event
        }
    }

    /// Runs `body` with an explicit AppKit mouse event so `beginDraggingSession` never depends on `NSApp.currentEvent`.
    func withEvent(_ event: NSEvent, _ body: () -> Void) {
        lastMouseEvent = event
        body()
    }

    /// Ensures the local mouse-event monitor is active before the user starts dragging a tile.
    func warmUp() {}

    /// From a SwiftUI drag gesture or AppKit `mouseDragged`: uses the live mouse event AppKit needs to start from.
    func start(_ urls: [URL], onCommandDrop: @escaping () -> Void) {
        let current = NSApp.currentEvent
        let isMouse: (NSEvent?) -> Bool = {
            guard let t = $0?.type else { return false }
            return t == .leftMouseDown || t == .leftMouseDragged
        }
        guard !isDragging,
              let event = isMouse(lastMouseEvent) ? lastMouseEvent : (isMouse(current) ? current : nil),
              let view = event.window?.contentView else { return }
        isDragging = true
        sourceDisplayID = view.window?.screen?.displayID
        command = event.modifierFlags.contains(.command)
        self.onCommandDrop = onCommandDrop
        let point = view.convert(event.locationInWindow, from: nil)
        let items = urls.enumerated().map { index, url in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL) // the real file, so any app can take it
            let offset = CGFloat(min(index, 4)) * 4 // a small fanned stack
            item.setDraggingFrame(NSRect(x: point.x - 24 + offset, y: point.y - 24 - offset, width: 48, height: 48),
                                  contents: NSWorkspace.shared.icon(forFile: url.path))
            return item
        }
        view.beginDraggingSession(with: items, event: event, source: self)
    }

    /// Command is a move key to AppKit, which makes copy-only apps (ChatGPT) refuse the drop: the mask is used as is.
    nonisolated func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        command = command || NSEvent.modifierFlags.contains(.command)
        return .copy // copy only: Cmd as a move modifier makes apps that only take copies (ChatGPT) reject the drop
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        isDragging = false
        sourceDisplayID = nil
        if !operation.isEmpty && command { onCommandDrop?() }
        onCommandDrop = nil
    }
}

/// AppKit mouse-event overlay for `FileTile` so dragging a file out starts `NSDraggingSession` directly from
/// `mouseDragged(with:)` without competing against SwiftUI's `ScrollView` or selection-box `DragGesture`.
private struct FileDragMouseView: NSViewRepresentable {
    let onHover: (Bool) -> Void
    let onPress: (Bool) -> Void
    let onTap: (Bool) -> Void
    let onDrag: (NSEvent) -> Void

    func makeNSView(context: Context) -> MouseView {
        let view = MouseView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: MouseView, context: Context) {
        view.onHover = onHover
        view.onPress = onPress
        view.onTap = onTap
        view.onDrag = onDrag
    }

    final class MouseView: NSView {
        var onHover: (Bool) -> Void = { _ in }
        var onPress: (Bool) -> Void = { _ in }
        var onTap: (Bool) -> Void = { _ in }
        var onDrag: (NSEvent) -> Void = { _ in }
        private var trackingArea: NSTrackingArea?
        private var downPoint: NSPoint?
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
            downPoint = event.locationInWindow
            dragged = false
            onPress(true)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let downPoint, !dragged else { return }
            let dx = event.locationInWindow.x - downPoint.x
            let dy = event.locationInWindow.y - downPoint.y
            if hypot(dx, dy) >= 3 {
                dragged = true
                onPress(false)
                onDrag(event)
            }
        }

        override func mouseUp(with event: NSEvent) {
            onPress(false)
            let wasDragged = dragged
            downPoint = nil
            dragged = false
            if !wasDragged, bounds.contains(convert(event.locationInWindow, from: nil)) {
                onTap(event.modifierFlags.contains(.command))
            }
        }
    }
}

/// A round icon button for the Screenshots card's header: the shelf's clear-all look, smaller.
private struct CardIcon: View {
    let symbol: String
    let help: String
    var destructive = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.65))
                .frame(width: 22, height: 22).background(Circle().fill(.white.opacity(0.08)))
        }
        .buttonStyle(.tactile(.icon, destructive: destructive)).help(help).accessibilityLabel(help)
    }
}

/// Shared top header for the Shelf and Screenshots card: title on the left, selection count and bulk/expand icons on the right.
private struct FilesCardHeader: View {
    var title: String? = nil
    let showActions: Bool
    let showExpand: Bool
    let selectionCount: Int
    let expanded: Bool
    let onSelectAll: () -> Void
    let onRemove: () -> Void
    let onToggleExpand: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            if let title {
                Text(title).font(.system(size: 10, weight: .semibold)).tracking(0.4).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
            }
            Spacer(minLength: 0)
            if showActions {
                if selectionCount > 0 {
                    Text("\(selectionCount)").font(.system(size: 10, weight: .semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.45))
                }
                CardIcon(symbol: "checkmark.circle", help: "Select all", action: onSelectAll)
                CardIcon(
                    symbol: "trash",
                    help: selectionCount == 0 ? "Remove all from the Notch" : "Remove \(selectionCount) from the Notch",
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
    /// The selection box over a row or grid of tiles: a drag from empty space draws it, a drag from a tile is the
    /// tile's own (it drags the file out), a click on empty space clears the selection.
    /// ponytail: the box selects what is in view, it does not scroll.
    func selectableTiles<ID: Hashable>(
        space: String,
        items: [ID],
        frames: [ID: CGRect],
        selection: Binding<Set<ID>>,
        box: Binding<CGRect?>,
        accent: Color
    ) -> some View {
        contentShape(Rectangle())
            .coordinateSpace(name: space)
            .overlay(alignment: .topLeading) {
                if let rect = box.wrappedValue {
                    Rectangle().fill(accent.opacity(0.15)).overlay(Rectangle().strokeBorder(accent.opacity(0.7)))
                        .frame(width: rect.width, height: rect.height).offset(x: rect.minX, y: rect.minY).allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(space))
                .onChanged { drag in
                    let next = CGRect(x: min(drag.startLocation.x, drag.location.x), y: min(drag.startLocation.y, drag.location.y),
                                      width: abs(drag.location.x - drag.startLocation.x), height: abs(drag.location.y - drag.startLocation.y))
                    box.wrappedValue = next
                    selection.wrappedValue = Screenshots.touched(by: next, frames: frames.filter { items.contains($0.key) })
                }
                .onEnded { _ in
                    withAnimation(.easeOut(duration: 0.12)) { box.wrappedValue = nil }
                })
            .onTapGesture { selection.wrappedValue = [] }
    }
}

/// Every screenshot, on a quiet card beside the shelf, or with Show All the whole page as a grid. Select with
/// Command-click, Select All or a box dragged from empty space; selected ones drag out together, and Remove takes
/// them (or all) off the card, never off the disk.
private struct ScreenshotsCard: View {
    @Environment(\.companionAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let shelf: ShelfModel
    let screenshots: ScreenshotModel
    @State private var selection: Set<URL> = []
    @State private var frames: [URL: CGRect] = [:]
    @State private var box: CGRect?

    private var expanded: Bool { screenshots.showAll }

    private func remove(_ urls: [URL]) {
        withAnimation(NotchMotion.springList(reduceMotion: reduceMotion)) { screenshots.remove(urls) }
        selection.subtract(urls)
    }

    /// A selected tile takes the whole selection along; any other goes alone.
    private func drag(from url: URL) {
        let urls = selection.contains(url) ? screenshots.items.filter(selection.contains) : [url]
        FileDrag.shared.start(urls) { remove(urls) }
    }

    private func tile(_ url: URL) -> some View {
        FileTile(url: url, name: url.deletingPathExtension().lastPathComponent, onRemove: { remove([url]) },
                 selected: selection.contains(url), onCommandClick: { selection.formSymmetricDifference([url]) },
                 dragOut: { drag(from: url) }) {
            Button("Keep on Shelf") { shelf.add([url]) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Remove from List") { remove([url]) }
            Button("Move to Trash", role: .destructive) { screenshots.trash(url) }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("shots")) } action: { frames[url] = $0 }
        .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
    }

    var body: some View {
        let items = screenshots.items
        VStack(alignment: .leading, spacing: 6) {
            FilesCardHeader(
                title: "SCREENSHOTS",
                showActions: !screenshots.blocked && !items.isEmpty,
                showExpand: expanded || (!screenshots.blocked && !items.isEmpty),
                selectionCount: selection.count,
                expanded: expanded,
                onSelectAll: { selection = Set(items) },
                onRemove: { remove(selection.isEmpty ? items : items.filter(selection.contains)) },
                onToggleExpand: {
                    withAnimation(NotchMotion.page(reduceMotion: reduceMotion)) { screenshots.showAll.toggle() }
                }
            )
            if screenshots.blocked {
                VStack(spacing: 8) {
                    Text("CatNotch can't open \(screenshots.folder?.lastPathComponent ?? "your screenshot folder")")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.5)).multilineTextAlignment(.center)
                    Button { screenshots.askForAccess() } label: {
                        Text("Allow Access…").font(.system(size: 11, weight: .semibold)).foregroundStyle(.black)
                            .padding(.horizontal, 12).padding(.vertical, 5).background(Capsule().fill(accent))
                    }
                    .buttonStyle(.tactile(.pill))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if items.isEmpty {
                Text("No screenshots yet").font(.system(size: 12)).foregroundStyle(.white.opacity(0.4))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if expanded {
                ScrollView(.vertical) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 74, maximum: 74), spacing: 4)], alignment: .leading, spacing: 4) {
                        ForEach(items, id: \.self) { tile($0) }
                    }
                    .padding(.horizontal, 6).padding(.vertical, 10) // room for the cross, which sits past the thumbnail's corner
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .selectableTiles(space: "shots", items: items, frames: frames, selection: $selection, box: $box, accent: accent)
                }
                .animation(NotchMotion.springList(reduceMotion: reduceMotion), value: items)
                .scrollIndicators(.never)
                .transition(.opacity)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 4) { // lazy: a Desktop can hold hundreds, each with a thumbnail to make
                        ForEach(items, id: \.self) { tile($0) }
                    }
                    .padding(.horizontal, 6).padding(.vertical, 10)
                    .frame(minWidth: 196, alignment: .leading) // empty space past the last tile starts a box too
                    .background(WheelScrollsSideways())
                    .selectableTiles(space: "shots", items: items, frames: frames, selection: $selection, box: $box, accent: accent)
                }
                .animation(NotchMotion.springList(reduceMotion: reduceMotion), value: items)
                .scrollIndicators(.never)
                .transition(.opacity)
            }
        }
        .padding(10)
        .frame(width: expanded ? NotchLayout.filesContent.width : 216, alignment: .topLeading).frame(maxHeight: .infinity)
        .background {
            let card = RoundedRectangle(cornerRadius: 18, style: .continuous)
            card.fill(.white.opacity(0.06)).overlay(card.strokeBorder(.white.opacity(0.1)))
        }
        .animation(NotchMotion.swap(reduceMotion: reduceMotion), value: expanded)
        .onChange(of: screenshots.items) { _, now in selection.formIntersection(now) } // gone files leave the count
        .onDisappear { selection = [] } // the Notch closed or another view opened
    }
}

/// The Files view: the shelf you drop onto, and the screenshots.
struct FilesPage: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let shelf: ShelfModel
    let screenshots: ScreenshotModel
    /// A file is over the Notch, or being dragged toward it.
    let targeted: Bool

    var body: some View {
        let expanded = screenshots.showAll || shelf.showAll
        let size = expanded ? NotchLayout.screenshotsContent : NotchLayout.filesContent
        HStack(spacing: NotchLayout.gap) {
            if !screenshots.showAll { ShelfWell(shelf: shelf, lit: targeted).transition(.opacity) } // Show All gives Screenshots the whole page
            if !shelf.showAll { ScreenshotsCard(shelf: shelf, screenshots: screenshots).transition(.opacity) } // Show All gives Shelf the whole page
        }
        .animation(NotchMotion.page(reduceMotion: reduceMotion), value: expanded)
        .frame(width: size.width, height: size.height)
        .onAppear { FileDrag.shared.warmUp(); shelf.refresh(); screenshots.refresh() }
        .onDisappear { screenshots.showAll = false; shelf.showAll = false } // the Notch closed or another page opened: back to the shelf
    }
}
