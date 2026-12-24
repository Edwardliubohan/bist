import AppKit
import SwiftUI

@main @MainActor
struct SurfacePerformance {
    static func measure(_ name: String, count: Int, _ operation: () throws -> Void) rethrows {
        var times: [Double] = []
        for iteration in 0...count {
            let start = DispatchTime.now().uptimeNanoseconds
            try operation()
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            if iteration > 0 { times.append(Double(elapsed) / 1_000_000) }
        }
        times.sort()
        print(name, String(format: "median %.3f ms, max %.3f ms", times[count / 2], times.last!))
    }

    static func main() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("bist-surfaces-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let history = root.appendingPathComponent(".codex/sessions")
        try FileManager.default.createDirectory(at: history, withIntermediateDirectories: true)
        let filler = String(repeating: "x", count: 1024)
        let messages = (0..<300).map { index in
            "{\"payload\":{\"type\":\"agent_message\",\"message\":\"Reply \(index) \(filler)\"}}\n"
        }.joined()
        for index in 0..<30 {
            let metadata = "{\"type\":\"session_meta\",\"payload\":{\"id\":\"\(UUID())\",\"cwd\":\"/tmp/fixture\"}}\n"
            try Data((metadata + messages).utf8).write(to: history.appendingPathComponent("\(index).jsonl"))
        }
        measure("30 session previews", count: 5) {
            let scan = LocalSessionScan.read(home: root, environment: [:])
            precondition(scan.sessions.count == 30 && scan.sessions.allSatisfy { $0.preview.hasPrefix("Reply 299 ") })
        }
        let jobs: [[String: Any]] = (0..<500).map { index in
            ["id": UUID().uuidString, "taskID": UUID().uuidString, "title": "Task \(index)", "details": filler,
             "state": "completed", "revision": 1, "createdAt": 1, "updatedAt": 2, "progress": "", "questions": []]
        }
        try JSONSerialization.data(withJSONObject: ["version": 1, "jobs": jobs]).write(to: root.appendingPathComponent("bobot-jobs.json"))
        let queue = BobotStore(directory: root)
        if CommandLine.arguments.contains("--workflow") {
            for count in [40, 500] {
                for acknowledged in [false, true] {
                    try workflow(root: root, queue: queue, count: count, acknowledged: acknowledged)
                }
            }
            return
        }
        measure("500 unchanged jobs", count: 21) {
            queue.refresh()
            precondition(queue.jobs.count == 500 && queue.error == nil)
        }
        let nested = CommandLine.arguments.contains("--nested")
        for count in [40, 500] {
            let directory = root.appendingPathComponent("tasks-\(count)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var tasks = (0..<count).map { TaskItem(title: "Draft task \($0)", horizon: $0 < count / 2 ? .shortTerm : .longerTerm) }
            if nested {
                for index in tasks.indices where !index.isMultiple(of: 5) {
                    tasks[index].parentID = tasks[index - index % 5].id
                }
            }
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .custom { try BistDateCoding.encode($0, to: $1) }
            try encoder.encode(BistSnapshot(tasks: tasks)).write(to: directory.appendingPathComponent("state.json"))
            let store = AppStore(directory: directory)
            precondition(store.tasks.count == count)
            let bobot = BobotStore(directory: directory)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 440), styleMask: [.borderless], backing: .buffered, defer: false)
            window.alphaValue = 0
            window.orderFrontRegardless()
            defer { window.orderOut(nil) }
            func scrollView(_ view: NSView) -> NSScrollView? {
                if let scroll = view as? NSScrollView { return scroll }
                for child in view.subviews { if let scroll = scrollView(child) { return scroll } }
                return nil
            }
            let fixture = nested ? "\(count) nested" : "\(count)"
            measure("\(fixture) task initial layout", count: 5) {
                autoreleasepool {
                    let pane = ChecklistPane(store: store, openTask: { _ in }, focusRequest: 0,
                                             reducedMotion: true, viewState: ChecklistViewState())
                        .environmentObject(BistFocusContext()).environmentObject(bobot)
                    let host = NSHostingView(rootView: pane)
                    host.sizingOptions = []
                    window.contentView = host
                    host.layoutSubtreeIfNeeded()
                    precondition((scrollView(host)?.documentView?.frame.height ?? 0) > CGFloat(count * 15))
                    window.contentView = nil
                }
            }
            let note = NoteStore(directory: directory)
            let sync = BistSyncCoordinator(store: store, note: note, useBundledSupabaseDefaults: false)
            let pane = ChecklistPane(store: store, openTask: { _ in }, focusRequest: 0,
                                     reducedMotion: true, viewState: ChecklistViewState())
                .environmentObject(BistFocusContext()).environmentObject(bobot)
            let host = NSHostingView(rootView: pane)
            host.sizingOptions = []
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            let taskID = tasks[0].id
            measure("\(fixture) completion with mounted checklist", count: 7) {
                let desired = !store.tasks[0].completed
                precondition(store.setUserCompletion(id: taskID, completed: desired))
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.001))
                host.layoutSubtreeIfNeeded()
                precondition(store.tasks[0].completed == desired && sync.pendingCount == count && sync.error == nil)
            }
            window.contentView = nil
            if count == 500 {
                var scan = LocalSessionScan()
                scan.t3.connected = true
                for index in 0..<100 {
                    var session = LocalAgentSession(provider: .codex, sessionID: UUID(), directory: "/tmp/fixture",
                                                    modifiedAt: Date(timeIntervalSince1970: 1700000000 + Double(index)))
                    session.threadID = "thread-\(index)"
                    session.name = "Review \(index)"
                    session.preview = filler + (index.isMultiple(of: 4) ? "\nReady?" : "")
                    session.externalRunning = index.isMultiple(of: 5)
                    scan.t3.sessions.append(session)
                }
                let connection = LocalSessionConnection(scan: scan, home: root, environment: [:])
                measure("100 session inbox layout", count: 7) {
                    autoreleasepool {
                        let surface = SessionsPane(store: store, connection: connection, browser: SessionBrowserState(), active: false, addLink: {})
                            .environmentObject(BistFocusContext()).environmentObject(bobot)
                        let sessions = NSHostingView(rootView: surface)
                        sessions.sizingOptions = []
                        window.contentView = sessions
                        sessions.layoutSubtreeIfNeeded()
                        precondition(scrollView(sessions) != nil)
                        window.contentView = nil
                    }
                }
            }
        }
    }

    static func workflow(root: URL, queue: BobotStore, count: Int, acknowledged: Bool) throws {
        let tasks = (0..<count).map { index in
            TaskItem(title: "Draft task \(index)", horizon: index < count / 2 ? .shortTerm : .longerTerm)
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { try BistDateCoding.encode($0, to: $1) }
        let seed = try encoder.encode(BistSnapshot(tasks: tasks))
        var fixtures = [URL]()
        for _ in 0...5 {
            let directory = root.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            try seed.write(to: directory.appendingPathComponent("state.json"))
            let bridge = try BistReplicaBridge(store: AppStore(directory: directory), note: NoteStore(directory: directory))
            if acknowledged { try bridge.database.acknowledge(bridge.database.pendingRecords()) }
            fixtures.append(directory)
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 440), styleMask: [.borderless], backing: .buffered, defer: false)
        window.alphaValue = 0
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        let pending = acknowledged ? 0 : count
        measure("workflow \(count) tasks \(pending) pending", count: 5) {
            autoreleasepool {
                let directory = fixtures.removeLast()
                let store = AppStore(directory: directory)
                let note = NoteStore(directory: directory)
                let sync = BistSyncCoordinator(store: store, note: note, useBundledSupabaseDefaults: false)
                precondition(!sync.enabled && sync.pendingCount == pending && store.tasks.count == count)
                queue.refresh()
                precondition(queue.jobs.count == 500 && queue.error == nil)
                @MainActor func mount<Content: View>(_ content: Content) {
                    let host = NSHostingView(rootView: content.environmentObject(BistFocusContext()).environmentObject(queue))
                    host.sizingOptions = []
                    window.contentView = host
                    host.layoutSubtreeIfNeeded()
                }
                mount(ChecklistPane(store: store, openTask: { _ in }, focusRequest: 0, reducedMotion: true, viewState: ChecklistViewState()))
                precondition(store.setUserCompletion(id: tasks[0].id, completed: true))
                window.contentView?.layoutSubtreeIfNeeded()
                precondition(store.addTask(title: "Next task"))
                window.contentView?.layoutSubtreeIfNeeded()
                mount(NotePane(note: note))
                note.update("Follow up")
                window.contentView?.layoutSubtreeIfNeeded()
                let scan = LocalSessionScan.read(home: root, environment: [:])
                precondition(scan.sessions.count == 30)
                let connection = LocalSessionConnection(scan: scan, home: root, environment: [:])
                mount(SessionsPane(store: store, connection: connection, browser: SessionBrowserState(), active: false, addLink: {}))
                precondition(sync.error == nil && sync.pendingCount == pending + (acknowledged ? 3 : 2))
                precondition(store.tasks.count == count + 1 && store.tasks[0].completed && note.text == "Follow up" && note.error == nil)
                window.contentView = nil
            }
        }
    }
}
