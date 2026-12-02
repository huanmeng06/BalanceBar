import AppKit

@MainActor
protocol DashboardAboutHoverTarget: NSView {
    var hoverRect: NSRect { get }
    var isHoverEnabled: Bool { get }
    func applyHover(_ hovered: Bool)
}

class DashboardAboutHoverHost: NSStackView {
    private(set) var hoverController: DashboardAboutHoverController?
    private var hoverTrackingArea: NSTrackingArea?

    func installAboutHover() {
        let controller = DashboardAboutHoverController(host: self)
        hoverController = controller
        controller.install()
        updateTrackingAreas()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        hoverController?.connect(to: window)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard let hoverController else { return }
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let tracking = hoverController.makeTrackingArea(owner: self)
        addTrackingArea(tracking)
        hoverTrackingArea = tracking
        hoverController.refresh()
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        hoverController?.refresh()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        hoverController?.refresh()
    }

    override func mouseMoved(with event: NSEvent) {
        if let hoverController { hoverController.refresh() } else { super.mouseMoved(with: event) }
    }

    override func cursorUpdate(with event: NSEvent) {
        hoverController?.refresh()
        super.cursorUpdate(with: event)
    }

    override func layout() {
        super.layout()
        hoverController?.refreshAfterLayout()
    }
}

@MainActor
final class DashboardAboutHoverController: NSObject {
    private struct WeakTarget {
        weak var view: (any DashboardAboutHoverTarget)?
    }

    private weak var host: NSView?
    private var trackingArea: NSTrackingArea?
    private var targets: [WeakTarget] = []
    private var observers: [NSObjectProtocol] = []
    private var isLiveScrolling = false
    private var scrollIdleWork: DispatchWorkItem?
    private var lastClipOrigin: NSPoint?
    private var isResizing = false
    private var sheetIsOpening = false
    private var isRefreshing = false
    private weak var pressedTarget: (any DashboardAboutHoverTarget)?
    private(set) weak var hoveredTarget: (any DashboardAboutHoverTarget)?
    var pointerLocationForTesting: NSPoint?
    var appIsActiveForTesting: Bool?

    init(host: NSView) { self.host = host }

