import Combine
import Foundation

/// The model calls a project needs. Closures keep tests off the network and
/// off the person's subscription.
struct ProjectIntelligence {
    var file: (ProjectEngineKind, [FilingItem], [ProjectDescriptor]) async throws -> [FilingResult]
    var discover: (ProjectEngineKind, [ProjectDescriptor], [ContextExcerpt], [String]) async throws -> [ProjectProposal]
    var brief: (ProjectEngineKind, ProjectDescriptor, String, [String], [String], [ContextExcerpt], Bool) async throws -> ProjectBrief
    var read: (Set<ContextSourceKind>, ProjectDescriptor?, Date?, Int) async -> [ContextExcerpt]
    var availability: (ContextSourceKind) async -> ContextAvailability
    var isInstalled: (ProjectEngineKind) -> Bool
    /// Saves WeChat notifications not seen before.
    var collectWeChat: () async -> Void = {}
    /// The person's own messages. True reads the words, false only checks access.
    var history: (Bool) async -> MessageHistory = { _ in MessageHistory() }
    var observe: (ProjectEngineKind, String) async throws -> [String] = { _, _ in [] }
    /// The current portrait, empty for a first one, then what was noticed.
    var portrait: (ProjectEngineKind, String, [String]) async throws -> String = { _, _, _ in "" }
    /// Minutes for each task, by id.
    var estimate: (ProjectEngineKind, [FilingItem]) async throws -> [String: Int] = { _, _ in [:] }

    static func live(directory: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                     environment: [String: String] = ProcessInfo.processInfo.environment) -> Self {
        let weChat = WeChatLog(directory: directory, home: home)
        return Self(
            file: { try await ProjectEngine(kind: $0).file($1, projects: $2) },
            discover: { try await ProjectEngine(kind: $0).discover(existing: $1, context: $2, openTasks: $3) },
            brief: { kind, project, note, open, done, context, email in
                try await ProjectEngine(kind: kind).brief(for: project, note: note, openTasks: open,
                                                          recentlyDone: done, context: context, includeEmail: email)
            },
            read: { kinds, focus, since, limit in
                await Task.detached(priority: .utility) {
                    ProjectContextReader(home: home, environment: environment, weChat: weChat).read(kinds, focus: focus, since: since, limit: limit)
                }.value
            },
            availability: { kind in
                await Task.detached(priority: .utility) {
                    ProjectContextReader(home: home, environment: environment, weChat: weChat).availability(kind)
                }.value
            },
            isInstalled: { ProjectEngine.executable($0) != nil },
            collectWeChat: { await Task.detached(priority: .utility) { _ = weChat.collect() }.value },
            history: { texts in
                await Task.detached(priority: .utility) { MessageHistoryReader(home: home).read(texts: texts) }.value
            },
            observe: { try await ProjectEngine(kind: $0).observe($1) },
            portrait: { try await ProjectEngine(kind: $0).portrait($2, revising: $1) },
            estimate: { try await ProjectEngine(kind: $0).estimate($1) }
        )
    }
}

/// Where a task or session was put, and who decided. A person's choice always
/// wins, including the choice of no project.
struct ProjectFiling: Codable, Equatable {
    var projectID: UUID?
    var manual: Bool
    var reason = ""
    var confidence: Double = 1
    /// What an engine saw when it found no fit, so it is not asked twice.
    var signature: String? = nil
}

struct ProjectSettings: Codable, Equatable {
    var engine: ProjectEngineKind = .claude
    var sources: Set<ContextSourceKind> = [.tasks, .sessions, .claudeMemory, .codexMemory, .claudeMem, .personal]
    var aboutMe = ""
    /// Written from the person's own messages, only when they ask.
    var personality: Personality? = nil
    /// New messages keep revising it.
    var keepPersonality = true
    var autoFile = true
    var autoBrief = true
    /// Lets briefs read each project’s own note. Off until chosen.
    var shareNotes = false
    /// Nothing leaves this Mac until the person runs Learn my projects.
    var onboarded = false

    init() {}
    init(from decoder: Decoder) throws {
        let v = try decoder.container(keyedBy: CodingKeys.self)
        engine = try v.decodeIfPresent(ProjectEngineKind.self, forKey: .engine) ?? .claude
        sources = try v.decodeIfPresent(Set<ContextSourceKind>.self, forKey: .sources) ?? Self().sources
        aboutMe = try v.decodeIfPresent(String.self, forKey: .aboutMe) ?? ""
        keepPersonality = try v.decodeIfPresent(Bool.self, forKey: .keepPersonality) ?? true
        personality = try v.decodeIfPresent(Personality.self, forKey: .personality)
        autoFile = try v.decodeIfPresent(Bool.self, forKey: .autoFile) ?? true
        autoBrief = try v.decodeIfPresent(Bool.self, forKey: .autoBrief) ?? true
        shareNotes = try v.decodeIfPresent(Bool.self, forKey: .shareNotes) ?? false
        onboarded = try v.decodeIfPresent(Bool.self, forKey: .onboarded) ?? false
    }
}

struct ProjectStats: Equatable {
    var open = 0
    var doneRecently = 0
    /// Nil when there is nothing to measure yet.
    var progress: Double? = nil
    /// Completions per day for 14 days, oldest first.
    var rhythm = [Int](repeating: 0, count: 14)
    var sessions = 0
    var waiting = 0
    var lastActivity: Date? = nil
    var health: ProjectHealth = .quiet
    var nextTaskID: UUID? = nil
}

private struct ProjectFile: Codable {
    var version = 1
    var profiles: [ProjectProfile] = []
    var filings: [String: ProjectFiling] = [:]
    var settings = ProjectSettings()
    /// Optional, so files from before it existed still open.
    var plan: DayPlan? = nil
}

