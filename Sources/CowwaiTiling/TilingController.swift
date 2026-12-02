import AppKit

public enum TilingChange: Equatable {
    case window(id: AnyHashable, frame: CGRect)
    case divider(TilingDivider, layout: TilingDividerLayout)
}

/// AppKit input and placement. Window discovery, frame access, and layout storage belong to the host.
@MainActor
public final class TilingController {
    private let focusedWindow: @MainActor () -> TilingWindow?
    private let dragTarget: @MainActor (CGPoint) -> TilingDragTarget?
    private let setFrame: @MainActor (AnyHashable, CGRect) -> CGRect?
    private let didApply: @MainActor (TilingChange) -> Void
    private let displays: @MainActor () -> [TilingDisplay]
    private let edgeDistance: CGFloat
    private let hotKeys = TilingHotKeyRegistry()
    private let mouseMonitor = TilingMouseMonitor()

    private var restoreFrames: [AnyHashable: CGRect] = [:]
    private var drag: TilingDragSession?
    private var pendingDrop: (id: UUID, target: TilingDragTarget, proposal: TilingDragSession.Proposal)?
    private var previewPanel: TilingPreviewPanel?

    /// `focusedWindow` and `dragTarget` return eligible windows. The drag resolver receives the
    /// mouse-down point in global AppKit coordinates and should hit-test a title bar or shared divider.
    /// `setFrame` revalidates the window ID, applies the frame without raising it, and synchronously
    /// returns the actual frame, or `nil` on failure. `didApply` receives readback for layout storage.
    public init(
        focusedWindow: @escaping @MainActor () -> TilingWindow?,
        dragTarget: @escaping @MainActor (CGPoint) -> TilingDragTarget?,
        setFrame: @escaping @MainActor (AnyHashable, CGRect) -> CGRect?,
        didApply: @escaping @MainActor (TilingChange) -> Void = { _ in },
        displays: (@MainActor () -> [TilingDisplay])? = nil,
        edgeDistance: CGFloat = 16
    ) {
        self.focusedWindow = focusedWindow
        self.dragTarget = dragTarget
        self.setFrame = setFrame
        self.didApply = didApply
        self.displays = displays ?? { TilingController.appKitDisplays() }
        self.edgeDistance = edgeDistance
    }

    deinit {
        let hotKeys = hotKeys
        let mouseMonitor = mouseMonitor
        let panel = previewPanel
        let release: @MainActor @Sendable () -> Void = {
            hotKeys.stop()
            mouseMonitor.stop()
            panel?.orderOut(nil)
        }
        if Thread.isMainThread {
            withMainRunLoop { release() }
        } else {
            DispatchQueue.main.async { release() }
        }
    }

    public static func appKitDisplays() -> [TilingDisplay] {
        NSScreen.screens.compactMap { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            return TilingDisplay(id: id.uint32Value, frame: screen.frame, visibleFrame: screen.visibleFrame)
        }
    }

    /// Replaces the registered global shortcuts. A failed update leaves the previous bindings active.
    /// Pass an empty dictionary to unregister the shortcuts.
    public func setHotKeys(_ bindings: [TilingHotKey: TilingAction]) throws {
        try hotKeys.set(bindings) { [weak self] action in self?.perform(action) }
    }

    /// Begins passive system-wide mouse monitoring. Call again after granting required input access.
    public func startDragMonitoring() throws {
        try mouseMonitor.start { [weak self] event in self?.handleMouse(event) }
    }

    public func stopDragMonitoring() {
        mouseMonitor.stop()
        cancelDrag()
    }

    public func stop() {
        stopDragMonitoring()
        hotKeys.stop()
    }

    /// Clears the preview and cancels a pending snap or divider adjustment.
    public func cancelDrag() {
        drag = nil
        pendingDrop = nil
        showPreview(nil)
    }

    /// Call when the host removes a window from its live registry.
    public func forgetWindow(_ id: AnyHashable) {
        restoreFrames.removeValue(forKey: id)
        if drag?.target.includes(windowID: id) == true || pendingDrop?.target.includes(windowID: id) == true {
            cancelDrag()
        }
    }

    /// Applies an action to the supplied snapshot or to the current focused window. Returns frame readback.
    @discardableResult
    public func perform(_ action: TilingAction, on window: TilingWindow? = nil) -> CGRect? {
        guard let window = window ?? focusedWindow(),
              let frame = TilingGeometry.frame(for: action, window: window, displays: displays(),
                                               restoreFrame: restoreFrames[window.id]) else { return nil }
        cancelDrag()
        return apply(frame, to: window, restoring: action == .restore)
    }

