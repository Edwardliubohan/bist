import Foundation

@main
struct SessionInboxTests {
    @MainActor static func main() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bist-session-inbox-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var checks = 0
        func expect(_ value: Bool, _ message: String) { precondition(value, message); checks += 1 }
        let session = LocalAgentSession(provider: .codex, sessionID: UUID(), directory: folder.path, modifiedAt: Date().addingTimeInterval(-60), configurationDirectory: folder.appendingPathComponent("codex-config").path, name: "Fix inbox", activity: "Running checks", preview: "Tests passed")
        expect(SessionSource(.claudeCode) == .claude && SessionSource(.codex) == .chat, "Running threads are tagged by who you sent them to")
        expect([SessionSource.claude, .chat, .bobot].map(\.label) == ["Claude", "Chat", "Bobot"], "Source tags use plain names")
        expect(Set([SessionSource.claude, .chat, .bobot].map(\.tint)).count == 3, "Each source has its own color")
        expect(session.meta == "\(folder.lastPathComponent) · Codex" && session.meta(showingProvider: false) == folder.lastPathComponent,
               "A tagged row drops the duplicate provider name")
        let state = SessionBrowserState(directory: folder)
        expect(state.inbox([session], running: []).count == 1, "New updates are unread")
        expect(state.inbox([session], running: [session.id]).isEmpty, "Running sessions are not duplicated below")
        expect(state.read(session), "Opening an update archives it")
        expect(state.inbox([session], running: []).isEmpty, "Read sessions leave notifications")
        expect(state.inbox([session], running: [], archived: true).count == 1, "Archive keeps session accessible")
        let reloaded = SessionBrowserState(directory: folder)
        expect(reloaded.isRead(session), "Archive survives relaunch")
        let otherState = SessionBrowserState(directory: folder)
        var newer = session
        newer = LocalAgentSession(provider: .codex, sessionID: session.sessionID, directory: folder.path, modifiedAt: session.modifiedAt.addingTimeInterval(10), name: session.name, activity: "New update")
        expect(!state.isRead(newer), "An unseen update written before opening an older snapshot still returns to inbox")
        expect(otherState.read(newer) && state.read(session), "Opening a stale snapshot is allowed")
        expect(SessionBrowserState(directory: folder).isRead(newer), "A stale read cannot reduce a newer persisted read marker")
        let other = LocalAgentSession(provider: .claudeCode, sessionID: UUID(), directory: folder.path, modifiedAt: .distantPast, configurationDirectory: folder.appendingPathComponent("claude-config").path)
        expect(otherState.read(other), "Second instance merges current archive")
        expect(SessionBrowserState(directory: folder).isRead(session), "Concurrent archive retains prior reads")
        let damaged = folder.appendingPathComponent("damaged")
        try FileManager.default.createDirectory(at: damaged, withIntermediateDirectories: true)
        try Data("broken".utf8).write(to: damaged.appendingPathComponent("sessions-read.json"))
        let broken = SessionBrowserState(directory: damaged)
        expect(!broken.read(session) && broken.archiveError != nil, "Malformed archive is preserved, not overwritten")
        expect(try String(contentsOf: damaged.appendingPathComponent("sessions-read.json"), encoding: .utf8) == "broken", "Original damaged bytes retained")
        var ask = LocalAgentSession(provider: .codex, sessionID: UUID(), directory: folder.path, modifiedAt: Date(), preview: "Ship it?")
        let asks = SessionBrowserState(directory: folder)
        asks.read(ask)
        expect(asks.recentSections(asks.applyHandled([ask]), running: []).questions.count == 1, "Opening a question does not answer it")
        expect(asks.handle(ask), "A question can be put aside")
        let cleared = SessionBrowserState(directory: folder)
        expect(cleared.recentSections(cleared.applyHandled([ask]), running: []).questions.isEmpty, "Doesn’t need me survives relaunch")
        expect(cleared.inbox(cleared.applyHandled([ask]), running: [], archived: true).map(\.id) == [ask.id], "It moves to the archive")
        ask.modifiedAt = ask.modifiedAt.addingTimeInterval(5)
        expect(cleared.applyHandled([ask])[0].awaitingReply, "The next message can ask again")
        let snoozing = SessionBrowserState(directory: folder), soon = Date().addingTimeInterval(3600)
        expect(snoozing.snooze(ask, until: soon), "A question can be put off")
        let asleep = SessionBrowserState(directory: folder), slept = asleep.applyHandled([ask])
        expect(!slept[0].awaitingReply && slept[0].snoozed && slept[0].snoozedUntil == soon, "A snooze survives relaunch and leaves every count")
        expect(asleep.inbox(slept, running: []).isEmpty && asleep.inbox(slept, running: [], archived: true).isEmpty, "Snoozed threads are in no other list")
        expect(asleep.applyHandled([ask], now: soon)[0].awaitingReply, "It comes back on time")
        var moved = ask
        moved.modifiedAt = moved.modifiedAt.addingTimeInterval(5)
        expect(asleep.applyHandled([moved])[0].awaitingReply, "A newer message ends the snooze")
        expect(asleep.snooze(ask, until: soon.addingTimeInterval(-1800)) && asleep.applyHandled([ask])[0].snoozedUntil == soon.addingTimeInterval(-1800), "A snooze can be shortened")
        expect(asleep.wake(ask) && asleep.applyHandled([ask])[0].awaitingReply, "It can be woken early")
        var gate = ask
        gate.preview = ""; gate.needsInput = true
        expect(asleep.snooze(gate, until: soon) && !asleep.applyHandled([gate])[0].awaitingReply, "Permission requests can wait too")
        gate.askedAt = gate.modifiedAt.addingTimeInterval(5)
        expect(asleep.applyHandled([gate])[0].awaitingReply, "A second request ends the snooze even when the thread wrote nothing")
        var job = BobotJob(id: "job", taskID: UUID().uuidString, title: "Beans", details: "", state: "waiting", revision: 1, createdAt: 0, updatedAt: 0, progress: "",
                           questions: [BobotQuestion(id: "q1", text: "Which?")])
        expect(asleep.snooze(job, until: soon) && SessionBrowserState(directory: folder).snoozedUntil(job) == soon, "Bobot questions can wait")
        job.updatedAt = 50
        expect(asleep.snoozedUntil(job) == soon, "A Bobot heartbeat does not end it")
        job.questions = [BobotQuestion(id: "q1", text: "Which?", answer: "This"), BobotQuestion(id: "q2", text: "When?")]
        expect(asleep.snoozedUntil(job) == nil, "A new Bobot question is not hidden")
        asleep.snooze(ask, until: Date().addingTimeInterval(0.2))
        var published = 0
        let watching = asleep.$readDates.dropFirst().sink { _ in published += 1 }
        try await Task.sleep(for: .milliseconds(700))
        expect(published == 1 && asleep.applyHandled([ask])[0].awaitingReply, "Running out publishes once")
        watching.cancel()
        var clock = Calendar(identifier: .gregorian)
        clock.timeZone = TimeZone(identifier: "America/Chicago")!
        func at(_ day: Int, _ hour: Int) -> Date { clock.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))! }
        func titles(_ day: Int, _ hour: Int) -> [String] { SnoozeOption.options(now: at(day, hour), calendar: clock).map(\.title) }
        expect(titles(30, 10) == ["In 1 hour", "Tonight", "Tomorrow morning", "Next Monday"], "Wednesday offers all four")
        expect(titles(30, 20) == ["In 1 hour", "Tomorrow morning", "Next Monday"], "Tonight goes away once it has started")
        expect(titles(30, 1) == ["In 1 hour", "This morning", "Tonight", "Next Monday"] && SnoozeOption.nextMorning(now: at(30, 1), calendar: clock) == at(30, 9), "After midnight the next morning is today")
        expect(titles(27, 12) == ["In 1 hour", "Tonight", "Tomorrow morning"], "On Sunday, Monday is tomorrow")
        expect(SnoozeOption.options(now: at(28, 8), calendar: clock).last?.date == clock.date(from: DateComponents(year: 2027, month: 1, day: 4, hour: 9)), "On Monday, next Monday is a week away")
        let first = UUID(), second = UUID()
        let entries = [ask, session, other].map(InboxEntry.session)
        let owners = [ask.id: second, session.id: first, other.id: UUID()]
        let groups = InboxGroup.make(entries, order: [first, second]) { owners[$0.id] }
        expect(groups.map(\.project) == [first, second, nil] && groups.flatMap(\.entries).count == 3, "Asks follow the project order and unknown projects come last")
        let gated = SessionBrowserState(directory: folder.appendingPathComponent("gated"), prepareForWrite: { false })
        expect(!gated.read(session), "Migration preparation gate respected")
        let connection = LocalSessionConnection(scan: LocalSessionScan(sessions: [session, other]), home: folder, environment: [:])
        let prompt = "--not-an-option\nLiteral 'quotes' $(touch SHOULD_NOT_EXIST) 🧡"
        for selected in [session, other] {
            let fake = folder.appendingPathComponent("fake-cli")
            let script = "#!/bin/sh\nprintf '%s\\n' \"$PWD\" \"$CODEX_HOME\" \"$CLAUDE_CONFIG_DIR\" \"$@\"\n/bin/cat\nsleep 0.1\n"
            try script.write(to: fake, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fake.path)
            let task = Task { await connection.send(prompt, to: selected, executableOverride: fake.path) }
            await Task.yield()
            // Wait briefly for the main actor task to enter its detached process.
            try await Task.sleep(for: .milliseconds(30))
            expect(connection.running.contains(selected.id), "Running state during actual process")
            let duplicate = await connection.send("duplicate", to: selected, executableOverride: fake.path)
            expect(!duplicate, "Duplicate send refused while busy")
            let success = await task.value
            expect(success && !connection.running.contains(selected.id), "Process completion clears running state")
            let reply = connection.replies[selected.id]!
            expect(reply.text.contains(prompt), "Literal Unicode multiline prompt reaches stdin")
            expect(reply.text.contains(selected.sessionID.uuidString.lowercased()), "Exact selected session ID sent")
            expect(reply.text.contains(selected.configurationDirectory!), "Discovered provider configuration retained")
            expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("SHOULD_NOT_EXIST").path), "No shell interpolation")
        }
        let missing = await connection.send("hello", to: session, executableOverride: "/no/such/cli")
        expect(!missing && connection.replies[session.id]?.failed == true && !connection.running.contains(session.id), "Launch failures yield retryable update and clear busy state")
        let fake = folder.appendingPathComponent("fake-cli")
        try "#!/bin/sh\nprintf 'login required'\nexit 7\n".write(to: fake, atomically: true, encoding: .utf8)
        let failed = await connection.send("retry me", to: session, executableOverride: fake.path)
        expect(!failed && connection.replies[session.id]?.text == "login required", "CLI failures preserve meaningful diagnostics")
        expect(connection.inboxSessions.contains { $0.id == session.id && $0.activity.contains("Needs attention") }, "Failed send becomes notification")
        let staleConnection = LocalSessionConnection(scan: LocalSessionScan(sessions: [newer]))
        staleConnection.replies[newer.id] = SessionReply(text: "Old reply", failed: false, date: session.modifiedAt)
        expect(staleConnection.inboxSessions.first?.activity == newer.activity, "Cached replies never replace newer scanned content")
        let visibility = SessionBrowserState()
        visibility.selectedID = session.id
        visibility.acknowledge(session, visible: false, running: false)
        expect(!visibility.isRead(session), "Hidden mounted detail never archives a completed response")
        visibility.acknowledge(session, visible: true, running: true)
        expect(!visibility.isRead(session), "Visible running turn is not acknowledged early")
        visibility.acknowledge(session, visible: true, running: false)
        expect(visibility.isRead(session), "Returning to visible detail acknowledges the displayed response")
        let empty = await connection.send(" \n", to: session, executableOverride: fake.path)
        let tooLong = await connection.send(String(repeating: "x", count: 16_385), to: session, executableOverride: fake.path)
        expect(!empty && !tooLong, "Empty and oversize prompts rejected")
        print("PASS: \(checks) session inbox, persistence and actual subprocess messaging checks")
    }
}
