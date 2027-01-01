import Combine
import AppKit
import SwiftUI

enum PanelTab { static let overview = 3 }

final class PanelState: ObservableObject {
    @Published private(set) var corner = CornerInteraction()
    @Published var cornerHighlighted = false
    var expanded: Bool {
        get { corner.isExpanded }
        set { if newValue { corner.activate() } else { corner.collapse() } }
    }
    func setHovered(_ value: Bool) {
        guard corner.isHovered != value else { return }
        cornerHighlighted = value && !isTransitioning
        if value { corner.pointerEntered() } else { corner.pointerExited() }
        hoverChanged?(value)
    }
    let focusContext = BistFocusContext()
    @Published var focusPolicy = ButtonFocusPolicy() {
        didSet {
            if focusContext.keyboardNavigation != focusPolicy.keyboardNavigation {
                focusContext.keyboardNavigation = focusPolicy.keyboardNavigation
            }
        }
    }
    var keyboardNavigation: Bool { focusPolicy.keyboardNavigation }
    func pointerDown() {
        if focusPolicy.keyboardNavigation { focusPolicy.pointerDown() }
        if focusContext.keyboardNavigation { focusContext.keyboardNavigation = false }
    }
    func keyDown(code: UInt16) {
        var policy = focusPolicy
        policy.keyDown(code: code)
        if policy != focusPolicy {
            focusPolicy = policy
        } else if policy.keyboardNavigation != focusContext.keyboardNavigation {
            focusContext.keyboardNavigation = policy.keyboardNavigation
        }
    }
    @Published var isTransitioning = false
    @Published var reveal: Double = 0
    @Published var openSize = CornerLayout.expandedSize
    private(set) var preferredOpenSize = CornerLayout.expandedSize
    func rememberOpenSize(_ size: CGSize) {
        guard size.width.isFinite, size.height.isFinite,
              size.width >= CornerLayout.minimumExpandedSize.width,
              size.height >= CornerLayout.minimumExpandedSize.height else { return }
        preferredOpenSize = size
        preferences.set([Double(size.width), Double(size.height)], forKey: "panelExpandedSize")
    }
    @Published var selectedTab = 0
    @Published var focusAddToken = 0
    @Published var detailID: UUID?
    @Published var showSessionForm = false
    @Published var showInbox = false
    @Published var showAgentResults = false
    @Published var showSettings = false
    @Published var projectForm: ProjectFormMode?
    @Published var showLearn = false
    /// Nil shows everything. The choice survives a relaunch.
    @Published private(set) var selectedProject: UUID?
    let stage = PageStage()
    /// Pass the clicked card's place and the page grows out of it.
    func selectProject(_ id: UUID?, from spot: PageStage.Spot? = nil) {
        closePages()
        guard selectedProject != id else { return }
        stage.willSelect(id, from: selectedProject, tab: selectedTab, spot: spot)
        selectedProject = id
        preferences.set(id?.uuidString, forKey: "selectedProject")
    }
    func moveProject(_ step: Int, among ids: [UUID]) {
        let all: [UUID?] = [nil] + ids
        let index = all.firstIndex(of: selectedProject) ?? 0
        selectProject(all[min(all.count - 1, max(0, index + step))])
    }
    /// The project rail needs room, so a panel saved at the old width opens wider once.
    func widenForProjects() {
        guard !preferences.bool(forKey: "widenedForProjects") else { return }
        preferences.set(true, forKey: "widenedForProjects")
        if preferredOpenSize.width < CornerLayout.expandedSize.width {
            rememberOpenSize(CGSize(width: CornerLayout.expandedSize.width, height: max(preferredOpenSize.height, CornerLayout.expandedSize.height)))
        }
    }
    @Published var notice: String?
    private let preferences: UserDefaults
    @Published var appearanceMode: BistAppearance {
        didSet {
            preferences.set(appearanceMode.rawValue, forKey: "panelAppearance")
            NSApp.appearance = appearanceMode.nativeAppearance
        }
    }
    func resetAppearance() {
        appearanceMode = .system; transparency = 0.5; opaque = false; reduced = false
    }
    @Published var transparency: Double {
        didSet { preferences.set(transparency, forKey: "panelTransparency") }
    }
    @Published var opaque: Bool {
        didSet { preferences.set(opaque, forKey: "opaquePanel") }
    }
    @Published var reduced: Bool {
        didSet { preferences.set(reduced, forKey: "reducedMotion") }
    }
    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        if let size = preferences.array(forKey: "panelExpandedSize") as? [Double], size.count == 2,
           size.allSatisfy({ $0.isFinite }),
           size[0] >= CornerLayout.minimumExpandedSize.width,
           size[1] >= CornerLayout.minimumExpandedSize.height {
            preferredOpenSize = CGSize(width: size[0], height: size[1])
        }
        selectedProject = preferences.string(forKey: "selectedProject").flatMap(UUID.init(uuidString:))
        appearanceMode = BistAppearance(rawValue: preferences.string(forKey: "panelAppearance") ?? "") ?? .system
        transparency = preferences.object(forKey: "panelTransparency")
            .map { _ in min(1, max(0, preferences.double(forKey: "panelTransparency"))) } ?? 0.5
        opaque = ProcessInfo.processInfo.arguments.contains("--opaque") || preferences.bool(forKey: "opaquePanel")
        reduced = ProcessInfo.processInfo.arguments.contains("--reduced-motion") || preferences.bool(forKey: "reducedMotion")
    }
    var resize: ((Bool, Bool) -> Void)?
    var hoverChanged: ((Bool) -> Void)?
    var syncPreviewPreferences: ((Bool) -> Void)?
    /// Set by the panel. Saves text still being typed, false if some can’t be.
    var saveDrafts: (() -> Bool)?
    var syncSurfaceAppearance: ((Double, Bool) -> Void)?
    func selectTab(_ index: Int) {
        closePages()
        stage.willSelectTab(index, from: selectedTab)
        selectedTab = index
    }
    /// Pages that sit on top of the current tab.
    private func closePages() {
        detailID = nil; showSessionForm = false; showInbox = false; showAgentResults = false; showSettings = false
        projectForm = nil; showLearn = false
    }
    func openSettings(animated: Bool = true) {
        setExpanded(true, animated: animated)
        showSettings = true
    }
    func toggleSettings() {
        if showSettings { showSettings = false } else { openSettings() }
    }
    func toggle() { setExpanded(!expanded) }
    func setExpanded(_ value: Bool, animated: Bool = true) {
        closePages()
        cornerHighlighted = false
        expanded = value; resize?(value, animated)
    }
    func dismiss(animated: Bool = true) {
        if showLearn { showLearn = false }
        else if projectForm != nil { projectForm = nil }
        else if showSettings { showSettings = false }
        else if detailID != nil { detailID = nil }
        else if showSessionForm { showSessionForm = false }
        else if showInbox { showInbox = false }
        else if showAgentResults { showAgentResults = false }
        else { setExpanded(false, animated: animated) }
    }
}

