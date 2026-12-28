import AppKit
import Combine
import SwiftUI

@main struct PanelPerformanceTests {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("bist-perf-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let suite = "bist.perf-tests.\(UUID())"
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }

        let delegate = AppDelegate(state: PanelState(preferences: preferences))
        delegate.store = AppStore(directory: directory, demo: false)
        let labels = delegate.store.labels
        precondition(labels.count >= 3, "Default labels provide multi-tag fixture")
        precondition(delegate.store.addTask(title: "Multi-tag task", labelIDs: [labels[2].id, labels[0].id], horizon: .shortTerm))
        for index in 1..<40 {
            precondition(delegate.store.addTask(title: "Task \(index)", horizon: index < 15 ? .shortTerm : .longerTerm))
        }
        delegate.preview = PreviewPanelController(store: delegate.store)
        delegate.positionURL = directory.appendingPathComponent("panel-position.json")
        delegate.panel = FloatingPanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        let host = GlassHostingView(rootView: BistView(store: delegate.store, state: delegate.state, directory: directory))
        host.sizingOptions = []
        let surface = PanelTransitionSurface(host: host)
        delegate.panel.contentView = surface
        delegate.state.resize = { [weak delegate] expanded, animated in delegate?.position(expanded, animated: animated) }
        delegate.installEventMonitor()
        defer { delegate.removeEventMonitor() }
        delegate.state.setExpanded(true, animated: false)
        delegate.panel.makeKeyAndOrderFront(nil)
        defer { delegate.panel.orderOut(nil) }

