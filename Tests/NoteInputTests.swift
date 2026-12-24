import AppKit
import SwiftUI

@main @MainActor struct NoteInputTests {
    private static let delegate = AppDelegate()
    private static var panel: FloatingPanel { delegate.panel }
    private static let original = "First line\nSecond line"
    private static let replacement = "two\nlines"
    private static var round: UInt8 = 0

    static func main() throws {
        guard getenv("BIST_RUN_NOTE_UI_TESTS").map({ String(cString: $0) }) == "1" else {
            print("Skipped interactive Note checks. Set BIST_RUN_NOTE_UI_TESTS=1 on an idle desktop.")
            return
        }
        alarm(30)
        if CommandLine.arguments.contains("--select-elsewhere") {
            runSelectionApp()
            return
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("bist-note-input-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        setenv("BIST_DATA_DIR", directory.path, 1)
        unsetenv("BIST_SNAPSHOT_DIR")
        precondition(BistDataLocation.directory().path == directory.path)
        let file = directory.appendingPathComponent("note.txt")
        try Data(original.utf8).write(to: file)

        let board = NSPasteboard.withUniqueName()
        let getter = class_getClassMethod(NSPasteboard.self, #selector(getter: NSPasteboard.general))!
        let isolated: @convention(block) (AnyObject) -> NSPasteboard = { _ in board }
        let implementation = imp_implementationWithBlock(isolated)
        let previous = method_setImplementation(getter, implementation)
        defer {
            method_setImplementation(getter, previous)
            imp_removeBlock(implementation)
            board.releaseGlobally()
        }
        precondition(NSPasteboard.general === board && board.setString(replacement, forType: .string))
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        Task {
            await wait("App delegate finished launching") { delegate.panel != nil }
            await checkInput(file: file)
        }
        app.run()
    }

    private static func wait(_ reason: String, until ready: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(CommandLine.arguments.contains("--select-elsewhere") ? 8 : 4)
        while !ready() {
            precondition(ContinuousClock.now < deadline, "Switch \(round). \(reason)")
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private static var signal: URL { BistDataLocation.directory().appendingPathComponent("selection-ready") }

    private static func runSelectionApp() {
        guard CommandLine.arguments.last == String(getppid()), let parent = NSRunningApplication(processIdentifier: getppid()),
              getenv("BIST_DATA_DIR") != nil else { return }
        DispatchQueue.global().async {
            _ = FileHandle.standardInput.readDataToEndOfFile()
            exit(0)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let window = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 220, height: 60), styleMask: [.titled], backing: .buffered, defer: false)
        let field = NSTextView(frame: window.contentView!.bounds)
        field.string = "External selection"
        window.contentView = field
        Task {
            for step: UInt8 in 1...7 {
                round = step
                try Data([0]).write(to: signal, options: .atomic)
                await wait("Selection fixture activated") { app.isActive }
                window.makeKeyAndOrderFront(nil)
                precondition(window.makeFirstResponder(field))
                field.selectAll(nil)
                await wait("The other process owns a nonempty text selection") {
                    app.isActive && window.isKeyWindow && window.firstResponder === field && field.selectedRange().length > 0
                }
                app.yieldActivation(to: parent)
                try Data([round]).write(to: signal, options: .atomic)
                await wait("The other app relinquished focus") { !app.isActive }
            }
        }
        app.run()
    }

    private static func selectElsewhere(_ peer: NSRunningApplication, round: UInt8) async {
        self.round = round
        await wait("The other app is ready for the switch") { (try? Data(contentsOf: signal)) == Data([0]) }
        precondition(NSApp.isActive && panel.isKeyWindow && NSApp.keyWindow === panel, "Switch begins in bist")
        NSApp.yieldActivation(to: peer)
        precondition(peer.activate(options: []), "Selection app accepted the activation request")
        await wait("Another process selected text while bist was inactive") {
            peer.isActive && !NSApp.isActive && (try? Data(contentsOf: signal)) == Data([round])
        }
    }

    private static func returnWithoutClick(from peer: NSRunningApplication) async {
        precondition(NSRunningApplication.current.activate(from: peer, options: []), "The other app yielded activation to bist")
        await wait("The system switched back to bist without a click") { NSApp.isActive && !peer.isActive }
    }

    private static func drawsCaret(_ editor: NSTextView) -> Bool {
        guard editor.shouldDrawInsertionPoint, editor.selectedRange().length == 0 else { return false }
        let surface = editor.isFieldEditor ? panel.contentView! : editor
        if editor.isFieldEditor { surface.displayIfNeeded() }
        let visible = surface.convert(editor.visibleRect, from: editor)
        guard let bitmap = surface.bitmapImageRepForCachingDisplay(in: visible) else { return false }
        surface.cacheDisplay(in: visible, to: bitmap)
        var pixels = 0
        for row in 0..<bitmap.pixelsHigh {
            for column in 0..<bitmap.pixelsWide {
                guard let color = bitmap.colorAt(x: column, y: row)?.usingColorSpace(.sRGB) else { continue }
                if color.redComponent > 0.4 && color.redComponent - color.greenComponent > 0.2 &&
                    color.greenComponent - color.blueComponent > 0.07 && color.alphaComponent > 0.9 {
                    pixels += 1
                    if pixels > 10 { return true }
                }
            }
        }
        return false
    }

    private static func verifyFocus(_ editor: NSTextView, caret: Bool) async {
        await wait("The returning panel owns the keyboard") { NSApp.isActive && panel.isKeyWindow && NSApp.keyWindow === panel }
        await wait("Note, not the panel or a SwiftUI proxy, is first responder") { panel.firstResponder === editor }
        if caret { await wait("The native insertion point actually renders") { drawsCaret(editor) } }
        precondition(NSApp.target(forAction: #selector(NSText.paste(_:))) as? NSTextView === editor, "Paste targets Note")
    }

    private static func mouse(_ type: NSEvent.EventType, at point: CGPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
    }

    private static func key(_ value: String, code: UInt16, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                         windowNumber: panel.windowNumber, context: nil, characters: value, charactersIgnoringModifiers: value,
                         isARepeat: false, keyCode: code)!
    }

    private static func showEditor(tab: Int, taskID: UUID? = nil) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            delegate.state.selectTab(tab)
            delegate.state.detailID = taskID
        }
    }

    private static func checkTaskTitle(peer: NSRunningApplication) async {
        let title = "Edit this task"
        precondition(delegate.store.addTask(title: title))
        showEditor(tab: 0, taskID: delegate.store.tasks.first { $0.title == title }!.id)
        let root = panel.contentView!
        func titleField(_ view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable, field.stringValue == title { return field }
            return view.subviews.lazy.compactMap(titleField).first
        }
        await wait("The inspector title field is visible") {
            root.layoutSubtreeIfNeeded()
            return titleField(root)?.visibleRect.isEmpty == false
        }
        await selectElsewhere(peer, round: 6)
        let field = titleField(root)!
        let point = field.convert(CGPoint(x: 25, y: field.bounds.midY), to: nil)
        precondition(root.hitTest(root.superview!.convert(point, from: nil)) === field, "Task click reaches the displayed title field")
        NSApp.postEvent(mouse(.leftMouseDown, at: point), atStart: false)
        NSApp.postEvent(mouse(.leftMouseUp, at: point), atStart: false)
        func hasTaskCaret() -> Bool {
            guard let editor = field.currentEditor() as? NSTextView else { return false }
            return NSApp.isActive && panel.ownsKeyboard && panel.firstResponder === editor && drawsCaret(editor)
        }
        await wait("First click draws a task caret", until: hasTaskCaret)
        let selection = field.currentEditor()!.selectedRange
        precondition((1..<title.utf16.count).contains(selection.location), "The click places the caret within the title")
        await selectElsewhere(peer, round: 7)
        await returnWithoutClick(from: peer)
        await wait("Returning to the task restores its caret") {
            hasTaskCaret() && field.currentEditor()?.selectedRange == selection
        }
        NSApp.postEvent(key("x", code: 7), atStart: false)
        let expected = (title as NSString).replacingCharacters(in: selection, with: "x")
        await wait("Typing reaches the preserved task insertion point") { field.currentEditor()?.string == expected }
    }

    private static func checkInput(file: URL) async {
        delegate.state.setExpanded(true, animated: false)
        showEditor(tab: 2)
        let root = panel.contentView!
        func findEditor(_ view: NSView) -> NoteEditor.NoteTextView? {
            if let editor = view as? NoteEditor.NoteTextView { return editor }
            return view.subviews.lazy.compactMap(findEditor).first
        }
        await wait("The test note is laid out in the key panel") {
            root.layoutSubtreeIfNeeded()
            return NSApp.isActive && panel.isKeyWindow && NSApp.keyWindow === panel && findEditor(root)?.string == original
        }
        let editor = findEditor(root)!
        let clip = editor.enclosingScrollView!.contentView
        let layout = editor.layoutManager!
        let line = layout.lineFragmentRect(forGlyphAt: layout.numberOfGlyphs - 1, effectiveRange: nil)
        let text = editor.convert(CGPoint(x: 24, y: line.midY), to: nil)
        let blank = clip.convert(CGPoint(x: 32, y: clip.bounds.maxY - 40), to: nil)
        let end = original.utf16.count
        let child = Process()
        let lifetime = Pipe()
        child.standardInput = lifetime
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        child.arguments = ["--select-elsewhere", String(getpid())]
        try! child.run()
        defer {
            try? lifetime.fileHandleForWriting.close()
            child.waitUntilExit()
            precondition(child.terminationStatus == 0, "The selection fixture exited cleanly")
        }
        await wait("Selection fixture launched") { (try? Data(contentsOf: signal)) == Data([0]) }
        let peer = NSRunningApplication(processIdentifier: child.processIdentifier)!
        for (round, point) in [(UInt8(1), text), (UInt8(3), blank)] {
            precondition(root.hitTest(root.superview!.convert(point, from: nil)) === editor, "Note owns the whole viewport")
            await selectElsewhere(peer, round: round)
            let wasKey = panel.isKeyWindow
            let previousResponder = panel.firstResponder
            NSCursor.arrow.set()
            for area in editor.trackingAreas where area.options.contains([.activeAlways, .mouseMoved]) {
                let bounds = area.options.contains(.inVisibleRect) ? editor.visibleRect : area.rect
                if bounds.contains(editor.convert(point, from: nil)) {
                    (area.owner as? NSResponder)?.mouseMoved(with: mouse(.mouseMoved, at: point))
                }
            }
            precondition(NSCursor.current == .iBeam, "Hover shows an I-beam before activation")
            precondition(peer.isActive && !NSApp.isActive && panel.isKeyWindow == wasKey && panel.firstResponder === previousResponder,
                         "Hover cannot take keyboard focus")
            let down = mouse(.leftMouseDown, at: point)
            precondition(editor.acceptsFirstMouse(for: down), "The activating click must also reach Note")
            NSApp.postEvent(down, atStart: false)
            NSApp.postEvent(mouse(.leftMouseUp, at: point), atStart: false)
            await verifyFocus(editor, caret: true)
            let selection = editor.selectedRange()
            precondition(point == text ? (11..<end).contains(selection.location) : selection.location == end, "Click places the caret on the line or at the end")
            if point == text {
                await selectElsewhere(peer, round: 2)
                await returnWithoutClick(from: peer)
                await verifyFocus(editor, caret: true)
                precondition(editor.selectedRange() == selection, "Returning without a click preserves the caret location")
            }
            precondition(editor.string == original && (try? Data(contentsOf: file)) == Data(original.utf8), "Focus preserves the note")
        }
        NSApp.postEvent(key("x", code: 7), atStart: false)
        await wait("Typing appends at the blank-area caret") { editor.string == original + "x" }
        NSApp.postEvent(key("\u{f702}", code: 123, flags: [.shift, .numericPad, .function]), atStart: false)
        let selected = NSRange(location: end, length: 1)
        await wait("Shift-left selects the typed character") { editor.selectedRange() == selected }
        await selectElsewhere(peer, round: 4)
        await returnWithoutClick(from: peer)
        await verifyFocus(editor, caret: false)
        precondition(editor.selectedRange() == selected && editor.string == original + "x", "The selection and edit survive an app switch")
        let modified = key("v", code: 9, flags: [.command, .shift])
        precondition(delegate.handleEvent(modified) === modified && editor.string == original + "x", "Modified paste remains native")
        NSApp.postEvent(key("v", code: 9, flags: .command), atStart: false)
        await wait("Cmd+V replaces only the selection, once") { editor.string == original + replacement }
        await verifyFocus(editor, caret: true)
        let pasted = NSRange(location: end + replacement.utf16.count, length: 0)
        precondition(editor.selectedRange() == pasted, "Paste leaves the caret after the inserted text")
        await selectElsewhere(peer, round: 5)
        precondition(panel.makeFirstResponder(nil) && panel.firstResponder !== editor && peer.isActive,
                     "The panel lost its editor responder while the other application was active")
        await returnWithoutClick(from: peer)
        await verifyFocus(editor, caret: true)
        precondition(editor.selectedRange() == pasted, "Recovering a displaced responder preserves the insertion point")
        let footer = CGPoint(x: 50, y: 10)
        NSApp.postEvent(mouse(.leftMouseDown, at: footer), atStart: false)
        NSApp.postEvent(mouse(.leftMouseUp, at: footer), atStart: false)
        await wait("Clicking outside Note dismisses the editor") { panel.firstResponder !== editor }
        let unfocused = key("v", code: 9, flags: .command)
        precondition(delegate.handleEvent(unfocused) === unfocused, "An unfocused note cannot intercept paste")
        precondition(editor.string == original + replacement && (try? Data(contentsOf: file)) == Data((original + replacement).utf8), "The edited note persists exactly once")
        await checkTaskTitle(peer: peer)
        delegate.removeEventMonitor()
        panel.orderOut(nil)
        print("PASS Note and task title first click, cross-app caret and typing, Note hover, selection, Cmd+V and persistence")
        NSApp.stop(nil)
        NSApp.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                          windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: false)
    }
}