final class FloatingPanel: NSPanel {
    private var synchronizingTextInput = false
    private var caretRefreshPending = false
    override var contentView: NSView? {
        didSet {
            contentView?.superview?.wantsLayer = true
            setSheetClipping(attachedSheet != nil)
        }
    }
    private func setSheetClipping(_ active: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentView?.superview?.layer?.cornerRadius = active ? CornerLayout.cornerRadius : 0
        contentView?.superview?.layer?.masksToBounds = active
        CATransaction.commit()
    }
    @objc private func sheetVisibilityChanged(_ notification: Notification) {
        setSheetClipping(notification.name == NSWindow.willBeginSheetNotification)
    }
    override init(contentRect: NSRect, styleMask style: NSWindow.StyleMask, backing backingStoreType: NSWindow.BackingStoreType, defer flag: Bool) {
        // A floating utility must be able to take keyboard focus while app
        // activation is still pending. An activating borderless panel can
        // receive the first text click without ever becoming key on cold launch.
        super.init(contentRect: contentRect, styleMask: style.union(.nonactivatingPanel), backing: backingStoreType, defer: flag)
        for name in [NSWindow.willBeginSheetNotification, NSWindow.didEndSheetNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(sheetVisibilityChanged(_:)), name: name, object: self)
        }
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var ownsKeyboard: Bool { isKeyWindow && NSApp.keyWindow === self }

    override func becomeKey() {
        super.becomeKey()
        refreshTextInsertionPoint()
        // Activation can complete after the mouse event has assigned its editor.
        // Re-read the current responder; never restore an earlier field or range.
        scheduleCaretRefresh()
    }

