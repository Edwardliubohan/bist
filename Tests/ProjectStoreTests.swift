import Foundation

/// Filing, learning and progress against a throwaway folder and a pretend
/// engine, so nothing here reads personal data or spends a subscription.
@main
struct ProjectStoreTests {
    final class Calls {
        var filed: [[FilingItem]] = []
        var read: [Set<ContextSourceKind>] = []
        var email: [Bool] = []
        var answer: ([FilingItem], [ProjectDescriptor]) throws -> [FilingResult] = { _, _ in [] }
        var proposals: [ProjectProposal] = []
        var installed = true
        var notes: [String] = []
        var briefFails = false
        var reading: (() async -> Void)?
        var filing: (() async -> Void)?
        var history = MessageHistory()
        var parts: [String] = []
        var collected = 0
        var estimated: [[String]] = []
        var minutes: [String: Int] = [:]
        var observing: ((Int) throws -> Void)?
    }
    struct Offline: Error {}

    @MainActor static func main() async throws {
        var checks = 0
        func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
            checks += 1
            guard condition() else { fatalError("FAIL: \(message)") }
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("bist-projects-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        func folder(_ name: String) throws -> URL {
            let url = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        func pretend(_ calls: Calls) -> ProjectIntelligence {
            ProjectIntelligence(
                file: { _, items, projects in
                    await calls.filing?()
                    return try await MainActor.run { calls.filed.append(items); return try calls.answer(items, projects) }
                },
                discover: { _, _, _, _ in calls.proposals },
                brief: { kind, _, note, _, _, _, email in
                    calls.email.append(email)
                    calls.notes.append(note)
                    if calls.briefFails { throw Offline() }
                    return ProjectBrief(summary: "Going well", health: .blocked, nextStep: "Send it", generatedAt: Date(), engine: kind)
                },
                read: { kinds, _, _, _ in calls.read.append(kinds); await calls.reading?(); return [] },
                availability: { _ in .ready("") },
                isInstalled: { _ in calls.installed },
                collectWeChat: { await MainActor.run { calls.collected += 1 } },
                history: { _ in await MainActor.run { calls.history } },
                observe: { _, part in
                    try await MainActor.run {
                        calls.parts.append(part)
                        try calls.observing?(calls.parts.count)
                        return [String(part.prefix(20))]
                    }
                },
                portrait: { _, current, notes in (current.isEmpty ? "You write in order." : current) + "\n\n" + notes.joined(separator: " ") },
                estimate: { _, items in
                    await MainActor.run {
                        calls.estimated.append(items.map(\.title))
                        return Dictionary(uniqueKeysWithValues: items.compactMap { item in calls.minutes[item.title].map { (item.id, $0) } })
                    }
                })
        }
        func task(_ store: AppStore, _ title: String) -> TaskItem { store.tasks.first { $0.title == title }! }

        // Local filing
        let home = try folder("filing")
        let calls = Calls()
        let store = AppStore(directory: home)
        let projects = ProjectStore(store: store, intelligence: pretend(calls))
        let ratchet = projects.create(name: "Ratchet", color: .blue, symbol: "hammer", goal: " Ship it ")!
        let life = projects.create(name: "Life", color: .green, symbol: "house")!
        expect(projects.profile(ratchet).goal == "Ship it", "A goal is trimmed")
        expect(projects.create(name: "Ratchet", color: .rose, symbol: "x") == nil, "Two projects cannot share a name")
        store.addTask(title: "Finalize Ratchet")
        store.addTask(title: "Find subletter")
        let parent = task(store, "Finalize Ratchet").id
        store.addTask(title: "Check the Ratchet numbers", parentID: parent)
        projects.reconcile()
        projects.fileLocally()
        expect(task(store, "Finalize Ratchet").labelIDs == [ratchet], "A named project files the task")
        expect(projects.automaticFiling(task(store, "Finalize Ratchet"))?.reason.isEmpty == false, "Automatic filing says why")
        expect(task(store, "Check the Ratchet numbers").labelIDs.isEmpty, "A subtask inherits instead of being tagged")
        expect(projects.contains(task(store, "Check the Ratchet numbers"), in: ratchet), "Inherited membership counts")
        expect(task(store, "Find subletter").labelIDs.isEmpty, "An unclear title is left alone")

        // Nothing leaves the Mac before onboarding
        await projects.fileWithEngine()
        expect(calls.filed.isEmpty, "The engine is never asked before Learn")
        let before = store.labels.count
        projects.accept([ProjectProposal(existingID: life, name: "Life", symbol: "leaf", color: .rose, goal: "Settle in",
                                         aliases: ["sublet"], folders: ["/tmp/life"], reason: ""),
                         ProjectProposal(existingID: ratchet, name: "Ratchet", symbol: "leaf", color: .rose, goal: "Other goal",
                                         aliases: [], folders: ["/tmp/ratchet"], reason: "")])
        expect(projects.profile(life).goal == "Settle in" && projects.profile(ratchet).goal == "Ship it", "Learning fills gaps but keeps your words")
        expect(store.labels.count == before && projects.profile(life).symbol == "house", "Learning about a project keeps its look")

        // Engine filing
        store.addTask(title: "Email the landlord")
        projects.reconcile()
        calls.answer = { items, projects in
            items.map { item in
                item.title.contains("landlord")
                    ? FilingResult(itemID: item.id, projectID: life, confidence: 0.9, reason: "Housing")
                    : FilingResult(itemID: item.id, projectID: life, confidence: 0.3, reason: "Unsure")
            } + [FilingResult(itemID: "invented", projectID: life, confidence: 1, reason: "")]
        }
        await projects.fileWithEngine()
        expect(task(store, "Email the landlord").labelIDs == [life], "A confident answer files the task")
        expect(projects.filings["invented"] == nil, "An answer about an unknown item is ignored")
        store.addTask(title: "Buy oat milk")
        projects.reconcile()
        await projects.fileWithEngine()
        expect(task(store, "Buy oat milk").labelIDs.isEmpty, "A guess below the floor stays unfiled")
        let asked = calls.filed.count
        await projects.fileWithEngine()
        expect(calls.filed.count == asked, "The same undecided title is not asked twice")
        calls.answer = { items, _ in items.map { FilingResult(itemID: $0.id, projectID: UUID(), confidence: 1, reason: "") } }
        store.addTask(title: "Mystery errand")
        projects.reconcile()
        await projects.fileWithEngine()
        expect(task(store, "Mystery errand").labelIDs.isEmpty, "An invented project is refused")
        calls.answer = { _, _ in throw Offline() }
        store.addTask(title: "Water plants")
        projects.reconcile()
        await projects.fileWithEngine()
        expect(projects.filings[task(store, "Water plants").id.uuidString] == nil && !projects.filingNow, "Offline leaves no decision behind")

        // A person's choice wins, wherever it was made
        let landlord = task(store, "Email the landlord").id
        _ = store.setTaskLabels(id: landlord, labelIDs: [])
        projects.reconcile()
        expect(projects.filings[landlord.uuidString]?.manual == true, "Removing a tag is remembered")
        calls.answer = { items, _ in items.map { FilingResult(itemID: $0.id, projectID: life, confidence: 1, reason: "") } }
        projects.fileLocally()
        await projects.fileWithEngine()
        expect(task(store, "Email the landlord").labelIDs.isEmpty, "Filing never argues with a removed tag")
        projects.setTask(parent, project: life)
        projects.fileLocally()
        expect(task(store, "Finalize Ratchet").labelIDs == [life] && projects.automaticFiling(task(store, "Finalize Ratchet")) == nil,
               "Moving a task by hand sticks, even against its title")
        let beforeUndo = store.tasks.count
        store.addTask(title: "Ratchet launch post")
        projects.reconcile(); projects.fileLocally()
        expect(task(store, "Ratchet launch post").labelIDs == [ratchet] && store.undo(), "Filing does not take the Undo slot")
        expect(store.tasks.count == beforeUndo, "Undo still removes the task that was just added")

        // Sessions
        let now = Date()
        let folderSession = LocalAgentSession(provider: .claudeCode, sessionID: UUID(), directory: "/tmp/ratchet/app", modifiedAt: now)
        let waiting = LocalAgentSession(provider: .codex, sessionID: UUID(), directory: "/tmp/elsewhere", modifiedAt: now, needsInput: true)
        projects.updateSessions([folderSession, waiting])
        expect(projects.sessions(in: ratchet).map(\.id) == [folderSession.id], "A session follows its folder")
        projects.setSession(waiting, project: life)
        expect(projects.sessions(in: life).map(\.id) == [waiting.id] && projects.stats[life]?.health == .needsYou, "A waiting session marks its project")
        projects.setSession(folderSession, project: nil)
        expect(projects.sessions(in: ratchet).isEmpty, "A session can be taken out of its folder's project")

        // Progress
        projects.update(ratchet) { $0.milestones = [ProjectMilestone(title: "A", done: true), ProjectMilestone(title: "B")] }
        expect(projects.stats[ratchet]?.progress == 0.5, "Milestones drive progress when they exist")
        let done = TaskItem(title: "Done", completed: true, completedAt: now.addingTimeInterval(-60))
        let old = TaskItem(title: "Old", completed: true, completedAt: now.addingTimeInterval(-40 * 86_400))
        let stats = ProjectStore.stats(tasks: [done, old, TaskItem(title: "Open")], sessions: [], profile: nil, now: now)
        expect(stats.progress == 0.5 && stats.doneRecently == 1 && stats.rhythm.reduce(0, +) == 1, "Progress looks at the last month")
        expect(ProjectStore.stats(tasks: [], sessions: [], profile: nil, now: now).progress == nil, "Nothing to measure shows no progress")

        // Briefs and what they may read
        projects.updateSettings { $0.sources = [.tasks, .sessions, .personal, .email]; $0.engine = .chatGPT }
        await projects.refreshBrief(life)
        expect(calls.email.last == false, "ChatGPT is never told to read Gmail")
        projects.updateSettings { $0.engine = .claude }
        await projects.refreshBrief(life)
        expect(calls.email.last == true && calls.read.last == [.sessions], "Claude reads mail itself, only when that source is on")
        projects.updateSettings { $0.sources = [.tasks, .sessions] }
        await projects.refreshBrief(ratchet)
        expect(calls.email.last == false && projects.profile(ratchet).brief?.health == .blocked, "Email stays off by default and the brief is kept")
        calls.installed = false
        await projects.refreshBrief(ratchet)
        expect(projects.briefErrors[ratchet] != nil && projects.briefing.isEmpty, "A missing engine is explained")
        calls.installed = true

        // Notes are shared only by choice
        projects.update(life) { $0.note = "Private words" }
        await projects.refreshBrief(life)
        expect(calls.notes.last == "", "A note stays out of briefs until it is allowed")
        projects.updateSettings { $0.shareNotes = true }
        await projects.refreshBrief(life)
        expect(calls.notes.last == "Private words", "An allowed note reaches its own brief")

        // Changing your mind stops what was already on its way
        for change in [{ $0.sources = [.tasks] }, { $0.engine = .chatGPT }, { $0.shareNotes = false }] as [(inout ProjectSettings) -> Void] {
            projects.updateSettings { $0.sources = [.tasks, .sessions]; $0.engine = .claude; $0.shareNotes = true }
            let sent = calls.email.count
            calls.reading = { await MainActor.run { projects.updateSettings(change) } }
            await projects.refreshBrief(life)
            expect(calls.email.count == sent, "Nothing read under the old choice is sent")
            projects.learn()
            while projects.learning { await Task.yield() }
            calls.reading = nil
        }
        projects.updateSettings { $0.sources = [.tasks, .sessions]; $0.engine = .claude; $0.shareNotes = false }

        // Answers that arrive too late
        calls.answer = { items, _ in items.map { FilingResult(itemID: $0.id, projectID: life, confidence: 1, reason: "") } }
        store.addTask(title: "Old wording")
        let moving = task(store, "Old wording").id
        projects.reconcile()
        calls.filing = { await MainActor.run { _ = store.updateTask(id: moving, title: "New wording", notes: "", nextAction: "", source: "", sourceURL: nil, agentHelpRequested: false) } }
        await projects.fileWithEngine()
        expect(task(store, "New wording").labelIDs.isEmpty && projects.filings[moving.uuidString] == nil, "An answer about the old title is dropped")
        calls.filing = { await MainActor.run { projects.updateSettings { $0.autoFile = false } } }
        await projects.fileWithEngine()
        expect(task(store, "New wording").labelIDs.isEmpty, "Turning filing off stops the answer on its way")
        calls.filing = nil
        projects.updateSettings { $0.autoFile = true }
        await projects.fileWithEngine()
        expect(task(store, "New wording").labelIDs == [life], "The new title is asked about again")

        // Failing briefs wait instead of retrying on every open
        let quiet = Calls()
        let retryStore = AppStore(directory: try folder("retry"))
        let retry = ProjectStore(store: retryStore, intelligence: pretend(quiet))
        for name in ["One", "Two", "Three"] {
            let id = retry.create(name: name, color: .blue, symbol: "star")!
            retryStore.addTask(title: "Task \(name)", labelIDs: [id])
        }
        retry.reconcile()
        quiet.briefFails = true
        retry.accept([])
        for _ in 0..<200 where quiet.email.count < 2 { try await Task.sleep(nanoseconds: 5_000_000) }
        try await Task.sleep(nanoseconds: 50_000_000)
        retry.refreshStaleBriefs()
        try await Task.sleep(nanoseconds: 50_000_000)
        expect(quiet.email.count == 2, "Two failures pause every automatic brief")
        quiet.briefFails = false
        retry.refreshStaleBriefs(now: Date().addingTimeInterval(4000))
        for _ in 0..<200 where quiet.email.count < 5 { try await Task.sleep(nanoseconds: 5_000_000) }
        expect(quiet.email.count >= 5, "They start again later")

        // Tasks that can't be saved are not sent again and again
        let stuckCalls = Calls()
        let stuckStore = AppStore(directory: try folder("stuck"))
        let stuck = ProjectStore(store: stuckStore, intelligence: pretend(stuckCalls))
        let target = stuck.create(name: "Zed", color: .blue, symbol: "star")!
        for index in 0..<41 { stuckStore.addTask(title: "Errand \(index)") }
        stuck.accept([])
        stuckStore.persistSnapshot = { _, _, _ in throw Offline() }
        stuckCalls.answer = { items, _ in items.map { FilingResult(itemID: $0.id, projectID: target, confidence: 1, reason: "") } }
        await stuck.fileWithEngine()
        expect(stuckCalls.filed.count == 1 && stuckStore.tasks.allSatisfy { $0.labelIDs.isEmpty }, "A refused write files nothing")
        try await Task.sleep(nanoseconds: 4_200_000_000)
        expect(stuckCalls.filed.count == 1, "A refused write waits before asking again")

        // Learned examples reach sessions, and links follow their task
        store.addTask(title: "Quarterly zebra migration", labelIDs: [ratchet])
        projects.reconcile()
        let zebra = LocalAgentSession(provider: .codex, sessionID: UUID(), directory: "/tmp/none", modifiedAt: now)
        _ = projects.project(of: zebra)
        projects.update(ratchet) { $0.folders.append("/tmp/none") }
        expect(projects.project(of: zebra) == ratchet, "A learned folder replaces the earlier answer")
        let link = UUID()
        expect(projects.project(ofLink: link) == nil, "An unlinked bookmark has no project")
        projects.setLink(link, project: life)
        expect(projects.project(ofLink: link) == life, "A saved link can be filed by hand")

        // Automatic filing off covers sessions too
        let byFolder = LocalAgentSession(provider: .codex, sessionID: UUID(), directory: "/tmp/ratchet/web", modifiedAt: now)
        projects.updateSessions([byFolder, waiting])
        expect(projects.sessions(in: ratchet).map(\.id) == [byFolder.id], "A folder match files a session while filing is on")
        projects.updateSettings { $0.autoFile = false }
        expect(projects.project(of: byFolder) == nil && projects.sessions(in: ratchet).isEmpty, "Turning filing off stops folder matches at once")
        expect(projects.project(of: waiting) == life && projects.sessions(in: life).map(\.id) == [waiting.id], "Your own session choices stay when filing is off")
        projects.updateSettings { $0.autoFile = true }
        expect(projects.sessions(in: ratchet).map(\.id) == [byFolder.id], "Turning filing on brings them back")

        // One engine answer for a whole family tags only the top
        let family = Calls()
        let familyStore = AppStore(directory: try folder("family"))
        let familyProjects = ProjectStore(store: familyStore, intelligence: pretend(family))
        let zed = familyProjects.create(name: "Zed", color: .blue, symbol: "star")!
        let other = familyProjects.create(name: "Qux", color: .rose, symbol: "star")!
        familyStore.addTask(title: "Top errand")
        let top = task(familyStore, "Top errand").id
        familyStore.addTask(title: "Middle errand", parentID: top)
        familyStore.addTask(title: "Deep errand", parentID: task(familyStore, "Middle errand").id)
        for index in 0..<45 { familyStore.addTask(title: "Loose errand \(index)") }
        familyProjects.accept([])
        familyProjects.reconcile()
        family.answer = { items, _ in items.map { FilingResult(itemID: $0.id, projectID: $0.title == "Deep errand" ? other : zed, confidence: 1, reason: "") } }
        await familyProjects.fileWithEngine()
        await familyProjects.fileWithEngine()
        expect(task(familyStore, "Top errand").labelIDs == [zed], "The engine files the parent")
        expect(["Middle errand", "Deep errand"].allSatisfy { task(familyStore, $0).labelIDs.isEmpty }, "Its subtasks inherit instead of being tagged")
        expect(familyProjects.contains(task(familyStore, "Deep errand"), in: zed), "Even a deep subtask follows the parent")
        familyStore.addTask(title: "Second parent")
        familyStore.addTask(title: "Second child", parentID: task(familyStore, "Second parent").id)
        familyProjects.reconcile()
        await familyProjects.fileWithEngine()
        expect(family.filed.last?.map(\.title) == ["Second parent", "Second child"], "Both are asked about together")
        expect(task(familyStore, "Second parent").labelIDs == [zed] && task(familyStore, "Second child").labelIDs.isEmpty,
               "A parent and subtask answered together tag only the parent")

        // Saving
        projects.update(life, debounce: true) { $0.note = "Lease ends in May" }
        projects.flush()
        let again = ProjectStore(store: AppStore(directory: home), intelligence: pretend(Calls()))
        expect(again.profile(life).note == "Lease ends in May" && again.settings.onboarded, "Notes and settings come back")
        expect(again.filings[landlord.uuidString]?.manual == true, "Your filing choices come back")
        let file = home.appendingPathComponent("projects.json")
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        expect(mode == 0o600, "Only this account can read project notes")

        // A failed save is tried again
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        projects.update(life) { $0.goal = "Settle in soon" }
        expect(projects.error != nil && !projects.flush(), "A failed save is reported, also to Quit")
        try FileManager.default.removeItem(at: file)
        projects.flush()
        expect(projects.error == nil && ProjectStore(store: AppStore(directory: home), intelligence: pretend(Calls())).profile(life).goal == "Settle in soon",
               "The next flush finishes a failed save")

        // Deleting a project and undoing it
        _ = store.deleteLabel(id: life)
        projects.reconcile()
        expect(projects.stats[life] == nil && task(store, "Finalize Ratchet").labelIDs.isEmpty, "Removing a project leaves its tasks")
        _ = store.undo()
        projects.reconcile()
        expect(projects.profile(life).note == "Lease ends in May" && projects.stats[life] != nil, "Undo brings back the note too")

        // A damaged file is never overwritten
        let broken = try folder("broken")
        let bytes = Data("{ not json".utf8)
        try bytes.write(to: broken.appendingPathComponent("projects.json"))
        let damaged = ProjectStore(store: AppStore(directory: broken), intelligence: pretend(Calls()))
        _ = damaged.create(name: "New", color: .blue, symbol: "star")
        expect(damaged.error != nil, "A damaged file is reported")
        expect(try! Data(contentsOf: broken.appendingPathComponent("projects.json")) == bytes, "A damaged file is left alone")

        // Task text saves itself and never eats a change made elsewhere
        store.addTask(title: "Autosave me")
        let item = task(store, "Autosave me")
        let draft = TaskInspectorDrafts().draft(for: item)
        draft.notes = "Typed here"
        expect(draft.isDirty && draft.autosave(to: store, taskID: item.id), "Typing saves")
        expect(task(store, "Autosave me").notes == "Typed here" && !draft.isDirty, "The saved text matches the page")
        draft.title = "  "
        expect(!draft.autosave(to: store, taskID: item.id) && store.tasks.contains { $0.title == "Autosave me" }, "An empty title never saves")
        draft.nextAction = "Still saves"
        draft.sourceURL = "htt"
        expect(!draft.autosave(to: store, taskID: item.id), "Unfinished text is reported")
        expect(task(store, "Autosave me").nextAction == "Still saves" && draft.sourceURL == "htt" && draft.isDirty,
               "A half-typed link holds back only itself")
        let drafts = TaskInspectorDrafts()
        drafts.draft(for: task(store, "Autosave me")).notes = "Typed just before quitting"
        expect(drafts.saveAll(to: store) && task(store, "Autosave me").notes == "Typed just before quitting", "Quitting saves the last words")

        // Thousands of tasks stay quick
        let manyFolder = try folder("many")
        let first = AppStore(directory: manyFolder)
        let ids = (0..<20).map { index -> UUID in let id = UUID(); _ = first.addLabel(id: id, name: "Area \(index)", color: .blue); return id }
        first.addTask(title: "Seed")
        let state = manyFolder.appendingPathComponent("state.json")
        var json = try JSONSerialization.jsonObject(with: Data(contentsOf: state)) as! [String: Any]
        let seed = (json["tasks"] as! [[String: Any]])[0]
        json["tasks"] = (0..<4000).map { index -> [String: Any] in
            var copy = seed
            copy["id"] = UUID().uuidString
            copy["title"] = "Errand number \(index) about paper"
            copy["labelIDs"] = index % 3 == 0 ? [] : [ids[index % 20].uuidString]
            return copy
        }
        try JSONSerialization.data(withJSONObject: json).write(to: state)
        let many = AppStore(directory: manyFolder)
        let big = ProjectStore(store: many, intelligence: pretend(Calls()))
        expect(many.tasks.count == 4000 && many.labels.count >= 20, "The large sample loads")
        let clock = ContinuousClock()
        big.updateSessions((0..<400).map { LocalAgentSession(provider: .codex, sessionID: UUID(), directory: "/tmp/x\($0)", modifiedAt: now) })
        let counted = clock.measure { big.reconcile() }
        let filed = clock.measure { big.fileLocally() }
        print("4000 tasks, 400 sessions. Counting \(counted), filing \(filed)")
        expect(counted < .milliseconds(400), "Counting thousands of tasks stays quick")

        // WeChat is followed only while its switch is on
        let chatFolder = try folder("wechat")
        let chatCalls = Calls()
        let chat = ProjectStore(store: AppStore(directory: chatFolder), intelligence: pretend(chatCalls))
        chat.weChatInterval = .milliseconds(20)
        try await Task.sleep(for: .milliseconds(80))
        expect(chatCalls.collected == 0, "Nothing is saved until it is switched on")
        chat.updateSettings { $0.sources.insert(.weChat) }
        for _ in 0..<100 where chatCalls.collected < 3 { try await Task.sleep(for: .milliseconds(20)) }
        expect(chatCalls.collected >= 3, "New messages are saved as they come")
        chat.updateSettings { $0.sources.remove(.weChat) }
        try await Task.sleep(for: .milliseconds(60))
        let stoppedAt = chatCalls.collected
        try await Task.sleep(for: .milliseconds(120))
        expect(chatCalls.collected == stoppedAt, "Switching off stops it")

        // Personality
        let meFolder = try folder("personality")
        let meCalls = Calls()
        let me = ProjectStore(store: AppStore(directory: meFolder), intelligence: pretend(meCalls))
        await me.runPortrait()
        expect(me.settings.personality == nil && me.portraitError != nil && meCalls.parts.isEmpty, "Too few messages never reach the engine")
        meCalls.history.messages = .ready
        meCalls.history.packed = 3
        meCalls.history.lines = (0..<6000).map { .init(text: String(format: "message number %05d", $0), date: Date(timeIntervalSince1970: Double($0) * 86_400), weChat: $0 % 2 == 0) }
        await me.runPortrait()
        let portrait = me.settings.personality
        expect(me.portraitError == nil && portrait?.messages == 6000 && meCalls.parts.count > 2, "Every message is read")
        let order = portrait!.text.components(separatedBy: "message number ").dropFirst().compactMap { Int($0.prefix(5)) }
        expect(order.count > 2 && order == order.sorted(), "Parts read at once still arrive in time order")
        expect(portrait!.gaps.contains("3 WeChat"), "Unreadable messages are admitted")
        meCalls.parts = []
        meCalls.observing = { _ in throw ProjectEngineError.usageLimit }
        await me.runPortrait()
        expect(me.portraitError != nil && me.settings.personality == portrait && meCalls.parts.count <= 3, "A usage limit stops early and keeps the old portrait")
        meCalls.observing = nil
        // New messages revise it
        meCalls.parts = []
        await me.updatePortrait()
        expect(meCalls.parts.isEmpty && me.settings.personality == portrait, "Nothing new means nothing is sent")
        let later = Date(timeIntervalSince1970: 7000 * 86_400)
        meCalls.history.lines += (0..<25).map { .init(text: "fresh \($0)", date: later.addingTimeInterval(Double($0)), weChat: false) }
        me.updateSettings { $0.personality?.text = "My own words." }
        await me.updatePortrait()
        expect(meCalls.parts.count == 1 && !meCalls.parts[0].contains("message number"), "Only new messages are sent")
        expect(me.settings.personality?.text.hasPrefix("My own words.") == true && me.settings.personality?.messages == 6025, "An update builds on your edits")
        meCalls.parts = []
        // A backup made later still brings its older WeChat messages.
        let read = me.settings.personality!.weChatThrough!
        meCalls.history.lines += (0..<25).map { .init(text: "wechat \($0)", date: read.addingTimeInterval(Double($0 + 1)), weChat: true) }
        meCalls.history.lines.sort { $0.date < $1.date }
        meCalls.observing = { _ in throw Offline() }
        await me.updatePortrait()
        expect(me.settings.personality?.messages == 6025, "A failed update changes nothing")
        meCalls.observing = nil
        await me.updatePortrait()
        expect(me.settings.personality?.messages == 6050 && meCalls.parts.last?.contains("wechat 0") == true, "Late WeChat messages are still read")
        meCalls.history.lines += (0..<25).map { .init(text: "later \($0)", date: later.addingTimeInterval(9000 + Double($0)), weChat: false) }
        me.updateSettings { $0.keepPersonality = false }
        me.refreshPortrait(now: Date().addingTimeInterval(1e7))
        try await Task.sleep(for: .milliseconds(100))
        expect(me.settings.personality?.messages == 6050, "Switched off, nothing is read")
        me.updateSettings { $0.keepPersonality = true }
        me.refreshPortrait()
        try await Task.sleep(for: .milliseconds(100))
        expect(me.settings.personality?.messages == 6050, "A fresh portrait waits a day")
        me.refreshPortrait(now: Date().addingTimeInterval(1e7))
        for _ in 0..<50 where me.settings.personality?.messages == 6050 { try await Task.sleep(for: .milliseconds(20)) }
        expect(me.settings.personality?.messages == 6075, "Opening the panel later brings it up to date")
        me.updateSettings { $0.personality?.text = String(repeating: "Direct. ", count: 300) }
        me.flush()
        let reopened = ProjectStore(store: AppStore(directory: meFolder), intelligence: pretend(Calls()))
        expect(reopened.settings.personality?.text.hasPrefix("Direct.") == true, "An edited portrait survives a restart")

        // Archiving
        let shelfFolder = try folder("archive"), shelfCalls = Calls()
        let shelfStore = AppStore(directory: shelfFolder)
        shelfStore.tasks.map(\.id).forEach { _ = shelfStore.deleteTask(id: $0, includingSubtasks: true) }
        let shelf = ProjectStore(store: shelfStore, intelligence: pretend(shelfCalls))
        let keep = shelf.create(name: "Garden", color: .green, symbol: "leaf", goal: "Grow")!
        let gone = shelf.create(name: "Boat", color: .blue, symbol: "globe", goal: "Float")!
        shelfStore.addTask(title: "Paint the hull"); shelfStore.addTask(title: "Plant beans")
        shelf.setTask(task(shelfStore, "Paint the hull").id, project: gone)
        shelf.setTask(task(shelfStore, "Plant beans").id, project: keep)
        shelf.setBig(task(shelfStore, "Paint the hull").id)
        shelf.setArchived(gone, true)
        expect(shelf.projects.contains { $0.id == keep } && !shelf.projects.contains { $0.id == gone } && shelf.archived.map(\.id) == [gone], "An archived project leaves every list")
        expect(shelf.descriptors.contains { $0.id == keep } && !shelf.descriptors.contains { $0.id == gone }, "Nothing new is filed into it")
        expect(shelfStore.tasks.count == 2 && shelf.activeTasks.map(\.title) == ["Plant beans"] && shelf.overall.open == 1, "Its tasks are hidden, not deleted")
        expect(shelf.today().big?.title == "Plant beans", "The big thing never comes from an archived project")
        shelfStore.addTask(title: "Boat paint order")
        shelf.reconcile(); shelf.fileLocally()
        expect(task(shelfStore, "Boat paint order").labelIDs.isEmpty, "Local filing skips it too")
        shelf.flush()
        let reshelved = ProjectStore(store: AppStore(directory: shelfFolder), intelligence: pretend(Calls()))
        expect(reshelved.isArchived(gone), "Archiving survives a restart")
        reshelved.setArchived(gone, false)
        expect(reshelved.projects.contains { $0.id == gone } && reshelved.profile(gone).goal == "Float" && reshelved.tasks(in: gone).count == 1, "Restoring brings everything back")

        // Today
        let dayFolder = try folder("today"), dayCalls = Calls()
        let dayStore = AppStore(directory: dayFolder)
        dayStore.tasks.map(\.id).forEach { _ = dayStore.deleteTask(id: $0, includingSubtasks: true) }
        let days = ProjectStore(store: dayStore, intelligence: pretend(dayCalls))
        dayStore.addTask(title: "Email Sam"); dayStore.addTask(title: "Econ paper"); dayStore.addTask(title: "Read chapter")
        days.reconcile()
        expect(days.today().big?.title == "Econ paper" && dayCalls.estimated.isEmpty, "Before setup the guess stays on this Mac")
        days.accept([])
        dayCalls.minutes = ["Email Sam": 5, "Econ paper": 90, "Read chapter": 200]
        let soon = Date().addingTimeInterval(86_400)
        days.refreshDay(now: soon)
        await days.estimateTasks(now: soon)
        expect(dayCalls.estimated.first.map(Set.init) == ["Email Sam", "Econ paper", "Read chapter"] && days.today(now: soon).big?.title == "Read chapter", "The engine’s estimates choose the longest task")
        await days.estimateTasks(now: soon)
        expect(dayCalls.estimated.count == 1, "Known tasks are not asked about again")
        let paper = task(dayStore, "Econ paper").id
        days.setMinutes(paper, 600, now: soon)
        days.refreshDay(now: soon)
        expect(days.today(now: soon).big?.title == "Read chapter", "The day’s pick stays put once it is made")
        _ = dayStore.setUserCompletion(id: task(dayStore, "Read chapter").id, completed: true)
        days.refreshDay(now: soon)
        expect(days.today(now: soon).big?.completed == true, "Finishing it keeps the win on the page")
        days.pickBigAgain(now: soon)
        expect(days.today(now: soon).big?.id == paper, "Another can be picked")
        days.setDue(paper, soon, now: soon); days.setDue(task(dayStore, "Email Sam").id, Date(), now: soon)
        expect(days.today(now: soon).due.map(\.title) == ["Email Sam"], "Overdue work is due, and the big thing is not listed twice")
        days.flush()
        let nextDay = ProjectStore(store: AppStore(directory: dayFolder), intelligence: pretend(Calls()))
        expect(nextDay.plan.estimates[paper.uuidString]?.minutes == 600 && nextDay.due(task(dayStore, "Email Sam")) != nil, "Due dates and estimates survive a restart")
        let batchFolder = try folder("batches"), batchCalls = Calls(), batchStore = AppStore(directory: batchFolder)
        batchStore.tasks.map(\.id).forEach { _ = batchStore.deleteTask(id: $0, includingSubtasks: true) }
        let batch = ProjectStore(store: batchStore, intelligence: pretend(batchCalls))
        for number in 1...45 { batchStore.addTask(title: "Item \(number)"); batchCalls.minutes["Item \(number)"] = number }
        batch.accept([])
        batch.refreshDay()
        for _ in 0..<1600 where batch.today().big?.title != "Item 45" || batchCalls.estimated.count < 2 { try await Task.sleep(nanoseconds: 5_000_000) }
        expect(batchCalls.estimated.map(\.count) == [40, 5] && batch.today().big?.title == "Item 45", "A long list is estimated in batches before the day settles")
        let kept = nextDay.settings.sources
        nextDay.updateSettings { $0.sources = kept.subtracting([.tasks]) }
        let silent = Calls()
        let unshared = ProjectStore(store: AppStore(directory: dayFolder), intelligence: pretend(silent))
        unshared.updateSettings { $0.sources = kept.subtracting([.tasks]) }
        unshared.store.addTask(title: "Something new")
        unshared.reconcile()
        await unshared.estimateTasks()
        expect(silent.estimated.isEmpty, "Tasks are never sent for estimates when that source is off")
        print("PASS: \(checks) project store checks")
    }
}