/// Projects are tags plus everything the tag records cannot hold. This store
/// owns that second half, decides where new work belongs, and keeps the
/// numbers every screen reads.
@MainActor
final class ProjectStore: ObservableObject {
    @Published private(set) var profiles: [UUID: ProjectProfile] = [:]
    @Published private(set) var filings: [String: ProjectFiling] = [:]
    @Published private(set) var settings = ProjectSettings()
    @Published private(set) var stats: [UUID: ProjectStats] = [:]
    @Published private(set) var overall = ProjectStats()
    @Published private(set) var membership: [UUID: [UUID]] = [:]
    @Published private(set) var sessionProjects: [String: UUID] = [:]
    @Published private(set) var sessions: [LocalAgentSession] = []
    @Published private(set) var error: String?
    @Published private(set) var learning = false
    @Published private(set) var learnError: String?
    /// Parts read and parts in all, while a portrait is being written.
    @Published private(set) var portraitProgress: (done: Int, total: Int)?
    @Published private(set) var portraitError: String?
    @Published var proposals: [ProjectProposal]?
    @Published private(set) var briefing: Set<UUID> = []
    @Published private(set) var briefErrors: [UUID: String] = [:]
    @Published private(set) var filingNow = false
    @Published private(set) var plan = DayPlan()

    static let confidenceFloor = 0.6
    static let briefLifetime: TimeInterval = 20 * 60 * 60

    let store: AppStore
    let intelligence: ProjectIntelligence
    /// The ones in play. Archived projects stay out of every list and picker.
    var projects: [TaskLabel] { store.labels.filter { !isArchived($0.id) } }
    var archived: [TaskLabel] {
        store.labels.filter { isArchived($0.id) }.sorted { (profiles[$0.id]?.archivedAt ?? .distantPast) > (profiles[$1.id]?.archivedAt ?? .distantPast) }
    }
    func isArchived(_ id: UUID) -> Bool { profiles[id]?.archivedAt != nil }
    /// A task is put away when every project it belongs to is.
    func isArchived(_ task: TaskItem) -> Bool {
        guard let projects = membership[task.id], !projects.isEmpty else { return false }
        return projects.allSatisfy(isArchived)
    }
    var activeTasks: [TaskItem] { store.tasks.filter { !isArchived($0) } }

    private let url: URL
    private var unreadable = false
    private var observers = Set<AnyCancellable>()
    private var lastLabels: [UUID: [UUID]] = [:]
    private var knownLabels = Set<UUID>()
    private var seenOnce = false
    private var saveTask: Task<Void, Never>?
    private var localTask: Task<Void, Never>?
    private var engineTask: Task<Void, Never>?
    private var engineRetryAfter = Date.distantPast
    private var learnTask: Task<Void, Never>?
    private var portraitTask: Task<Void, Never>?
    private var portraitRetryAfter = Date.distantPast
    private var updatingPortrait = false
    private var weChatTask: Task<Void, Never>?
    /// Notifications can be cleared within seconds, so this looks often.
    var weChatInterval: Duration = .seconds(10)
    private var briefQueue: Task<Void, Never>?
    private var described: [ProjectDescriptor] = []
    private var sessionCache: [String: (key: String, result: UUID?)] = [:]
    private var unsaved = false
    private var engineAgain = false
    private var estimateTask: Task<Void, Never>?
    private var estimateRetryAfter = Date.distantPast
    private var briefJobs: [UUID: Task<Void, Never>] = [:]
    private var automaticBrief: UUID?
    private var briefRetryAfter: [UUID: Date] = [:]
    private var queueRetryAfter = Date.distantPast

    init(store: AppStore, directory: URL? = nil, intelligence: ProjectIntelligence? = nil) {
        self.store = store
        self.intelligence = intelligence ?? .live(directory: directory ?? store.directory)
        url = (directory ?? store.directory).appendingPathComponent("projects.json")
        load()
        reconcile()
        followWeChat()
        Publishers.CombineLatest(store.$tasks, store.$labels).dropFirst()
            // One edit often publishes several times. Count once, after the last.
            .debounce(for: .zero, scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.reconcile() }
            .store(in: &observers)
    }

    // MARK: Reading

    func profile(_ id: UUID) -> ProjectProfile { profiles[id] ?? ProjectProfile(id: id) }
    func symbol(_ label: TaskLabel) -> String { ProjectProfile.symbol(profile(label.id).symbol, for: label.name) }
    func label(_ id: UUID?) -> TaskLabel? { id.flatMap { id in store.labels.first { $0.id == id } } }

    /// Subtasks belong wherever their nearest tagged ancestor does.
    func contains(_ task: TaskItem, in projectID: UUID?) -> Bool {
        guard let projectID else { return true }
        return membership[task.id]?.contains(projectID) == true
    }

    func tasks(in projectID: UUID?) -> [TaskItem] { store.tasks.filter { contains($0, in: projectID) } }
    func sessions(in projectID: UUID?) -> [LocalAgentSession] {
        guard let projectID else { return sessions }
        return sessions.filter { sessionProjects[$0.id] == projectID }
    }

    /// Set only while the automatic choice still stands.
    func automaticFiling(_ task: TaskItem) -> ProjectFiling? {
        guard let filing = filings[task.id.uuidString], !filing.manual,
              let projectID = filing.projectID, task.labelIDs.contains(projectID) else { return nil }
        return filing
    }

    var descriptors: [ProjectDescriptor] { descriptors(of: projects) }
    private func descriptors(of labels: [TaskLabel]) -> [ProjectDescriptor] {
        var examples: [UUID: [String]] = [:]
        for task in store.tasks.reversed() where !task.labelIDs.isEmpty {
            // Only learn from choices the person made or left standing by hand.
            guard filings[task.id.uuidString]?.manual ?? true else { continue }
            for id in task.labelIDs where examples[id, default: []].count < 12 { examples[id, default: []].append(task.title) }
        }
        return labels.map { label in
            let profile = profile(label.id)
            return ProjectDescriptor(id: label.id, name: label.name, goal: profile.goal, aliases: profile.aliases,
                                     folders: profile.folders, examples: examples[label.id] ?? [])
        }
    }