    @discardableResult
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let previous = firstResponder
        let accepted = super.makeFirstResponder(responder)
        if accepted, firstResponder !== previous, firstResponder is NSTextView {
            scheduleCaretRefresh()
        }
        return accepted
    }

    private func scheduleCaretRefresh() {
        guard !caretRefreshPending else { return }
        caretRefreshPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.refreshTextInsertionPoint()
            self.caretRefreshPending = false
        }
    }

    #if BIST_TESTING
    var onSendEvent: ((NSEvent) -> Void)?
    #endif

    override func sendEvent(_ event: NSEvent) {
        #if BIST_TESTING
        onSendEvent?(event)
        #endif
        super.sendEvent(event)
        if event.type == .leftMouseDown { refreshTextInsertionPoint() }
    }

    func refreshTextInsertionPoint() {
        guard !synchronizingTextInput, ownsKeyboard, let editor = firstResponder as? NSTextView,
              editor.window === self, editor.isEditable,
              editor.selectedRange().length == 0, !editor.hasMarkedText() else { return }
        // The first field editor can create its input context during mouse
        // tracking, before AppKit's next window update registers that context.
        // Restarting the blink timer alone does not activate the new context.
        synchronizingTextInput = true
        defer { synchronizingTextInput = false }
        NSApp.updateWindows()
        guard ownsKeyboard, firstResponder === editor,
              editor.window === self, editor.isEditable,
              editor.selectedRange().length == 0, !editor.hasMarkedText() else { return }
        guard editor.shouldDrawInsertionPoint else {
            scheduleCaretRefresh()
            return
        }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            editor.insertionPointColor = NSColor(accent)
        }
        editor.updateInsertionPointStateAndRestartTimer(true)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var panel: FloatingPanel!
    var statusItem: NSStatusItem!
    let state: PanelState
    init(state: PanelState = PanelState()) { self.state = state; super.init() }
    var store: AppStore!
    var projects: ProjectStore?
    var preview: PreviewPanelController!
    private var archivedTasks: AnyCancellable?
    var monitor: Any?
    var screenObserver: NSObjectProtocol?
    private(set) var transitionGeneration: UInt64 = 0
    private var transitionTarget: Bool?
    private var transitionPress: CGPoint?
    var surface: PanelTransitionSurface? { panel?.contentView as? PanelTransitionSurface }
    var reduceWindowMotion = false
    var compactOrigin: CGPoint?
    var compactDrag: CompactDrag?
    var draggingExpanded = false
    var positionURL: URL!
    private var updatingPanelFrame = false
    private let noteFocus = NoteFocusHandoff<NoteEditor.NoteTextView>()

    private func updateResizeLimits(visibleFrame: CGRect) {
        let available = CornerLayout.frame(expanded: true, visibleFrame: visibleFrame,
            expandedSize: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)).size
        let minSize = CGSize(width: min(CornerLayout.minimumExpandedSize.width, available.width),
                             height: min(CornerLayout.minimumExpandedSize.height, available.height))
        if panel.minSize != minSize { panel.minSize = minSize }
        if panel.maxSize != available { panel.maxSize = available }
    }

    func windowDidResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === panel,
              state.expanded, !state.isTransitioning, !updatingPanelFrame else { return }
        let size = panel.frame.size
        let previousSize = state.openSize
        let preferred = state.preferredOpenSize
        if state.openSize != size { state.openSize = size }
        state.rememberOpenSize(CGSize(width: size.width == previousSize.width ? preferred.width : size.width,
                                      height: size.height == previousSize.height ? preferred.height : size.height))
        surface?.frame = CGRect(origin: .zero, size: size)
        surface?.settle(rect: CGRect(origin: .zero, size: size), contentSize: size)
        compactOrigin = CGPoint(x: panel.frame.maxX - CornerLayout.compactSize.width,
                                y: panel.frame.maxY - CornerLayout.compactSize.height)
        if let screen = panel.screen {
            preview.reposition(anchor: CornerLayout.frame(expanded: false, visibleFrame: screen.visibleFrame,
                                                         compactOrigin: compactOrigin!), visibleFrame: screen.visibleFrame)
        }
        panel.invalidateShadow()
    }

    func windowDidEndLiveResize(_ notification: Notification) { savePosition() }

    func screen(for point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) } ?? panel?.screen ?? NSScreen.main
    }

    func savePosition() {
        guard store != nil, store.prepareForAuxiliaryWrite(), let origin = compactOrigin,
              let data = try? JSONEncoder().encode([Double(origin.x), Double(origin.y)]) else { return }
        try? data.write(to: positionURL, options: .atomic)
    }

    func updateDraggedFrame(_ origin: CGPoint, pointer: CGPoint) {
        guard let screen = screen(for: pointer) else { return }
        let frame = CornerLayout.windowAligned(CornerLayout.dragFrame(expanded: draggingExpanded, origin: origin,
                                                                       visibleFrame: screen.visibleFrame, expandedSize: state.preferredOpenSize))
        applyDraggedFrame(frame, visibleFrame: screen.visibleFrame)
    }

    func applyDraggedFrame(_ frame: CGRect, visibleFrame: CGRect) {
        updatingPanelFrame = true
        defer { updatingPanelFrame = false }
        if draggingExpanded && state.openSize != frame.size { state.openSize = frame.size }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if panel.frame.size == frame.size {
            if panel.frame.origin != frame.origin {
                panel.setFrameOrigin(frame.origin)
            }
        } else {
            panel.setFrame(frame, display: false)
        }
        let bounds = CGRect(origin: .zero, size: frame.size)
        let contentSize = draggingExpanded ? frame.size : state.openSize
        if let surface, surface.presentationRect != bounds || surface.contentSize != contentSize {
            surface.frame = bounds
            surface.settle(rect: bounds, contentSize: contentSize)
        }
        CATransaction.commit()
        if draggingExpanded { updateResizeLimits(visibleFrame: visibleFrame) }
        compactOrigin = draggingExpanded
            ? CGPoint(x: frame.maxX - CornerLayout.compactSize.width, y: frame.maxY - CornerLayout.compactSize.height)
            : frame.origin
        let anchor = CornerLayout.frame(expanded: false, visibleFrame: visibleFrame, compactOrigin: compactOrigin!)
        preview.reposition(anchor: anchor, visibleFrame: visibleFrame)
    }

    func handleCompactPointer(_ event: NSEvent) -> Bool {
        guard let eventWindow = event.window else { return false }
        let pointer = eventWindow.convertPoint(toScreen: event.locationInWindow)
        if event.type == .leftMouseDown {
            guard event.window === panel else { return false }
            if state.isTransitioning {
                let visible = surface?.presentationRect.offsetBy(dx: panel.frame.minX, dy: panel.frame.minY) ?? panel.frame
                let corner = CGRect(x: visible.maxX - 48, y: visible.maxY - 48, width: 48, height: 48).insetBy(dx: 2, dy: 2)
                transitionPress = corner.contains(pointer) ? pointer : nil
                // A press never cancels or snaps an in-flight transition.
                return true
            }
            if state.expanded {
                // Leave the native edge band available to AppKit, including
                // the top edge where the header also supports window dragging.
                guard panel.frame.insetBy(dx: 6, dy: 6).contains(pointer) else { return false }
                guard state.focusContext.contains(.drag, point: event.locationInWindow, in: panel) else { return false }
            } else {
                guard panel.frame.insetBy(dx: 2, dy: 2).contains(pointer) else { return false }
            }
            draggingExpanded = state.expanded
            compactDrag = CompactDrag(pointer: pointer, origin: panel.frame.origin)
            return true
        }
        if let press = transitionPress {
            if event.type == .leftMouseUp {
                transitionPress = nil
                if hypot(pointer.x - press.x, pointer.y - press.y) < 4 { state.toggle() }
                return true
            }
            if event.type == .leftMouseDragged {
                guard hypot(pointer.x - press.x, pointer.y - press.y) >= 4 else { return true }
                transitionPress = nil
                draggingExpanded = state.expanded
                position(state.expanded)
                compactDrag = CompactDrag(pointer: press, origin: panel.frame.origin)
            }
        }
        guard var drag = compactDrag else { return false }
        if event.type == .leftMouseDragged || event.type == .leftMouseUp {
            if let origin = drag.update(pointer: pointer) {
                if !draggingExpanded { preview.cancel() }
                updateDraggedFrame(origin, pointer: pointer)
            }
            if event.type == .leftMouseUp {
                compactDrag = nil
                if drag.moved { savePosition() }
                else if !draggingExpanded && panel.frame.contains(pointer) { state.toggle() }
            } else { compactDrag = drag }
            return true
        }
        return false
    }

    private var noteIsInteractive: Bool {
        state.expanded && !state.isTransitioning && state.selectedTab == 2 && state.detailID == nil &&
        !state.showSettings && !state.showInbox && !state.showAgentResults && !state.showSessionForm &&
        state.projectForm == nil && !state.showLearn &&
        !state.focusContext.hasPresentedPicker && panel.isVisible && panel.attachedSheet == nil
    }

    private func rememberNoteFocus() {
        guard let editor = panel?.firstResponder as? NoteEditor.NoteTextView, noteIsInteractive,
              NSApp.keyWindow == nil || NSApp.keyWindow === panel else { return }
        noteFocus.pending = editor
    }

    private func resumeNoteFocus(activating: Bool = false) {
        guard let panel, let editor = noteFocus.resume(isKey: panel.ownsKeyboard, requestKey: {
            if activating && NSApp.isActive { panel.makeKey() }
        }, canFocus: { editor in
            noteIsInteractive && (NSApp.keyWindow == nil || NSApp.keyWindow === panel) &&
            editor.window === panel && editor.isEditable && !editor.isHiddenOrHasHiddenAncestor && !editor.visibleRect.isEmpty &&
            (panel.firstResponder === editor || !(panel.firstResponder is NSText || panel.firstResponder is NSControl))
        }) else { return }
        if panel.firstResponder !== editor { panel.makeFirstResponder(editor) }
    }

    func applicationWillResignActive(_ notification: Notification) { rememberNoteFocus() }

    func windowDidResignKey(_ notification: Notification) {
        if notification.object as? NSWindow === panel { rememberNoteFocus() }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard notification.object as? NSWindow === panel, noteFocus.pending != nil else { return }
        if panel.ownsKeyboard {
            resumeNoteFocus()
        } else {
            DispatchQueue.main.async { [weak self] in self?.resumeNoteFocus() }
        }
    }

    func focusForPointer(_ event: NSEvent) {
        guard event.type == .leftMouseDown else { return }
        noteFocus.pending = nil
        guard event.window === panel, state.expanded, !state.isTransitioning else { return }
        if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
        if !panel.ownsKeyboard { panel.makeKeyAndOrderFront(nil) }
        guard !state.focusContext.hasPresentedPicker else { return }
        if noteIsInteractive, let root = panel.contentView, let container = root.superview,
           let editor = root.hitTest(container.convert(event.locationInWindow, from: nil)) as? NoteEditor.NoteTextView,
           editor.isEditable {
            if panel.firstResponder !== editor { panel.makeFirstResponder(editor) }
            if !panel.ownsKeyboard || !NSApp.isActive { noteFocus.pending = editor }
            return
        }
        if state.focusContext.contains(.text, point: event.locationInWindow, in: panel) { return }
        state.focusContext.dismissTextEntry()
        if panel.firstResponder != nil && panel.firstResponder !== panel { panel.makeFirstResponder(nil) }
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        resumeNoteFocus(activating: true)
        panel?.refreshTextInsertionPoint()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = state.appearanceMode.nativeAppearance
        let args = ProcessInfo.processInfo.arguments
        store = AppStore(demo: args.contains("--demo"))
        let directory = store.directory
        positionURL = directory.appendingPathComponent("panel-position.json")
        if let data = try? Data(contentsOf: positionURL),
           let values = try? JSONDecoder().decode([Double].self, from: data),
           values.count == 2, values.allSatisfy({ $0.isFinite }) {
            compactOrigin = CGPoint(x: values[0], y: values[1])
        }
        let projects = ProjectStore(store: store, directory: directory)
        self.projects = projects
        preview = PreviewPanelController(store: store)
        archivedTasks = projects.objectWillChange
            .debounce(for: .milliseconds(50), scheduler: DispatchQueue.main)
            .prepend(())
            .sink { [weak self, weak projects] in
                guard let projects else { return }
                self?.preview.hidden = Set(projects.store.tasks.filter { projects.isArchived($0) }.map(\.id))
            }
        state.hoverChanged = { [weak self] inside in self?.preview.cornerHoverChanged(inside) }
        state.syncPreviewPreferences = { [weak self] motion in
            guard let self else { return }
            self.preview.reducedMotion = motion
            self.reduceWindowMotion = motion
            if motion && self.state.isTransitioning { self.position(self.state.expanded) }
        }
        panel = FloatingPanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        panel.title = "bist"
        panel.isFloatingPanel = true; panel.level = .floating
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.hidesOnDeactivate = false; panel.becomesKeyOnlyIfNeeded = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovable = false; panel.animationBehavior = .none
        panel.acceptsMouseMovedEvents = true
        let host = GlassHostingView(rootView: BistView(store: store, state: state, directory: directory, projects: projects))
        // AppKit owns the fixed corner geometry; child scroll content must not resize the window.
        host.sizingOptions = []
        host.wantsLayer = true; host.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = PanelTransitionSurface(host: host)
        state.syncSurfaceAppearance = { [weak self] transparency, opaque in
            self?.surface?.updateAppearance(transparency: transparency, opaque: opaque)
        }
        state.resize = { [weak self] expanded, animated in self?.position(expanded, animated: animated) }
        state.expanded = args.contains("--expanded") || args.contains("--demo") || args.contains("--sessions")
        state.selectedTab = args.contains("--sessions") ? 1 : PanelTab.overview
        state.widenForProjects()
        QASnapshot.start { [weak self] in self?.panel }
        position(state.expanded)
        panel.orderFrontRegardless()
        let mainMenu = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit bist", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appMenuItem = NSMenuItem(); appMenuItem.submenu = appMenu; mainMenu.addItem(appMenuItem)
        let editMenu = NSMenu(title: "Edit")
        for (title, action, key) in [("Undo", "undo:", "z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
            editMenu.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
        }
        let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: ""); editItem.submenu = editMenu; mainMenu.addItem(editItem)
        NSApp.mainMenu = mainMenu
        statusItem = NSStatusBar.system.statusItem(withLength: 35)
        statusItem.button?.title = "bist"
        statusItem.button?.font = .systemFont(ofSize: 12, weight: .semibold)
        statusItem.button?.target = self; statusItem.button?.action = #selector(togglePanel)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        installEventMonitor()
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }; self.position(self.state.expanded)
            }
        }
    }

    /// Text typed in the last moment saves first. If some of it can't, ask.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let tasksSaved = state.saveDrafts?() ?? true
        let projectsSaved = projects?.flush() ?? true
        guard !tasksSaved || !projectsSaved else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = tasksSaved ? "Project changes aren’t saved"
            : projectsSaved ? "Some task text isn’t saved" : "Task text and project changes aren’t saved"
        alert.informativeText = [
            tasksSaved ? nil : "A task has an empty name, an unfinished link, or changed somewhere else while you were editing.",
            projectsSaved ? nil : "bist couldn’t write to its data folder. Your latest project notes or goals would be lost."
        ].compactMap { $0 }.joined(separator: "\n\n")
        alert.addButton(withTitle: "Keep editing")
        alert.addButton(withTitle: "Quit anyway")
        NSApp.activate(ignoringOtherApps: true)
        alert.window.level = .modalPanel
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
    func applicationWillTerminate(_ notification: Notification) { projects?.shutdown() }

    func installEventMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self else { return event }
            return self.handleEvent(event)
        }
    }

    func removeEventMonitor() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    func handleEvent(_ event: NSEvent) -> NSEvent? {
        focusForPointer(event)
        if handleCompactPointer(event) {
            state.pointerDown()
            return nil
        }
        if event.type != .keyDown {
            if event.type == .leftMouseDown || event.type == .rightMouseDown || event.type == .otherMouseDown {
                state.pointerDown()
            }
            return event
        }
        if noteFocus.pending != nil, (event.window ?? NSApp.keyWindow) === panel {
            if event.keyCode == 48 || event.keyCode == 53 { noteFocus.pending = nil }
            else if panel.ownsKeyboard { resumeNoteFocus() }
        }
        if !event.modifierFlags.contains(.command),
           let editor = (event.window ?? NSApp.keyWindow)?.firstResponder as? NSTextView, editor.hasMarkedText() {
            return event
        }
        // Keep hidden/partly revealed fields from receiving typed input or
        // Tab. Command navigation and Escape still settle immediately.
        if state.isTransitioning && !event.modifierFlags.contains(.command) && event.keyCode != 53 { return nil }
        state.keyDown(code: event.keyCode)
        guard panel.isKeyWindow else { return event }
        if event.keyCode == 53 {
            // Let a child picker consume Escape before the panel navigation does.
            if state.focusContext.hasPresentedPicker { return event }
            if !preview.handleEscape() { state.dismiss(animated: false) }
            return nil
        }
        if state.expanded, event.modifierFlags.intersection([.command, .control, .option, .shift]) == [.command, .control],
           event.keyCode == 125 || event.keyCode == 126 {
            state.moveProject(event.keyCode == 125 ? 1 : -1, among: projects?.projects.map(\.id) ?? store.labels.map(\.id))
            return nil
        }
        if event.modifierFlags.contains(.command) {
            switch event.charactersIgnoringModifiers {
            case ",": state.openSettings(animated: false); return nil
            case "n": state.selectedTab = 0; state.setExpanded(true, animated: false); state.focusAddToken += 1; return nil
            case "a": if let editor = panel.firstResponder as? NSText { editor.selectAll(nil); return nil }
            case "v", "V":
                if event.modifierFlags.intersection([.command, .control, .option, .shift, .function]) == .command,
                   panel.ownsKeyboard, (event.window ?? NSApp.keyWindow) === panel, noteIsInteractive,
                   let editor = panel.firstResponder as? NoteEditor.NoteTextView, editor.isEditable, !editor.hasMarkedText() {
                    editor.paste(nil)
                    return nil
                }
            case "0": state.selectTab(PanelTab.overview); state.setExpanded(true, animated: false); return nil
            case "1": state.selectTab(0); state.setExpanded(true, animated: false); return nil
            case "2": state.selectTab(1); state.setExpanded(true, animated: false); return nil
            case "3": state.selectTab(2); state.setExpanded(true, animated: false); return nil
            case "z":
                if !(panel.firstResponder is NSTextView) { _ = store.undo(); return nil }
            case "q": NSApp.terminate(nil); return nil
            default: break
            }
        }
        return event
    }
    func position(_ expanded: Bool, animated: Bool = false) {
        updatingPanelFrame = true
        defer { updatingPanelFrame = false }
        panel.delegate = self
        let point = compactOrigin.map { CGPoint(x: $0.x + 24, y: $0.y + 24) }
        guard let screen = point.flatMap({ self.screen(for: $0) }) ?? panel?.screen ?? NSScreen.main else { return }
        let requestedAnchor = compactOrigin.map { CornerLayout.frame(expanded: false, visibleFrame: screen.visibleFrame, compactOrigin: $0) }
            ?? CornerLayout.frame(expanded: false, visibleFrame: screen.visibleFrame)
        let anchor = CornerLayout.windowAligned(requestedAnchor)
        let open = CornerLayout.windowAligned(CornerLayout.frame(expanded: true, visibleFrame: screen.visibleFrame,
                                                                 compactOrigin: anchor.origin, expandedSize: state.preferredOpenSize))
        let target = expanded ? open : anchor
        // Idempotent opens (Settings / menu / shortcuts) cannot restart a reveal.
        let motionDisabled = reduceWindowMotion || state.reduced || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if animated && !motionDisabled && state.isTransitioning && transitionTarget == expanded { return }
        let visible = surface?.presentationRect.offsetBy(dx: panel.frame.minX, dy: panel.frame.minY) ?? panel.frame
        transitionGeneration &+= 1
        let generation = transitionGeneration
        transitionTarget = expanded
        // Native edge resizing is available only on the fully revealed panel.
        panel.styleMask.remove(.resizable)
        panel.minSize = .zero
        panel.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        compactOrigin = anchor.origin
        if state.openSize != open.size { state.openSize = open.size }
        // Suppress hover previews for BOTH directions until the compositor settles.
        preview.setExpanded(true)
        preview.reposition(anchor: anchor, visibleFrame: screen.visibleFrame)
        state.setHovered(false)
        if expanded {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        } else {
            noteFocus.pending = nil
            state.focusContext.dismissTextEntry()
            panel.makeFirstResponder(nil)
        }
        let shouldAnimate = animated && surface != nil && visible != target && !motionDisabled
        guard shouldAnimate, let surface else {
            finishTransition(expanded, target: target, contentSize: open.size, generation: generation)
            return
        }
        state.isTransitioning = true
        // A single stable native window covers both endpoints. Window-server
        // rounding and SwiftUI relayout no longer happen on every animation frame.
        let stage = CornerLayout.windowAligned(open.union(anchor).union(visible))
        let startRect = visible.offsetBy(dx: -stage.minX, dy: -stage.minY)
        let targetRect = target.offsetBy(dx: -stage.minX, dy: -stage.minY)
        let distance = max(abs(visible.width - target.width) / max(1, open.width - anchor.width),
                           abs(visible.height - target.height) / max(1, open.height - anchor.height))
        let duration = PanelMotion.duration * min(1, max(0.35, distance))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panel.setFrame(stage, display: false)
        surface.frame = CGRect(origin: .zero, size: stage.size)
        surface.animate(from: startRect, to: targetRect, contentSize: open.size, duration: duration) { [weak self] in
            self?.finishTransition(expanded, target: target, contentSize: open.size, generation: generation)
        }
        let curve = PanelMotion.curve
        withAnimation(.timingCurve(curve.x1, curve.y1, curve.x2, curve.y2, duration: duration)) { state.reveal = expanded ? 1 : 0 }
        // Flush this endpoint update once, before the compositor begins. There
        // are no layout calls on individual animation frames.
        surface.host.layoutSubtreeIfNeeded()
        CATransaction.commit()
    }

    private func finishTransition(_ expanded: Bool, target: CGRect, contentSize: CGSize, generation: UInt64) {
        // Removing a CA animation can invoke its old completion. Only the newest
        // request is allowed to resize the window or re-enable the page.
        guard generation == transitionGeneration else { return }
        updatingPanelFrame = true
        defer { updatingPanelFrame = false }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var transaction = Transaction(); transaction.disablesAnimations = true
        withTransaction(transaction) {
            let targetReveal: Double = expanded ? 1 : 0
            if state.reveal != targetReveal { state.reveal = targetReveal }
            if state.isTransitioning { state.isTransitioning = false }
            if expanded { state.cornerHighlighted = state.corner.isHovered }
        }
        panel.setFrame(target, display: false)
        surface?.frame = CGRect(origin: .zero, size: target.size)
        surface?.settle(rect: CGRect(origin: .zero, size: target.size), contentSize: contentSize)
        panel.invalidateShadow()
        if expanded {
            updateResizeLimits(visibleFrame: panel.screen?.visibleFrame ?? target)
            panel.styleMask.insert(.resizable)
        }
        CATransaction.commit()
        transitionTarget = nil
        preview.setExpanded(expanded)
    }
    @objc func togglePanel() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            menu.addItem(withTitle: "Show bist", action: #selector(showPanel), keyEquivalent: "")
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit bist", action: #selector(quit), keyEquivalent: "q")
            menu.items.forEach { $0.target = self }
            statusItem.menu = menu; statusItem.button?.performClick(nil); statusItem.menu = nil
        } else {
            state.toggle()
            if state.expanded { panel.makeKeyAndOrderFront(nil) } else { panel.orderFrontRegardless() }
        }
    }
    @objc func showPanel() { state.setExpanded(true); panel.makeKeyAndOrderFront(nil) }
    @objc func quit() { NSApp.terminate(nil) }
}