    /// Adjusts both panes and returns their actual shared geometry. On failure, attempts to restore the supplied frames.
    @discardableResult
    public func adjustDivider(_ divider: TilingDivider, to position: CGFloat,
                              using placement: TilingDividerPlacement) -> TilingDividerLayout? {
        guard let geometry = TilingDividerGeometry(divider),
              var proposal = geometry.layout(at: position), placement.isCurrent() else {
            placement.didReject(false)
            return nil
        }

        // Apply the shrinking pane first, so its actual size can bound the seam before the other pane grows.
        let shrinking: TilingDividerGeometry.Side = proposal.position < geometry.originalPosition ? .leading : .trailing
        let order = [shrinking, shrinking.opposite]
        let windows = order.map { geometry.window(on: $0) }
        let tolerance = TilingDividerGeometry.tolerance
        var committed = false
        defer {
            if !committed {
                for window in windows.reversed() {
                    if let current = placement.readFrames()[window.id],
                       !current.matchesTilingFrame(window.frame, tolerance: tolerance) {
                        _ = placement.setFrame(window.id, window.frame)
                    }
                }
                let restored = placement.readFrames()
                placement.didReject(windows.allSatisfy {
                    restored[$0.id]?.matchesTilingFrame($0.frame, tolerance: tolerance) == true
                })
            }
        }

        let initial = placement.readFrames()
        guard windows.allSatisfy({ initial[$0.id] != nil }) else { return nil }
        // Each pane can report a more constrained size than the host knew when the gesture started.
        retry: for _ in 0..<3 {
            for side in order {
                let requested = proposal.frame(for: side)
                guard placement.isCurrent(), let frame = placement.setFrame(geometry.window(on: side).id, requested),
                      frame.isTilingFrame else { return nil }
                if !frame.matchesTilingFrame(requested, tolerance: tolerance) {
                    guard let revised = geometry.layout(fitting: frame, on: side), revised.position != proposal.position
                    else { return nil }
                    proposal = revised
                    continue retry
                }
            }
            // Writing the second pane can change the first. Commit from one fresh observation of both.
            let actual = placement.readFrames()
            guard let leading = actual[divider.leading.id], let trailing = actual[divider.trailing.id],
                  let applied = geometry.appliedLayout(leading: leading, trailing: trailing),
                  placement.isCurrent(), placement.commit(applied) else { return nil }
            committed = true
            rememberFrame(of: divider.leading, afterApplying: leading)
            rememberFrame(of: divider.trailing, afterApplying: trailing)
            didApply(.divider(divider, layout: applied))
            return applied
        }
        return nil
    }

    private func handleMouse(_ event: TilingMouseEvent) {
        switch event {
        case .down(let point):
            cancelDrag()
            if let target = dragTarget(point) { drag = TilingDragSession(target: target, origin: point) }
        case .dragged(let point):
            guard var drag else { return }
            let previous = drag.preview
            drag.update(at: point, displays: displays(), edgeDistance: edgeDistance)
            self.drag = drag
            if previous != drag.preview { showPreview(drag.preview?.previewFrame) }
        case .up(let point):
            let completedDrag = drag
            cancelDrag()
            guard let completedDrag,
                  let proposal = completedDrag.drop(at: point, displays: displays(), edgeDistance: edgeDistance) else { return }
            let id = UUID()
            pendingDrop = (id, completedDrag.target, proposal)
            // Let AppKit finish native mouse tracking before changing a window frame.
            RunLoop.main.perform(inModes: [.default]) { [weak self] in
                withMainRunLoop { self?.commitDrop(id: id) }
            }
        case .cancelled:
            cancelDrag()
        }
    }

    private func commitDrop(id: UUID) {
        guard let drop = pendingDrop, drop.id == id else { return }
        pendingDrop = nil
        switch drop.proposal {
        case .snap(let window, let frame): _ = apply(frame, to: window)
        case .divider(let divider, let layout):
            guard case .divider(_, let placement?) = drop.target else { return }
            adjustDivider(divider, to: layout.position, using: placement)
        }
    }

    private func apply(_ frame: CGRect, to window: TilingWindow, restoring: Bool = false) -> CGRect? {
        guard let actual = setFrame(window.id, frame), actual.isTilingFrame else { return nil }
        if restoring {
            if actual.matchesTilingFrame(frame) { restoreFrames.removeValue(forKey: window.id) }
        } else {
            rememberFrame(of: window, afterApplying: actual)
        }
        didApply(.window(id: window.id, frame: actual))
        return actual
    }

    private func rememberFrame(of window: TilingWindow, afterApplying actual: CGRect) {
        if restoreFrames[window.id] == nil, !actual.matchesTilingFrame(window.frame) {
            restoreFrames[window.id] = window.frame
        }
    }

    private func showPreview(_ frame: CGRect?) {
        guard let frame else {
            if let previewPanel, previewPanel.isVisible { previewPanel.orderOut(nil) }
            return
        }
        let panel = previewPanel ?? TilingPreviewPanel()
        previewPanel = panel
        panel.setFrame(frame, display: true)
        if !panel.isVisible { panel.orderFrontRegardless() }
    }
}

private final class TilingPreviewPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        isOpaque = false
        hasShadow = false
        backgroundColor = .clear

        let view = NSView(frame: .zero)
        view.wantsLayer = true
        let accent = NSColor.controlAccentColor
        view.layer?.backgroundColor = accent.withAlphaComponent(0.22).cgColor
        view.layer?.borderColor = accent.withAlphaComponent(0.85).cgColor
        view.layer?.borderWidth = 2
        view.layer?.cornerRadius = 5
        contentView = view
    }
}
