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
                    try await MainActor.run { calls.filed.append(items); return try calls.answer(items, projects) }
                },
                discover: { _, _, _, _ in calls.proposals },
                brief: { kind, _, _, _, _, _, email in
                    calls.email.append(email)
                    return ProjectBrief(summary: "Going well", health: .blocked, nextStep: "Send it", generatedAt: Date(), engine: kind)
                },
                read: { kinds, _, _, _ in calls.read.append(kinds); return [] },
                availability: { _ in .ready("") },
                isInstalled: { _ in calls.installed })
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

        // Saving
        projects.update(life, debounce: true) { $0.note = "Lease ends in May" }
        projects.flush()
        let again = ProjectStore(store: AppStore(directory: home), intelligence: pretend(Calls()))
        expect(again.profile(life).note == "Lease ends in May" && again.settings.onboarded, "Notes and settings come back")
        expect(again.filings[landlord.uuidString]?.manual == true, "Your filing choices come back")
        let file = home.appendingPathComponent("projects.json")
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        expect(mode == 0o600, "Only this account can read project notes")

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
        print("PASS: \(checks) project store checks")
    }
}