/// Track the inactive floating panel too, without making it key or intercepting clicks.
struct CornerHoverRegion: NSViewRepresentable {
    var onHover: (Bool) -> Void
    func makeNSView(context: Context) -> HoverView { HoverView(onHover: onHover) }
    func updateNSView(_ view: HoverView, context: Context) { view.onHover = onHover }
    static func dismantleNSView(_ view: HoverView, coordinator: ()) { view.stopTracking() }

    final class HoverView: NSView {
        var onHover: (Bool) -> Void
        private var hoverArea: NSTrackingArea?
        private var pointerTimer: Timer?
        private var inside = false
        init(onHover: @escaping (Bool) -> Void) { self.onHover = onHover; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
        deinit { pointerTimer?.invalidate() }
        func stopTracking() {
            pointerTimer?.invalidate(); pointerTimer = nil
            if inside { inside = false; onHover(false) }
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { stopTracking() }
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            // SwiftUI can report a visibleRect larger than this 44-point view.
            // Constrain native tracking as well as the timer to our own bounds.
            let rect = bounds.intersection(visibleRect)
            // Keep unchanged areas stable across hover-driven SwiftUI updates.
            guard hoverArea?.rect != rect else { return }
            if let hoverArea { removeTrackingArea(hoverArea) }
            let area = NSTrackingArea(rect: rect, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .enabledDuringMouseDrag], owner: self)
            addTrackingArea(area); hoverArea = area
        }
        private func reportPointerPresence() {
            guard let window else { stopTracking(); return }
            let local = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let present = bounds.intersection(visibleRect).contains(local)
            if present != inside { inside = present; onHover(present) }
            if present && pointerTimer == nil {
                let timer = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in self?.reportPointerPresence() }
                pointerTimer = timer
                RunLoop.main.add(timer, forMode: .common)
            } else if !present {
                pointerTimer?.invalidate(); pointerTimer = nil
            }
        }
        override func mouseEntered(with event: NSEvent) { reportPointerPresence() }
        override func mouseExited(with event: NSEvent) { reportPointerPresence() }
        override func mouseMoved(with event: NSEvent) { reportPointerPresence() }
    }
}