    /// Any session, including history that is not part of the inbox.
    func project(of session: LocalAgentSession) -> UUID? {
        if let filing = filings[session.id], filing.manual || filing.projectID != nil {
            return label(filing.projectID)?.id
        }
        // With automatic filing off, only choices already on record count.
        guard settings.autoFile else { return nil }
        let key = "\(session.title)|\(session.directory)"
        if let cached = sessionCache[session.id], cached.key == key { return cached.result }
        let match = ProjectMatcher.match(Self.item(session), projects: described)
        let result = match.flatMap { $0.confidence >= Self.confidenceFloor ? $0.projectID : nil }
        sessionCache[session.id] = (key, result)
        return result
    }
    private func refreshDescribed() {
        // Sessions still know an archived project, so they do not turn up as unfiled.
        let latest = descriptors(of: store.labels)
        guard latest != described else { return }
        described = latest
        sessionCache.removeAll()
    }

    // MARK: Editing

    func update(_ id: UUID, debounce: Bool = false, _ change: (inout ProjectProfile) -> Void) {
        var value = profile(id)
        change(&value)
        guard value != profiles[id] else { return }
        profiles[id] = value
        save(after: debounce ? 0.6 : 0)
        if !debounce { recompute(); scheduleFiling() }
    }

    func updateSettings(_ change: (inout ProjectSettings) -> Void) {
        var value = settings
        change(&value)
        guard value != settings else { return }
        let resumed = value.autoFile && !settings.autoFile
        // Anything already on its way was allowed under the old choices.
        let revoked = value.engine != settings.engine || !settings.sources.isSubset(of: value.sources)
            || (settings.shareNotes && !value.shareNotes)
        let autoFileChanged = value.autoFile != settings.autoFile
        settings = value
        if revoked {
            if learning { learnError = "You changed what can be read, so learning stopped. Start it again when you’re ready." }
            cancelEngineWork()
        }
        if !value.autoFile { localTask?.cancel(); engineTask?.cancel() }
        if autoFileChanged { recompute() }
        if !value.keepPersonality, updatingPortrait { portraitTask?.cancel() }
        if !value.autoBrief { cancelAutomaticBriefs() }
        if revoked { briefRetryAfter = [:]; queueRetryAfter = .distantPast; engineRetryAfter = .distantPast }
        save(after: 0.4)
        followWeChat()
        if resumed || revoked { scheduleFiling() }
    }

    @discardableResult
    func create(name: String, color: TaskLabelColor, symbol: String, goal: String = "") -> UUID? {
        let id = UUID()
        guard store.addLabel(id: id, name: name, color: color) else { return nil }
        var profile = ProjectProfile(id: id)
        profile.symbol = symbol
        profile.goal = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        profiles[id] = profile
        save()
        reconcile()
        return id
    }

    /// The last tag is the most recently added project, so new ones cycle hues.
    var nextColor: TaskLabelColor {
        let used = Dictionary(grouping: projects, by: \.color).mapValues(\.count)
        return TaskLabelColor.allCases.min { (used[$0] ?? 0) < (used[$1] ?? 0) } ?? .blue
    }

    /// Puts a project away without touching anything in it. Restore brings it back whole.
    func setArchived(_ id: UUID, _ archived: Bool, now: Date = Date()) {
        guard label(id) != nil, isArchived(id) != archived else { return }
        if archived { briefJobs[id]?.cancel() }
        update(id) { $0.archivedAt = archived ? now : nil }
        refreshDay()
    }

    func setSession(_ session: LocalAgentSession, project: UUID?) {
        filings[session.id] = ProjectFiling(projectID: project, manual: true)
        save()
        recompute()
    }

    /// A saved link follows your choice, or the task it is linked to.
    func project(ofLink id: UUID) -> UUID? {
        if let filing = filings["link:\(id.uuidString)"] { return label(filing.projectID)?.id }
        return store.tasks.first { $0.linkedSessionID == id && membership[$0.id] != nil }.flatMap { membership[$0.id]?.first }
    }
    func setLink(_ id: UUID, project: UUID?) {
        filings["link:\(id.uuidString)"] = ProjectFiling(projectID: project, manual: true)
        save()
    }

    /// Replaces every tag. One task, one project, is the ordinary case.
    @discardableResult
    func setTask(_ id: UUID, project: UUID?) -> Bool {
        guard store.setTaskLabels(id: id, labelIDs: project.map { [$0] } ?? []) else { return false }
        filings[id.uuidString] = ProjectFiling(projectID: project, manual: true)
        lastLabels[id] = project.map { [$0] } ?? []
        save()
        reconcile()
        return true
    }

    // MARK: Keeping up with tasks

    /// Learns from tag changes made anywhere, then refreshes every number.
    func reconcile() {
        let labelIDs = Set(store.labels.map(\.id))
        let taskIDs = Set(store.tasks.map(\.id))
        var changed = false
        for task in store.tasks {
            let key = task.id.uuidString
            let filing = filings[key]
            let previous = lastLabels[task.id]
            if let filing, let projectID = filing.projectID, !task.labelIDs.contains(projectID) {
                if !labelIDs.contains(projectID) {
                    // The project itself is gone, which says nothing about this task.
                    filings[key] = nil
                } else {
                    filings[key] = ProjectFiling(projectID: task.labelIDs.first, manual: true)
                }
                changed = true
            } else if filing?.projectID == nil, let first = task.labelIDs.first, filing != nil {
                filings[key] = ProjectFiling(projectID: first, manual: true)
                changed = true
            } else if filing == nil, task.labelIDs.isEmpty, let previous, !previous.isEmpty,
                      previous.contains(where: labelIDs.contains) {
                filings[key] = ProjectFiling(projectID: nil, manual: true)
                changed = true
            }
        }
        lastLabels = Dictionary(uniqueKeysWithValues: store.tasks.map { ($0.id, $0.labelIDs) })
        if !seenOnce {
            seenOnce = true
            let kept = store.undoTaskIDs.union(taskIDs)
            let stale = filings.keys.filter { UUID(uuidString: $0).map { !kept.contains($0) } ?? false }
            stale.forEach { filings[$0] = nil }
            let gone = Set(plan.due.keys).union(plan.estimates.keys).filter { UUID(uuidString: $0).map { !kept.contains($0) } ?? true }
            gone.forEach { plan.due[$0] = nil; plan.estimates[$0] = nil }
            changed = changed || !stale.isEmpty || !gone.isEmpty
        }
        if labelIDs != knownLabels {
            // Goals and notes outlive a removed tag so Undo brings back everything.
            knownLabels = labelIDs
            sessionCache.removeAll()
        }
        if changed { save() }
        recompute()
        refreshDay()
        scheduleFiling()
    }