        func pump(_ seconds: TimeInterval = 0.05) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }
        pump(0.25)
        host.layoutSubtreeIfNeeded()

        var checks = 0
        func expect(_ condition: Bool, _ message: String) {
            precondition(condition, message)
            checks += 1
        }
        func dispatchThroughEventQueue(_ event: NSEvent) {
            NSApp.postEvent(event, atStart: true)
            while let next = NSApp.nextEvent(matching: .any, until: nil, inMode: .default, dequeue: true) {
                NSApp.sendEvent(next)
            }
        }
        func ensureKeyWindow() {
            let deadline = Date(timeIntervalSinceNow: 2.0)
            while !delegate.panel.isKeyWindow && Date() < deadline {
                delegate.panel.makeKeyAndOrderFront(nil)
                while let next = NSApp.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 0.01), inMode: .default, dequeue: true) {
                    NSApp.sendEvent(next)
                }
            }
            expect(delegate.panel.isKeyWindow, "Test panel must become key window")
        }
        func mouseEvent(_ type: NSEvent.EventType, windowPoint: CGPoint, eventNumber: Int = 0) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: windowPoint, modifierFlags: [],
                               timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: delegate.panel.windowNumber, context: nil,
                               eventNumber: eventNumber, clickCount: 1, pressure: 1)!
        }
        func keyEvent(code: UInt16, characters: String = "a") -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                             timestamp: ProcessInfo.processInfo.systemUptime,
                             windowNumber: delegate.panel.windowNumber, context: nil,
                             characters: characters, charactersIgnoringModifiers: characters,
                             isARepeat: false, keyCode: code)!
        }
        ensureKeyWindow()

        // 1. Expanded window dragging via real NSEvents must not publish PanelState.objectWillChange
        //    or retain an offscreen CAShapeLayer mask at rest.
        while NSApp.nextEvent(matching: .any, until: nil, inMode: .default, dequeue: true) != nil {}
        delegate.state.pointerDown()
        var stateChanges = 0
        let stateToken = delegate.state.objectWillChange.sink { stateChanges += 1 }
        defer { stateToken.cancel() }

        var panelEventsReceived: [NSEvent] = []
        delegate.panel.onSendEvent = { panelEventsReceived.append($0) }
        defer { delegate.panel.onSendEvent = nil }

        let dragRect = delegate.state.focusContext.interactionRegions.first(where: { $0.kind == .drag })!.rect
        let dragRegionPoint = CGPoint(x: dragRect.midX, y: delegate.panel.frame.height - dragRect.midY)
        let initialOrigin = delegate.panel.frame.origin
        let dragEventBase = 9000
        panelEventsReceived.removeAll()
        dispatchThroughEventQueue(mouseEvent(.leftMouseDown, windowPoint: dragRegionPoint, eventNumber: dragEventBase))
        let dragStart = CFAbsoluteTimeGetCurrent()
        for step in 1...120 {
            let delta = CGFloat(step % 40) + 1
            let nextWindowPoint = CGPoint(x: dragRegionPoint.x - delta, y: dragRegionPoint.y - delta)
            dispatchThroughEventQueue(mouseEvent(.leftMouseDragged, windowPoint: nextWindowPoint, eventNumber: dragEventBase + step))
        }
        let dragElapsedMs = (CFAbsoluteTimeGetCurrent() - dragStart) * 1000
        dispatchThroughEventQueue(mouseEvent(.leftMouseUp, windowPoint: dragRegionPoint, eventNumber: dragEventBase + 121))
        let leakedDrag = panelEventsReceived.filter {
            [.leftMouseDown, .leftMouseDragged, .leftMouseUp].contains($0.type) && $0.eventNumber >= dragEventBase
        }
        expect(leakedDrag.isEmpty,
               "Consumed header drag events must not reach FloatingPanel.sendEvent (got \(leakedDrag.map(\.type.rawValue)))")
        expect(delegate.panel.frame.origin != initialOrigin, "Expanded window drag moved the window")
        expect(stateChanges == 0, "Expanded window drag on the same display must not emit PanelState.objectWillChange (got \(stateChanges))")
        delegate.position(true, animated: false)

        // Verify Escape and mid-transition typing are also consumed by the real local monitor.
        ensureKeyWindow()
        panelEventsReceived.removeAll()
        delegate.state.isTransitioning = true
        dispatchThroughEventQueue(keyEvent(code: 0, characters: "a"))
        delegate.state.isTransitioning = false
        expect(!panelEventsReceived.contains(where: { $0.type == .keyDown && $0.keyCode == 0 }),
               "Mid-transition regular key must be consumed by the local monitor")
        ensureKeyWindow()
        panelEventsReceived.removeAll()
        dispatchThroughEventQueue(keyEvent(code: 53, characters: "\u{1b}"))
        expect(!panelEventsReceived.contains(where: { $0.type == .keyDown && $0.keyCode == 53 }) && !delegate.state.expanded,
               "Escape must be consumed by the local monitor and collapse the panel")
        delegate.state.setExpanded(true, animated: false)
        pump(0.05)
        ensureKeyWindow()

        let contentLayerMasks = surface.subviews.compactMap { $0.layer?.mask }
        expect(contentLayerMasks.isEmpty, "Settled panel surface must use cornerRadius clipping instead of an offscreen CAShapeLayer mask")

        // 2. Real pointer clicks and regular keystrokes must not broadcast BistFocusContext.objectWillChange,
        //    and Tab must still restore the ring even after a shortcut/button clears focusContext.
        while NSApp.nextEvent(matching: .any, until: nil, inMode: .default, dequeue: true) != nil {}
        delegate.state.pointerDown()
        var focusContextChanges = 0
        let focusToken = delegate.state.focusContext.objectWillChange.sink { focusContextChanges += 1 }
        let nonTextPoint = CGPoint(x: 80, y: 200)
        for _ in 0..<20 {
            dispatchThroughEventQueue(mouseEvent(.leftMouseDown, windowPoint: nonTextPoint))
            dispatchThroughEventQueue(keyEvent(code: 0, characters: "a"))
        }
        focusToken.cancel()
        expect(focusContextChanges == 0, "Pointer clicks and regular keystrokes must not invalidate all buttons via BistFocusContext (got \(focusContextChanges))")

        dispatchThroughEventQueue(keyEvent(code: 48, characters: "\t"))
        expect(delegate.state.focusContext.keyboardNavigation, "Tab activates keyboard navigation ring")
        // Simulate a button/shortcut clearing focusContext while focusPolicy stays true.
        delegate.state.focusContext.keyboardNavigation = false
        dispatchThroughEventQueue(keyEvent(code: 48, characters: "\t"))
        expect(delegate.state.focusContext.keyboardNavigation, "Tab resyncs keyboard navigation ring even when policy remained true")
        dispatchThroughEventQueue(mouseEvent(.leftMouseDown, windowPoint: nonTextPoint))
        expect(!delegate.state.focusContext.keyboardNavigation, "Pointer click clears keyboard navigation ring")

        // 3. Clicking away before focusing the "Add a task" composer must keep focus on the first click/request.
        delegate.state.focusContext.dismissTextEntry()
        pump(0.05)
        delegate.state.focusAddToken += 1
        // How long focus takes depends on the machine. That it stays does not.
        let focusDeadline = Date(timeIntervalSinceNow: 2)
        while !(delegate.panel.firstResponder is NSTextView), Date() < focusDeadline { pump(0.01) }
        pump(0.1)
        expect(delegate.panel.firstResponder is NSTextView,
               "Add-task composer must keep focus on the first focus after a prior click-away dismissal")
        delegate.state.focusContext.dismissTextEntry()
        pump(0.05)

        // 4. Multi-tag rows must keep store.labels order rather than append order.
        let ordered = ActiveChecklist.labels(for: delegate.store.tasks.first!, from: labels)
        expect(ordered.map(\.id) == [labels[0].id, labels[2].id],
               "Multi-tag row must preserve store label order (\(labels[0].name), \(labels[2].name))")

        // 5. Unchanged BobotStore.refresh() must not publish objectWillChange every 2 seconds.
        let bobot = BobotStore(directory: directory)
        var bobotChanges = 0
        let bobotToken = bobot.objectWillChange.sink { bobotChanges += 1 }
        defer { bobotToken.cancel() }
        for _ in 0..<10 { bobot.refresh() }
        expect(bobotChanges == 0, "Idle BobotStore.refresh() must not emit objectWillChange (got \(bobotChanges))")

        // 6. Real pumped scroll turns with 40 tasks must share one window exclusion scan per turn
        //    rather than scanning the entire view hierarchy for every row button.
        func findScrollViews(_ view: NSView) -> [NSScrollView] {
            (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(findScrollViews)
        }
        let scroll = findScrollViews(host).first!
        let doc = scroll.documentView!
        let maxY = max(0, doc.frame.height - scroll.contentView.bounds.height)
        pump(0.02)
        BistCursorMetrics.exclusionScanCount = 0
        let scrollStart = CFAbsoluteTimeGetCurrent()
        let scrollSteps = 20
        var synchronousScrollScans = 0
        for step in 1...scrollSteps {
            let y = maxY * CGFloat(step) / CGFloat(scrollSteps)
            let beforeStep = BistCursorMetrics.exclusionScanCount
            scroll.contentView.scroll(to: CGPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
            host.layoutSubtreeIfNeeded()
            delegate.panel.resetCursorRects()
            let stepScans = BistCursorMetrics.exclusionScanCount - beforeStep
            expect(stepScans <= 1, "Single scroll turn must run at most 1 shared exclusion scan across all buttons (got \(stepScans))")
            synchronousScrollScans += stepScans
            // Flush the per-turn DispatchQueue.main.async cache cleanup between frames.
            pump(0.002)
        }
        let scrollElapsedMs = (CFAbsoluteTimeGetCurrent() - scrollStart) * 1000
        expect(synchronousScrollScans >= 1 && synchronousScrollScans <= scrollSteps,
               "Shared exclusion cache must scan once per active scroll turn rather than per button (1...\(scrollSteps), got \(synchronousScrollScans))")

        // 7. Navigating into task details and back to the task list preserves responsiveness.
        let navStart = CFAbsoluteTimeGetCurrent()
        let firstTaskID = delegate.store.tasks.first!.id
        delegate.state.detailID = firstTaskID
        pump(0.05)
        delegate.state.detailID = nil
        pump(0.05)
        let navElapsedMs = (CFAbsoluteTimeGetCurrent() - navStart) * 1000
        expect(findScrollViews(host).first != nil, "Returning from task details restores task list")

        print("PASS: \(checks) panel performance and zero-churn checks (drag=\(String(format: "%.2f", dragElapsedMs))ms, scroll=\(String(format: "%.2f", scrollElapsedMs))ms, nav=\(String(format: "%.2f", navElapsedMs))ms, scans=\(BistCursorMetrics.exclusionScanCount))")
    }
}