struct BistView: View {
    @ObservedObject var store: AppStore
    @ObservedObject var state: PanelState
    let directory: URL
    @StateObject private var checklistViewState = ChecklistViewState()
    @StateObject private var inspectorDrafts = TaskInspectorDrafts()
    @StateObject private var localSessions = LocalSessionConnection()
    @StateObject private var sessionBrowser = SessionBrowserState()
    @StateObject private var note: NoteStore
    @StateObject private var sync: BistSyncCoordinator
    @StateObject private var bobot: BobotStore
    @StateObject private var projects: ProjectStore
    @State private var preloadExpandedPanel = false
    @State private var questionJob: BobotJob?
    @State private var shownQuestions = Set<String>()
    init(store: AppStore, state: PanelState, directory: URL, projects: ProjectStore? = nil) {
        self.store = store
        self.state = state
        self.directory = directory
        _sessionBrowser = StateObject(wrappedValue: SessionBrowserState(directory: directory, prepareForWrite: store.prepareForAuxiliaryWrite))
        _projects = StateObject(wrappedValue: projects ?? ProjectStore(store: store, directory: directory))
        _bobot = StateObject(wrappedValue: BobotStore(directory: directory, prepare: store.prepareForAuxiliaryWrite))
        let noteStore = NoteStore(directory: directory, prepareForWrite: store.prepareForAuxiliaryWrite)
        _note = StateObject(wrappedValue: noteStore)
        _sync = StateObject(wrappedValue: BistSyncCoordinator(store: store, note: noteStore))
    }
    @Environment(\.accessibilityReduceTransparency) var reduceTransparency
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    var active: [TaskItem] { projects.activeTasks.filter { !$0.completed } }
    var opaque: Bool { state.opaque || reduceTransparency }
    var motion: Animation? { reduceMotion || state.reduced ? nil : .easeInOut(duration: PanelMotion.duration) }
    var body: some View {
        Color.clear
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) {
            // An overlay cannot impose the open page's minimum size on the
            // compact host. Its layout stays stable while the window reveals it.
            if state.expanded || preloadExpandedPanel {
                expanded
                    .frame(width: state.openSize.width, height: state.openSize.height)
                    .opacity(state.reveal)
                    .allowsHitTesting(state.expanded && !state.isTransitioning)
                    .disabled(!state.expanded && !state.isTransitioning)
                    .accessibilityHidden(!state.expanded || state.isTransitioning)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .transition(.identity)
            }
        }
        .overlay(alignment: .topTrailing) { collapsed.padding(2) }
        .foregroundColor(ink).font(.system(size: 13))
        .tint(accent)
        .coordinateSpace(name: "bistPanel")
        .onPreferenceChange(BistInteractionRegionsKey.self) { state.focusContext.interactionRegions = $0 }
        .environment(\.bistReduced, reduceMotion || state.reduced)
        .environmentObject(state.focusContext)
        .environmentObject(bobot)
        .sheet(item: $questionJob, onDismiss: { bobot.requestedQuestionID = nil }) { job in
            BobotQuestionView(jobID: job.id, bobot: bobot) { questionJob = nil; bobot.requestedQuestionID = nil }
                .environmentObject(state.focusContext)
        }
        .onChange(of: bobot.requestedQuestionID) { _, id in
            if let job = bobot.jobs.first(where: { $0.id == id && $0.pendingQuestion != nil }) {
                shownQuestions.insert(job.pendingQuestion!.id)
                questionJob = job
            }
        }
        .task {
            while !Task.isCancelled {
                bobot.refresh()
                if questionJob == nil, let job = bobot.pending.first(where: { !shownQuestions.contains($0.pendingQuestion!.id) && sessionBrowser.snoozedUntil($0) == nil }) {
                    shownQuestions.insert(job.pendingQuestion!.id)
                    state.setExpanded(true)
                    questionJob = job
                }
                do { try await Task.sleep(for: .seconds(2)) } catch { break }
            }
        }
        .onAppear {
            syncPreviewPreferences(); syncSurfaceAppearance()
            state.saveDrafts = { [store, inspectorDrafts] in inspectorDrafts.saveAll(to: store) }
            DispatchQueue.main.async { preloadExpandedPanel = true }
        }
        .task { await sync.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await sync.refresh() }
        }
        .onChange(of: state.expanded) { _, expanded in
            if expanded { Task { await sync.refresh() } }
        }
        .task(id: state.expanded) {
            guard state.expanded else { return }
            projects.refreshStaleBriefs()
            projects.refreshPortrait()
            projects.refreshDay()
            // Sessions refreshes itself every few seconds while it is on screen.
            while !Task.isCancelled {
                if state.selectedTab != 1 { await localSessions.refresh() }
                do { try await Task.sleep(for: .seconds(15)) } catch { break }
            }
        }
        // An open panel needs a new big thing at midnight too.
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in
            projects.refreshDay()
        }
        .onReceive(localSessions.$scan) { _ in
            DispatchQueue.main.async { projects.updateSessions(sessionBrowser.applyHandled(localSessions.inboxSessions)) }
        }
        .onReceive(sessionBrowser.$readDates) { _ in
            DispatchQueue.main.async { projects.updateSessions(sessionBrowser.applyHandled(localSessions.inboxSessions)) }
        }
        .onChange(of: projects.projects.map(\.id), initial: true) { _, ids in
            state.stage.order = ids
            if let id = state.selectedProject, !ids.contains(id) { state.selectProject(nil) }
        }
        .onChange(of: store.tasks) { _, tasks in
            checklistViewState.creation.reconcileParent(tasks: tasks)
            let retained = Set(tasks.map(\.id))
            if let id = state.detailID, !retained.contains(id) { state.detailID = nil }
            inspectorDrafts.retainTasks(ids: retained, undoableIDs: store.undoTaskIDs)
        }
        .onChange(of: reduceMotion || state.reduced) { syncPreviewPreferences() }
        .onChange(of: state.transparency) { syncSurfaceAppearance() }
        .onChange(of: opaque) { syncSurfaceAppearance() }
    }
    private func syncPreviewPreferences() { state.syncPreviewPreferences?(reduceMotion || state.reduced) }
    private func syncSurfaceAppearance() { state.syncSurfaceAppearance?(state.transparency, opaque) }
    var collapsed: some View {
        BistButton(focusRadius: 13) { state.toggle() } label: {
            BistFace(size: 25, isExpanded: state.expanded, isHovered: state.cornerHighlighted,
                     reduceMotion: reduceMotion || state.reduced)
                .overlay(alignment: .topTrailing) {
                    if active.contains(where: { $0.lane == .attention }) {
                        Circle().fill(accent).frame(width: 4, height: 4)
                            .overlay(Circle().strokeBorder(.white.opacity(0.8), lineWidth: 0.5))
                            .offset(x: 7, y: -5)
                    }
                }
                .frame(width: CornerLayout.compactHitSize.width, height: CornerLayout.compactHitSize.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(CornerButtonStyle(hovered: state.cornerHighlighted, feedback: 1 - 0.2 * state.reveal))
        .background {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(ivory)
                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(accent.opacity(0.22), lineWidth: 1))
                .opacity(1 - state.reveal)
        }

        .background(CornerHoverRegion(onHover: state.setHovered)
            .frame(width: CornerLayout.compactHitSize.width, height: CornerLayout.compactHitSize.height))
        .accessibilityLabel(state.expanded ? "Collapse bist" : "Open bist, \(active.count) task\(active.count == 1 ? "" : "s")")
        .accessibilityHint(state.expanded ? "Click to collapse to the corner control." : "Click to open Tasks, Sessions, and Note. Drag to move bist. Hover briefly to preview outstanding tasks.")
        .animation(reduceMotion || state.reduced ? nil : .easeOut(duration: 0.16), value: state.cornerHighlighted)
    }
    private var compactRail: Bool { ProjectRail.isCompact(panelWidth: state.openSize.width) }
    private var scope: TaskLabel? { projects.label(state.selectedProject) }
    var expanded: some View {
        HStack(spacing: 0) {
            ProjectRail(store: store, projects: projects, state: state, compact: compactRail)
            page
        }
    }
    var page: some View {
        VStack(spacing: 0) {
            header
            ZStack {
            if state.showLearn {
                LearnProjectsPage(projects: projects) { state.showLearn = false }.transition(editorTransition).zIndex(3)
            } else if let mode = state.projectForm {
                ProjectForm(mode: mode, store: store, projects: projects, close: { state.projectForm = nil },
                            created: { id in state.selectProject(id); state.selectedTab = PanelTab.overview })
                    .id(mode).transition(editorTransition).zIndex(3)
            } else if state.showSettings {
                BistSettingsView(store: store, state: state, sync: sync, projects: projects, learn: { state.showLearn = true },
                    close: { state.showSettings = false },
                    reviewUpdates: { state.showSettings = false; state.showInbox = true },
                    reviewResults: { state.showSettings = false; state.showAgentResults = true })
                    .transition(editorTransition).zIndex(2)
            } else if let id = state.detailID, let task = store.tasks.first(where: { $0.id == id }) {
                TaskInspector(taskID: task.id, store: store, projects: projects, close: { state.detailID = nil }, reviewAgentResults: {
                    state.detailID = nil; state.showAgentResults = true
                }, drafts: inspectorDrafts)
                    .id(id).transition(editorTransition).zIndex(1)
            } else if state.showAgentResults {
                AgentResultsView(store: store, directory: directory) { state.showAgentResults = false }.transition(.opacity)
            } else if state.showSessionForm {
                SessionForm(store: store, close: { state.showSessionForm = false }, saved: { link in
                    // Added from a project's page, so it belongs there.
                    if let link, let project = scope?.id { projects.setLink(link, project: project) }
                    sessionBrowser.collection = .saved; sessionBrowser.query = ""; sessionBrowser.provider = nil
                    state.showSessionForm = false
                }).transition(.opacity)
            } else if state.showInbox {
                InboxView(store: store, directory: directory) { state.showInbox = false }.transition(.opacity)
            } else {
                // The outer stack steps back when something opens on top. The
                // inner one is a project's page, and has its own way in and out.
                ZStack {
                    ZStack {
                        if state.selectedTab == 0 {
                            taskContent.transition(tabTransition)
                        } else if state.selectedTab == 1 {
                            sessionContent.transition(tabTransition)
                        } else if state.selectedTab == PanelTab.overview {
                            overview.transition(tabTransition)
                        } else if let scope {
                            ProjectNotePane(label: scope, projects: projects).id(scope.id).transition(tabTransition)
                        } else {
                            NotePane(note: note).transition(tabTransition)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .id(state.selectedProject)
                    .transition(.page(state.selectedProject, stage: state.stage, reduced: reduceMotion || state.reduced))
                    .zIndex(state.selectedProject == nil ? 0 : 1)
                }.transition(reduceMotion || state.reduced ? .opacity : .offset(x: -20).combined(with: .opacity))
            }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .coordinateSpace(name: PageStage.space)
            .clipped()
            .animation(navigationMotion, value: navigationID)
        }
    }
    private var tabTransition: AnyTransition { .tab(state.stage, reduced: reduceMotion || state.reduced) }
    /// Something opened on top of the page, rather than a move to another one.
    private var layered: Bool {
        state.showLearn || state.projectForm != nil || state.showSettings || state.detailID != nil
            || state.showAgentResults || state.showInbox || state.showSessionForm
    }
    private var navigationID: String {
        if state.showLearn { return "learn" }
        if let mode = state.projectForm { return "project-form-\(mode)" }
        if state.showSettings { return "settings" }
        if let id = state.detailID { return id.uuidString }
        if state.showAgentResults { return "results" }
        if state.showInbox { return "inbox" }
        if state.showSessionForm { return "session-form" }
        return "tab-\(state.selectedTab)-\(state.selectedProject?.uuidString ?? "")"
    }
    private var navigationMotion: Animation? {
        reduceMotion || state.reduced || state.keyboardNavigation ? nil : layered ? PageStage.quick : state.stage.motion
    }
    private var editorTransition: AnyTransition {
        reduceMotion || state.reduced ? .opacity : .offset(x: 36).combined(with: .opacity)
    }
    var header: some View {
        HStack(spacing: 8) {
            tabs.fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 12)
                .frame(maxHeight: .infinity)
                .bistInteractionRegion(.drag)
                .accessibilityLabel("Drag bist to move")
            Color.clear.frame(width: 32)
        }.padding(.leading, 12).padding(.trailing, 9).frame(height: 48)
    }
    var tabs: some View {
        let open = scope.map { projects.stats[$0.id]?.open ?? 0 } ?? active.count
        return KitTabs(items: [
            .init(id: PanelTab.overview, title: "Overview", help: "Overview · ⌘0"),
            .init(id: 0, title: "Tasks", count: compactRail ? 0 : open, help: "Tasks · ⌘1"),
            .init(id: 1, title: "Sessions", help: "Sessions · ⌘2"),
            .init(id: 2, title: "Note", help: "Note · ⌘3")
        ], selection: state.showSettings || state.showLearn || state.projectForm != nil ? -1 : state.selectedTab, fontSize: compactRail ? 12 : 13, spacing: compactRail ? 6 : 10) { index in
            state.selectTab(index)
        }
    }
    @ViewBuilder var overview: some View {
        if let scope { ProjectPage(label: scope, store: store, projects: projects, stage: state.stage, actions: projectActions) }
        else { PortfolioPage(store: store, projects: projects, stage: state.stage, actions: projectActions) }
    }
    private var projectActions: ProjectActions {
        ProjectActions(
            openTask: { state.detailID = $0 },
            openSession: { session in
                sessionBrowser.collection = session.asksYou ? .recent : sessionBrowser.isRead(session) ? .archived : .activity
                state.selectTab(1)
                DispatchQueue.main.async { sessionBrowser.selectedID = session.id }
            },
            openTab: { state.selectTab($0) },
            openInbox: { sessionBrowser.showInbox(); state.selectTab(1) },
            selectProject: { state.selectProject($0, from: $1) },
            newProject: { state.projectForm = .new }, editProject: { state.projectForm = .edit($0) },
            learn: { state.showLearn = true }, addTask: { state.selectTab(0); state.focusAddToken += 1 },
            refreshSessions: { await localSessions.refresh(forceHistory: true) })
    }
    var taskContent: some View {
        ChecklistPane(store: store, openTask: { state.detailID = $0 }, focusRequest: state.focusAddToken, reducedMotion: reduceMotion || state.reduced, viewState: checklistViewState,
                      scope: scope, members: scope.map { Set(projects.tasks(in: $0.id).map(\.id)) }
                        ?? (projects.archived.isEmpty ? nil : Set(projects.activeTasks.map(\.id))), projects: projects)
    }
    @ViewBuilder var bottomStatus: some View {
        if let error = store.storeError { Text(error).font(.system(size: 10)).foregroundColor(danger).lineLimit(3) }
        else if store.canUndo {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill").foregroundColor(accent).font(.system(size: 11))
                Text(store.lastActionLabel ?? "Task updated").font(.system(size: 11)).lineLimit(1)
                Spacer()
                BistButton("Undo") { withAnimation(motion) { _ = store.undo() } }.buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundColor(accent).keyboardShortcut("z").accessibilityLabel("Undo last task action")
            }.padding(.horizontal, 10).frame(height: 32).background(accent.opacity(0.075), in: RoundedRectangle(cornerRadius: 10))
        }
    }
    var sessionContent: some View {
        SessionsPane(store: store, connection: localSessions, browser: sessionBrowser, active: state.expanded,
                     addLink: { state.showSessionForm = true },
                     scope: scope.map { label in { projects.project(of: $0) == label.id } },
                     jobScope: scope.map { label in { job in
                         UUID(uuidString: job.taskID).map { projects.membership[$0]?.contains(label.id) == true } ?? false
                     } },
                     linkScope: scope.map { label in { projects.project(ofLink: $0) == label.id } },
                     projects: projects)
    }
}

func providerName(_ p: SessionProvider) -> String {
    switch p { case .claudeCode: return "Claude Code"; case .codex: return "ChatGPT / Codex"; case .muse: return "Meta Muse" }
}
func safeURL(_ string: String) -> URL? {
    guard let u = URL(string: string), ["https", "http"].contains(u.scheme?.lowercased() ?? ""), let host = u.host, !host.isEmpty, u.user == nil, u.password == nil else { return nil }; return u
}

struct SessionForm: View {
    @ObservedObject var store: AppStore
    let close: () -> Void
    let saved: (UUID?) -> Void
    @State private var provider: SessionProvider = .codex
    @State private var title = ""
    @State private var url = ""
    @State private var error = false
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PanelNavigationButton(title: "Sessions", symbol: "chevron.left", action: close)
            VStack(alignment: .leading, spacing: 5) {
                Text("Add a session link").font(BistType.display)
                Text("Local Codex and Claude sessions already appear under Recent. Use this for anything else.")
                    .font(BistType.body).foregroundColor(muted).fixedSize(horizontal: false, vertical: true)
            }
            KitPicker(title: "Provider", selection: provider,
                      options: SessionProvider.allCases.map { KitOption(id: $0, title: providerName($0)) },
                      select: { provider = $0 }) { active in
                KitPropertyLabel(title: "Provider", value: providerName(provider), symbol: "bubble.left", hovered: active)
            }.padding(.horizontal, -9)
            linkField("Session title", text: $title, hint: "A name you’ll recognize")
            linkField("Session URL", text: $url, hint: "https://…")
            if let saveError = store.storeError { Text(saveError).font(BistType.small).foregroundColor(danger) }
            if error { Text("Enter a title and a full http or https link without credentials.").font(BistType.small).foregroundColor(danger) }
            KitAction("Save link", prominent: true, action: save)
            Spacer(minLength: 0)
        }.padding(.horizontal, 23).padding(.bottom, 23)
    }
    private func save() {
        error = false
        guard safeURL(url) != nil, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { error = true; return }
        if store.addSession(provider: provider, title: title, url: url) { saved(store.sessions.last?.id) }
    }
    private func linkField(_ label: String, text: Binding<String>, hint: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(BistType.label).foregroundColor(muted)
            TextField(hint, text: text).textFieldStyle(.plain).font(BistType.body).bistTextEntry().accessibilityLabel(label)
                .onSubmit(save).padding(.horizontal, 11).frame(height: 34)
                .background(ink.opacity(0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
    }
}

struct InboxView: View {
    @ObservedObject var store: AppStore
    let directory: URL
    let close: () -> Void
    @State private var proposals: [TaskProposal] = []
    @State private var error: String?
    @State private var loaded = false
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PanelNavigationButton(title: "Back", symbol: "chevron.left", action: close)
            VStack(alignment: .leading, spacing: 5) {
                Text("Review local updates").font(BistType.display)
                Text("Proposed tasks wait here until you add them.").font(BistType.body).foregroundColor(muted)
            }
            if !loaded { ProgressView().controlSize(.small) }
            if let error { Text(error).font(BistType.small).foregroundColor(danger).fixedSize(horizontal: false, vertical: true) }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if loaded && proposals.isEmpty && error == nil {
                        Text("No proposed tasks yet.").font(BistType.body).foregroundColor(muted).padding(.top, 12)
                    }
                    ForEach(proposals) { proposal in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(proposal.title).font(BistType.title)
                            Text(proposal.nextAction).font(BistType.body).foregroundColor(muted)
                            Text("From \(proposal.source)").font(BistType.small).foregroundColor(muted)
                        }.kitCard()
                    }
                }.background(OverlayScrollStyle())
            }
            if !proposals.isEmpty {
                KitAction("Add \(proposals.count) task\(proposals.count == 1 ? "" : "s")", prominent: true, action: add)
            }
        }.padding(.horizontal, 23).padding(.bottom, 23)
        .onAppear { do { proposals = try LocalInbox(directory: directory).load() } catch { self.error = error.localizedDescription }; loaded = true }
    }
    private func add() {
        guard store.importProposals(proposals) else { error = store.storeError; return }
        let imported = Set(proposals.map(\.id))
        do {
            try LocalInbox(directory: directory).consume(ids: imported)
            proposals = try LocalInbox(directory: directory).load()
            if proposals.isEmpty { close() }
        } catch { self.error = error.localizedDescription }
    }
}

#if !BIST_TESTING
@main
struct BistMain {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
        withExtendedLifetime(delegate) {}
    }
}
#endif