    func updateSessions(_ value: [LocalAgentSession]) {
        guard value != sessions else { return }
        sessions = value
        recompute()
        scheduleFiling()
    }

    private func recompute(now: Date = Date()) {
        let byID = Dictionary(store.tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var members: [UUID: [UUID]] = [:]
        for task in store.tasks {
            var current: TaskItem? = task
            var visited = Set<UUID>()
            while let candidate = current, visited.insert(candidate.id).inserted {
                if !candidate.labelIDs.isEmpty { members[task.id] = candidate.labelIDs; break }
                current = candidate.parentID.flatMap { byID[$0] }
            }
        }
        if members != membership { membership = members }

        refreshDescribed()
        var filed: [String: UUID] = [:]
        for session in sessions { filed[session.id] = project(of: session) }
        if filed != sessionProjects { sessionProjects = filed }

        var tasksByProject: [UUID: [TaskItem]] = [:]
        for task in store.tasks { for id in members[task.id] ?? [] { tasksByProject[id, default: []].append(task) } }
        let sessionsByProject = Dictionary(grouping: sessions.filter { filed[$0.id] != nil }) { filed[$0.id]! }
        var next: [UUID: ProjectStats] = [:]
        for label in store.labels {
            next[label.id] = Self.stats(tasks: tasksByProject[label.id] ?? [], sessions: sessionsByProject[label.id] ?? [],
                                        profile: profiles[label.id], now: now)
        }
        if next != stats { stats = next }
        let all = Self.stats(tasks: activeTasks, sessions: sessions, profile: nil, now: now)
        if all != overall { overall = all }
    }

    static func stats(tasks: [TaskItem], sessions: [LocalAgentSession], profile: ProjectProfile?, now: Date) -> ProjectStats {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        var result = ProjectStats()
        let open = tasks.filter { !$0.completed }
        result.open = open.count
        for task in tasks {
            guard task.completed, let date = task.completedAt else { continue }
            if now.timeIntervalSince(date) < 30 * 86_400 { result.doneRecently += 1 }
            let age = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: today).day ?? 99
            if (0..<14).contains(age) { result.rhythm[13 - age] += 1 }
        }
        let milestones = profile?.milestones ?? []
        if !milestones.isEmpty {
            result.progress = Double(milestones.filter(\.done).count) / Double(milestones.count)
        } else if result.open + result.doneRecently > 0 {
            result.progress = Double(result.doneRecently) / Double(result.open + result.doneRecently)
        }
        result.sessions = sessions.count
        // The same rule as the inbox, so the two never disagree.
        result.waiting = sessions.filter(\.awaitingReply).count
        result.lastActivity = (tasks.flatMap { [$0.createdAt, $0.completedAt].compactMap { $0 } } + sessions.map(\.modifiedAt)).max()
        let roots = Set(open.map(\.id))
        result.nextTaskID = (open.first { $0.horizon == .shortTerm && !($0.parentID.map(roots.contains) ?? false) } ?? open.first)?.id
        if result.waiting > 0 { result.health = .needsYou }
        else if let brief = profile?.brief, now.timeIntervalSince(brief.generatedAt) < 7 * 86_400 { result.health = brief.health }
        else if let last = result.lastActivity, now.timeIntervalSince(last) < 7 * 86_400 { result.health = .moving }
        return result
    }

    // MARK: Filing

    private static func item(_ task: TaskItem) -> FilingItem {
        FilingItem(id: task.id.uuidString, title: task.title, detail: String(task.notes.prefix(300)))
    }
    private static func item(_ session: LocalAgentSession) -> FilingItem {
        FilingItem(id: session.id, title: session.title, directory: session.directory)
    }

    /// Untagged, open, and without a decision or a tagged ancestor.
    private var unfiledTasks: [TaskItem] {
        store.tasks.filter {
            !$0.completed && !$0.isSample && $0.labelIDs.isEmpty && membership[$0.id] == nil
                && filings[$0.id.uuidString]?.manual != true
        }
    }

    /// Who sits under whom, safe against a loop in damaged data.
    private struct TaskTree {
        private let parents: [UUID: UUID]
        init(_ tasks: [TaskItem]) {
            parents = Dictionary(tasks.compactMap { task in task.parentID.map { (task.id, $0) } }, uniquingKeysWith: { first, _ in first })
        }
        private func ancestors(of id: UUID) -> [UUID] {
            var result: [UUID] = [], current = parents[id], seen = Set<UUID>()
            while let id = current, seen.insert(id).inserted { result.append(id); current = parents[id] }
            return result
        }
        func parentsFirst(_ tasks: [TaskItem]) -> [TaskItem] {
            tasks.enumerated().map { ($0.element, ancestors(of: $0.element.id).count, $0.offset) }
                .sorted { ($0.1, $0.2) < ($1.1, $1.2) }.map(\.0)
        }
        func hasAncestor(of id: UUID, in decisions: [UUID: UUID]) -> Bool {
            ancestors(of: id).contains { decisions[$0] != nil }
        }
    }