    deinit {
        scrollIdleWork?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    func install() {
        guard let host else { return }
        func registerButtons(in view: NSView) {
            if let button = view as? DashboardAboutActionButton, button.isHoverEnabled {
                button.hoverController = self
                targets.append(WeakTarget(view: button))
            }
            view.subviews.forEach(registerButtons)
        }
        registerButtons(in: host)
        connect(to: host.window)
    }

    func makeTrackingArea(owner: AnyObject) -> NSTrackingArea {
        NSTrackingArea(
            rect: .zero, options: [.inVisibleRect, .activeInActiveApp, .mouseEnteredAndExited, .mouseMoved, .cursorUpdate],
            owner: owner, userInfo: nil
        )
    }

    func updateTrackingArea() {
        guard let host else { return }
        if let trackingArea { host.removeTrackingArea(trackingArea) }
        let tracking = makeTrackingArea(owner: self)
        host.addTrackingArea(tracking)
        trackingArea = tracking
        refresh()
    }

    @objc(mouseEntered:) func mouseEntered(with event: NSEvent) {
        host?.mouseEntered(with: event)
        refresh()
    }

    @objc(mouseExited:) func mouseExited(with event: NSEvent) {
        host?.mouseExited(with: event)
        refresh()
    }

    @objc(mouseMoved:) func mouseMoved(with event: NSEvent) {
        refresh()
    }

    @objc(cursorUpdate:) func cursorUpdate(with event: NSEvent) {
        refresh()
        host?.cursorUpdate(with: event)
    }

    func connect(to window: NSWindow?) {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        scrollIdleWork?.cancel()
        scrollIdleWork = nil
        lastClipOrigin = nil
        isLiveScrolling = false
        isResizing = false
        sheetIsOpening = false
        pressedTarget = nil
        guard let window else {
            setTarget(nil)
            return
        }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                     NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            observe(name, window) { $0.refresh() }
        }
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            observe(name, NSApp) { $0.refresh() }
        }
        observe(NSWindow.willBeginSheetNotification, window) {
            $0.sheetIsOpening = true
            $0.refresh()
        }
        observe(NSWindow.didEndSheetNotification, window) {
            $0.sheetIsOpening = false
            $0.refresh()
        }
        observe(NSWindow.willStartLiveResizeNotification, window) {
            $0.isResizing = true
            $0.refresh()
        }
        observe(NSWindow.didEndLiveResizeNotification, window) {
            $0.isResizing = false
            $0.refresh()
        }
        if let scroll = host?.enclosingScrollView {
            let clip = scroll.contentView
            clip.postsBoundsChangedNotifications = true
            lastClipOrigin = clip.bounds.origin
            observe(NSView.boundsDidChangeNotification, clip) { [weak clip] controller in
                guard let origin = clip?.bounds.origin, origin != controller.lastClipOrigin else { return }
                controller.lastClipOrigin = origin
                controller.waitForScrollIdle()
            }
            observe(NSScrollView.willStartLiveScrollNotification, scroll) {
                $0.isLiveScrolling = true
                $0.refresh()
            }
            observe(NSScrollView.didEndLiveScrollNotification, scroll) {
                $0.isLiveScrolling = false
                $0.waitForScrollIdle()
            }
        }
        refresh()
    }

    private func observe(_ name: Notification.Name, _ object: AnyObject, action: @escaping (DashboardAboutHoverController) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            guard let self else { return }
            action(self)
        })
    }

    private func waitForScrollIdle() {
        scrollIdleWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.scrollIdleWork = nil
            self?.refresh()
        }
        scrollIdleWork = work
        refresh()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    func beginPress(on target: any DashboardAboutHoverTarget) {
        pressedTarget = target
        refresh()
    }

    func endPress(on target: any DashboardAboutHoverTarget) {
        if pressedTarget === target { pressedTarget = nil }
        refresh()
    }

    func refreshAfterLayout() {
        guard let host, let window = host.window else { return }
        let point = pointerLocationForTesting ?? window.mouseLocationOutsideOfEventStream
        if hoveredTarget != nil || host.visibleRect.contains(host.convert(point, from: nil)) { refresh() }
    }

    func refresh() {
        // Updating an attributed link can invalidate layout during a target change.
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        guard let host, let window = host.window, window.isKeyWindow,
              appIsActiveForTesting ?? NSApp.isActive,
              window.attachedSheet == nil, !sheetIsOpening,
              !window.inLiveResize, !isResizing, !isLiveScrolling, scrollIdleWork == nil,
              NSEvent.pressedMouseButtons == 0 || pressedTarget != nil || pointerLocationForTesting != nil,
              let content = window.contentView else {
            setTarget(nil)
            return
        }
        let point = pointerLocationForTesting ?? window.mouseLocationOutsideOfEventStream
        let contentPoint = content.superview?.convert(point, from: nil) ?? point
        guard let hit = content.hitTest(contentPoint), hit === host || hit.isDescendant(of: host) else {
            setTarget(nil)
            return
        }
        let target = targets.lazy.compactMap(\.view).first { target in
            target.isHoverEnabled && !target.isHiddenOrHasHiddenAncestor
                && (self.pressedTarget == nil || self.pressedTarget === target)
                && target.hoverRect.intersection(target.visibleRect).contains(target.convert(point, from: nil))
        }
        setTarget(target)
    }

    private func setTarget(_ target: (any DashboardAboutHoverTarget)?) {
        guard hoveredTarget !== target else { return }
        let previous = hoveredTarget
        hoveredTarget = target
        previous?.applyHover(false)
        target?.applyHover(true)
    }
}