    private func scheduleFiling() {
        guard settings.autoFile, !projects.isEmpty, !unreadable else { return }
        localTask?.cancel()
        localTask = Task { [weak self] in
            // Typing a title saves as it goes. Wait for the words to settle.
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            self?.fileLocally()
        }
    }

    /// Instant, private, and enough for most titles.
    func fileLocally() {
        guard settings.autoFile else { return }
        let described = descriptors
        var decisions: [UUID: UUID] = [:]
        var records: [String: ProjectFiling] = [:]
        let tree = TaskTree(store.tasks)
        // Parents first, so their subtasks inherit instead of being tagged too.
        for task in tree.parentsFirst(unfiledTasks) {
            guard !tree.hasAncestor(of: task.id, in: decisions), let match = ProjectMatcher.match(Self.item(task), projects: described),
                  let projectID = match.projectID, match.confidence >= Self.confidenceFloor else { continue }
            decisions[task.id] = projectID
            records[task.id.uuidString] = ProjectFiling(projectID: projectID, manual: false, reason: match.reason, confidence: match.confidence)
        }
        apply(decisions, records: records)
        scheduleEngineFiling()
    }

    /// False when the tasks could not be saved.
    @discardableResult
    private func apply(_ decisions: [UUID: UUID], records: [String: ProjectFiling]) -> Bool {
        guard !decisions.isEmpty else { return true }
        let filed = store.fileTasks(decisions)
        guard !filed.isEmpty else { return false }
        for id in filed {
            filings[id.uuidString] = records[id.uuidString]
            lastLabels[id] = decisions[id].map { [$0] } ?? []
        }
        save()
        recompute()
        return true
    }

    private var projectSignature: String { projects.map(\.name).sorted().joined(separator: "|") }

    private func scheduleEngineFiling() {
        guard settings.onboarded, settings.autoFile, Date() > engineRetryAfter else { return }
        guard engineTask == nil else { engineAgain = true; return }
        engineAgain = false
        engineTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if !Task.isCancelled { await self?.fileWithEngine() }
            guard let self else { return }
            self.engineTask = nil
            // Something changed, or was left over, while the last request ran.
            if self.engineAgain { self.scheduleEngineFiling() }
        }
    }

    /// Asks the chosen engine only about what the local rules could not place.
    func fileWithEngine(now: Date = Date()) async {
        guard settings.onboarded, settings.autoFile, intelligence.isInstalled(settings.engine) else { return }
        let names = projectSignature
        func undecided(_ item: FilingItem) -> Bool { filings[item.id]?.signature != "\(item.title)#\(names)" }
        // Parents first, so a long list never asks about a subtask a batch early.
        var items = TaskTree(store.tasks).parentsFirst(unfiledTasks).map(Self.item).filter(undecided)
        if settings.sources.contains(.sessions) {
            items += sessions.filter {
                now.timeIntervalSince($0.modifiedAt) < 14 * 86_400 && sessionProjects[$0.id] == nil && filings[$0.id]?.manual != true
            }.map(Self.item).filter(undecided)
        }
        if items.count > 40 { engineAgain = true }
        items = Array(items.prefix(40))
        guard !items.isEmpty else { return }
        let engine = settings.engine
        filingNow = true
        defer { filingNow = false }
        let results = try? await intelligence.file(engine, items, descriptors)
        // The person may have changed their mind, or the words, in the meantime.
        guard !Task.isCancelled, settings.autoFile, settings.engine == engine else { return }
        guard projectSignature == names else { engineAgain = true; return }
        guard let results else {
            // Offline or signed out. Local rules keep working in the meantime.
            engineRetryAfter = now.addingTimeInterval(600)
            return
        }
        let known = Set(projects.map(\.id))
        let byItem = Dictionary(results.map { ($0.itemID, $0) }, uniquingKeysWith: { first, _ in first })
        var decisions: [UUID: UUID] = [:]
        var records: [String: ProjectFiling] = [:]
        let waiting = Dictionary(unfiledTasks.map { ($0.id.uuidString, Self.item($0)) }, uniquingKeysWith: { first, _ in first })
        let present = Dictionary(sessions.map { ($0.id, Self.item($0)) }, uniquingKeysWith: { first, _ in first })
        for item in items where filings[item.id]?.manual != true {
            // An answer about the old title says nothing about the new one.
            guard (waiting[item.id] ?? present[item.id]) == item else {
                if waiting[item.id] != nil { engineAgain = true }
                continue
            }
            let result = byItem[item.id]
            guard let projectID = result?.projectID, known.contains(projectID), let result,
                  result.confidence >= Self.confidenceFloor else {
                filings[item.id] = ProjectFiling(projectID: nil, manual: false, signature: "\(item.title)#\(names)")
                continue
            }
            let filing = ProjectFiling(projectID: projectID, manual: false, reason: result.reason, confidence: result.confidence)
            if waiting[item.id] != nil, let id = UUID(uuidString: item.id) {
                decisions[id] = projectID
                records[item.id] = filing
            } else if UUID(uuidString: item.id) == nil {
                filings[item.id] = filing
            }
        }
        // A subtask inherits from a parent filed in the same answer.
        let tree = TaskTree(store.tasks)
        decisions = decisions.filter { !tree.hasAncestor(of: $0.key, in: decisions) }
        if !apply(decisions, records: records) {
            // Asking again would cost the same and fail the same way.
            engineRetryAfter = now.addingTimeInterval(600)
            engineAgain = false
        }
        save()
        recompute()
    }

    // MARK: Today

    func due(_ task: TaskItem) -> String? { plan.due[task.id.uuidString] }
    func setDue(_ id: UUID, _ date: Date?, now: Date = Date()) {
        plan.due[id.uuidString] = date.map { DayPlan.day($0) }
        save()
        refreshDay(now: now)
    }
    func setMinutes(_ id: UUID, _ minutes: Int?, now: Date = Date()) {
        plan.estimates[id.uuidString] = minutes.map { TaskEstimate(minutes: $0, manual: true) }
        save()
        refreshDay(now: now)
    }
    func setBig(_ id: UUID, now: Date = Date()) {
        plan.big = .init(day: DayPlan.day(now), taskID: id, chosen: true, settled: true)
        save()
    }
    /// Lets the longest open task take over again, for a finished or unwanted pick.
    func pickBigAgain(now: Date = Date()) {
        let current = plan.big?.taskID
        let open = activeTasks.filter { $0.id != current && !$0.completed }
        guard let task = DayView.biggest(open, plan: plan, today: DayPlan.day(now)) else { return }
        setBig(task.id, now: now)
    }
    func today(now: Date = Date()) -> DayView { DayView.make(activeTasks, plan: plan, today: DayPlan.day(now)) }

    /// Picks one big thing for a new day and then leaves it alone. Finishing it
    /// keeps it on the page, so the day's win stays in view.
    func refreshDay(now: Date = Date()) {
        let today = DayPlan.day(now)
        let tasks = activeTasks
        let candidates = DayView.candidates(tasks, plan: plan, today: today)
        let unknown = candidates.filter { plan.estimate($0) == nil && !$0.isSample }
        let asks = settings.onboarded && settings.sources.contains(.tasks) && now > estimateRetryAfter && intelligence.isInstalled(settings.engine)
        if asks, !unknown.isEmpty { scheduleEstimates() }
        if let big = plan.big, big.day == today, let task = tasks.first(where: { $0.id == big.taskID }),
           big.settled || task.completed { return }
        let pick = DayView.biggest(tasks, plan: plan, today: today).map {
            DayPlan.Pick(day: today, taskID: $0.id, settled: unknown.isEmpty || !asks)
        }
        guard pick != plan.big else { return }
        plan.big = pick
        save(after: 0.4)
    }

    private func scheduleEstimates() {
        guard estimateTask == nil else { return }
        estimateTask = Task { [weak self] in
            // New tasks often arrive in a burst. Ask about them together.
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if !Task.isCancelled { await self?.estimateTasks() }
            self?.estimateTask = nil
            // A long list goes out in batches, so ask again if any are left.
            if !Task.isCancelled { self?.refreshDay() }
        }
    }

    func estimateTasks(now: Date = Date()) async {
        guard settings.onboarded, settings.sources.contains(.tasks), intelligence.isInstalled(settings.engine) else { return }
        let items = DayView.candidates(activeTasks, plan: plan, today: DayPlan.day(now))
            .filter { plan.estimate($0) == nil && !$0.isSample }.prefix(40).map(Self.item)
        guard !items.isEmpty else { return }
        let answer = try? await intelligence.estimate(settings.engine, Array(items))
        guard !Task.isCancelled else { return }
        // Skipped rows wait too, or the same question would go out on every edit.
        if (answer?.count ?? 0) < items.count { estimateRetryAfter = now.addingTimeInterval(3600) }
        for item in items {
            // Your own number may have arrived in the meantime.
            guard let minutes = answer?[item.id], plan.estimates[item.id]?.manual != true else { continue }
            plan.estimates[item.id] = TaskEstimate(minutes: minutes, title: item.title)
        }
        save()
        refreshDay(now: now)
    }

    // MARK: Learning and briefs

    func learn() {
        guard !learning else { return }
        learning = true
        learnError = nil
        learnTask = Task { [weak self] in
            await self?.runLearning()
            self?.learning = false
        }
    }
    func cancelLearning() { learnTask?.cancel() }

    private func cancelAutomaticBriefs() {
        briefQueue?.cancel()
        if let automaticBrief { briefJobs[automaticBrief]?.cancel() }
    }
    private func cancelEngineWork() {
        learnTask?.cancel()
        portraitTask?.cancel()
        engineTask?.cancel()
        estimateTask?.cancel()
        briefQueue?.cancel()
        briefJobs.values.forEach { $0.cancel() }
    }
    /// Quitting. Saves what is pending and leaves no model running.
    func shutdown() {
        flush()
        localTask?.cancel()
        weChatTask?.cancel()
        cancelEngineWork()
        ProjectEngine.stopAll()
    }

    /// Runs only while the WeChat switch is on, even with the panel closed.
    private func followWeChat() {
        guard settings.sources.contains(.weChat) else {
            weChatTask?.cancel()
            weChatTask = nil
            return
        }
        guard weChatTask == nil else { return }
        let collect = intelligence.collectWeChat, interval = weChatInterval
        weChatTask = Task {
            while !Task.isCancelled {
                await collect()
                do { try await Task.sleep(for: interval, tolerance: interval / 5) } catch { return }
            }
        }
    }

    private func context(focus: ProjectDescriptor?, days: Double, limit: Int) async -> [ContextExcerpt] {
        let kinds = settings.sources.subtracting([.tasks, .personal, .email])
        var result = await intelligence.read(kinds, focus, Date().addingTimeInterval(-days * 86_400), limit)
        if settings.sources.contains(.personal) {
            // An engine cuts each excerpt short, so longer text goes in pieces.
            result.insert(contentsOf: Self.pieces(settings.aboutMe, "About me") + Self.pieces(settings.personality?.text ?? "", "Personality"), at: 0)
        }
        return result
    }

    private static func pieces(_ text: String, _ title: String) -> [ContextExcerpt] {
        var pieces: [String] = []
        for paragraph in text.components(separatedBy: "\n\n") {
            var rest = Substring(paragraph.trimmingCharacters(in: .whitespacesAndNewlines))
            while !rest.isEmpty {
                let next = String(rest.prefix(850))
                rest = rest.dropFirst(850)
                if let last = pieces.last, last.count + next.count < 850 { pieces[pieces.count - 1] = last + "\n" + next } else { pieces.append(next) }
            }
        }
        return pieces.prefix(8).map { ContextExcerpt(source: .personal, title: title, text: $0) }
    }

    // MARK: Personality

    func writePortrait() {
        guard portraitTask == nil else { return }
        portraitProgress = (0, 0)
        portraitTask = Task { [weak self] in
            await self?.runPortrait()
            self?.portraitTask = nil
        }
    }
    func cancelPortrait() { portraitTask?.cancel() }

    /// Called as the panel opens. About once a day, new messages are read and
    /// the portrait is revised, never rewritten from nothing.
    func refreshPortrait(now: Date = Date()) {
        guard settings.keepPersonality, let portrait = settings.personality, portraitTask == nil, now > portraitRetryAfter,
              now.timeIntervalSince(portrait.generatedAt) > Self.briefLifetime else { return }
        portraitRetryAfter = now.addingTimeInterval(3600)
        updatingPortrait = true
        portraitTask = Task { [weak self] in
            await self?.updatePortrait()
            self?.updatingPortrait = false
            self?.portraitTask = nil
        }
    }

    func updatePortrait() async {
        let engine = settings.engine
        guard let old = settings.personality, intelligence.isInstalled(engine) else { return }
        let new = await intelligence.history(true).since(old)
        // A handful of messages says nothing new. They wait for the next look.
        guard !Task.isCancelled, new.lines.count >= 20 else { return }
        let (parts, used) = new.parts()
        let (notes, failed, stopped) = await observations(engine, parts) {}
        // A part that failed would be skipped for good, so all of it waits.
        guard !Task.isCancelled, failed == 0, stopped == nil else { return }
        guard let text = try? await intelligence.portrait(engine, old.text, notes), !Task.isCancelled,
              // Someone typing in it, or deleting it, wins over an update.
              settings.personality == old else { return }
        var portrait = old
        portrait.text = text
        portrait.messages += used
        portrait.generatedAt = Date()
        portrait.include(new)
        updateSettings { $0.personality = portrait }
        flush()
    }

    func runPortrait() async {
        portraitError = nil
        defer { portraitProgress = nil }
        let engine = settings.engine
        guard intelligence.isInstalled(engine) else { portraitError = "\(engine.title) isn’t installed on this Mac."; return }
        let history = await intelligence.history(true)
        let (parts, used) = history.parts()
        guard !Task.isCancelled else { return }
        guard history.lines.count >= 30 else {
            portraitError = history.messages == .needsPermission || history.weChat == .needsPermission
                ? "bist can’t open your messages yet. Allow Full Disk Access, then reopen bist."
                : "There aren’t enough of your messages on this Mac to say anything true."
            return
        }
        portraitProgress = (0, parts.count)
        let (notes, failed, stopped) = await observations(engine, parts) { [weak self] in
            self?.portraitProgress = (min(parts.count, (self?.portraitProgress?.done ?? 0) + 1), parts.count)
        }
        guard !Task.isCancelled else { return }
        if let stopped { portraitError = Self.message(stopped); return }
        guard failed * 2 <= parts.count else { portraitError = "Too much of your history couldn’t be read. Try again in a moment."; return }
        do {
            let text = try await intelligence.portrait(engine, "", notes)
            guard !Task.isCancelled else { return }
            var gaps: [String] = []
            if used < history.lines.count { gaps.append("An even sample, because the full history is too long") }
            if failed > 0 { gaps.append("\(failed) of \(parts.count) parts failed") }
            if history.packed > 0 { gaps.append("\(history.packed.formatted()) WeChat messages were compressed and couldn’t be read") }
            var portrait = Personality(text: text, messages: used, weChat: 0, generatedAt: Date(), gaps: gaps.joined(separator: ". "))
            portrait.include(history)
            updateSettings { $0.personality = portrait }
            flush()
        } catch {
            if !Task.isCancelled { portraitError = Self.message(error) }
        }
    }

    private func observations(_ engine: ProjectEngineKind, _ parts: [String], progress: @MainActor () -> Void) async -> (notes: [String], failed: Int, stopped: Error?) {
        var notes = [[String]](repeating: [], count: parts.count)
        var failed = 0
        var stopped: Error?
        let observe = intelligence.observe
        // Three at a time is quick without tripping the plan's rate limit.
        await withTaskGroup(of: (Int, Result<[String], Error>).self) { group in
            var next = 0
            func add() {
                guard next < parts.count, stopped == nil, !Task.isCancelled else { return }
                let index = next, part = parts[index]
                next += 1
                group.addTask {
                    do { return (index, .success(try await observe(engine, part))) } catch { return (index, .failure(error)) }
                }
            }
            for _ in 0..<3 { add() }
            for await (index, result) in group {
                switch result {
                case .success(let found): notes[index] = found
                case .failure(let error):
                    failed += 1
                    let known = error as? ProjectEngineError
                    // Every other part would fail the same way.
                    if known == .usageLimit || known == .notSignedIn || known == .notInstalled { stopped = error }
                }
                if !Task.isCancelled { progress() }
                add()
            }
        }
        return (notes.flatMap { $0 }, failed, stopped)
    }

    private func runLearning() async {
        guard intelligence.isInstalled(settings.engine) else {
            learnError = "\(settings.engine.title) isn’t installed on this Mac. Choose the other one, or install its command line app."
            return
        }
        let excerpts = await context(focus: nil, days: 90, limit: 140)
        guard !Task.isCancelled else { return }
        do {
            let found = try await intelligence.discover(settings.engine, descriptors, excerpts,
                                                        store.tasks.filter { !$0.completed }.map(\.title))
            guard !Task.isCancelled else { return }
            let names = Set(store.labels.map { $0.name.lowercased() })
            proposals = found.filter { $0.existingID != nil || !names.contains($0.name.lowercased()) }
        } catch {
            if !Task.isCancelled { learnError = Self.message(error) }
        }
    }

    /// Existing goals and symbols are the person's own words, so a proposal
    /// only fills gaps and adds words and folders.
    func accept(_ accepted: [ProjectProposal]) {
        for proposal in accepted {
            if let id = proposal.existingID, store.labels.contains(where: { $0.id == id }) {
                var value = profile(id)
                if value.goal.isEmpty { value.goal = proposal.goal }
                if value.symbol == ProjectProfile(id: id).symbol { value.symbol = proposal.symbol }
                value.aliases = Self.merged(value.aliases, proposal.aliases)
                value.folders = Self.merged(value.folders, proposal.folders)
                profiles[id] = value
            } else {
                let id = UUID()
                guard store.addLabel(id: id, name: String(proposal.name.prefix(40)), color: proposal.color) else { continue }
                var value = ProjectProfile(id: id)
                value.symbol = proposal.symbol
                value.goal = proposal.goal
                value.aliases = proposal.aliases
                value.folders = proposal.folders
                profiles[id] = value
            }
        }
        proposals = nil
        settings.onboarded = true
        sessionCache.removeAll()
        save()
        reconcile()
        refreshStaleBriefs()
    }

    private static func merged(_ old: [String], _ new: [String]) -> [String] {
        var seen = Set(old.map { $0.lowercased() })
        return old + new.filter { seen.insert($0.lowercased()).inserted }
    }

    /// Called as the panel opens. Works through the oldest briefs one by one.
    func refreshStaleBriefs(now: Date = Date()) {
        guard settings.onboarded, settings.autoBrief, briefQueue == nil, now > queueRetryAfter else { return }
        let due = projects.map(\.id).filter { id in
            guard now > briefRetryAfter[id] ?? .distantPast else { return false }
            let value = stats[id] ?? ProjectStats()
            guard value.open + value.doneRecently + value.sessions > 0 else { return false }
            return profiles[id]?.brief.map { now.timeIntervalSince($0.generatedAt) > Self.briefLifetime } ?? true
        }.sorted { (profiles[$0]?.brief?.generatedAt ?? .distantPast) < (profiles[$1]?.brief?.generatedAt ?? .distantPast) }
        guard !due.isEmpty else { return }
        briefQueue = Task { [weak self] in
            var failures = 0
            for id in due.prefix(8) {
                guard !Task.isCancelled, let self else { break }
                self.automaticBrief = id
                await self.refreshBrief(id)
                self.automaticBrief = nil
                if Task.isCancelled { break }
                guard self.briefErrors[id] != nil else { failures = 0; continue }
                // One bad project waits an hour. Two in a row means the model is out.
                self.briefRetryAfter[id] = Date().addingTimeInterval(3600)
                failures += 1
                if failures == 2 { self.queueRetryAfter = Date().addingTimeInterval(1800); break }
            }
            self?.briefQueue = nil
        }
    }

    func refreshBrief(_ id: UUID) async {
        guard label(id) != nil, briefJobs[id] == nil else { return }
        let job = Task { await self.writeBrief(id) }
        briefJobs[id] = job
        await job.value
        briefJobs[id] = nil
    }

    private func writeBrief(_ id: UUID) async {
        guard label(id) != nil else { return }
        guard intelligence.isInstalled(settings.engine) else {
            briefErrors[id] = "\(settings.engine.title) isn’t installed on this Mac."
            return
        }
        briefing.insert(id)
        briefErrors[id] = nil
        defer { briefing.remove(id) }
        guard let descriptor = descriptors.first(where: { $0.id == id }) else { return }
        let excerpts = await context(focus: descriptor, days: 21, limit: 40)
        // Turning a source off cancels this, so nothing already read is sent.
        guard !Task.isCancelled else { return }
        let members = tasks(in: id)
        let recent = members.filter { $0.completed && ($0.completedAt.map { Date().timeIntervalSince($0) < 21 * 86_400 } ?? false) }
        do {
            let brief = try await intelligence.brief(settings.engine, descriptor, settings.shareNotes ? profile(id).note : "",
                                                     members.filter { !$0.completed }.map(\.title), recent.map(\.title), excerpts,
                                                     settings.sources.contains(.email) && settings.engine == .claude)
            guard !Task.isCancelled, store.labels.contains(where: { $0.id == id }) else { return }
            briefRetryAfter[id] = nil
            queueRetryAfter = .distantPast
            update(id) { $0.brief = brief }
        } catch {
            if !Task.isCancelled { briefErrors[id] = Self.message(error) }
        }
    }

    private static func message(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? "That didn’t finish. Try again in a moment."
    }

    // MARK: Disk

    private func load() {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let file = try decoder.decode(ProjectFile.self, from: Data(contentsOf: url))
            profiles = Dictionary(file.profiles.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            filings = file.filings
            settings = file.settings
            plan = file.plan ?? DayPlan()
        } catch {
            // Never write over something we could not read.
            unreadable = true
            self.error = "Couldn’t read project details. The file is unchanged at \(url.path)."
        }
    }

    private func save(after delay: Double = 0) {
        unsaved = true
        saveTask?.cancel()
        saveTask = nil
        guard delay > 0 else { write(); return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.write()
            self?.saveTask = nil
        }
    }

    /// Finishes a pending note save before the panel closes or the app quits.
    @discardableResult
    func flush() -> Bool {
        guard unsaved else { return true }
        save()
        return !unsaved
    }

    private func write() {
        guard !unreadable, store.prepareForAuxiliaryWrite() else { return }
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let file = ProjectFile(profiles: profiles.values.sorted { $0.id.uuidString < $1.id.uuidString },
                                   filings: filings, settings: settings, plan: plan)
            try encoder.encode(file).write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            unsaved = false
            if error != nil { error = nil }
        } catch {
            self.error = "Couldn’t save project details. Check the data folder and retry."
        }
    }
}
