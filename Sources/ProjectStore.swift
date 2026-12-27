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

    static func live(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                     environment: [String: String] = ProcessInfo.processInfo.environment) -> Self {
        Self(
            file: { try await ProjectEngine(kind: $0).file($1, projects: $2) },
            discover: { try await ProjectEngine(kind: $0).discover(existing: $1, context: $2, openTasks: $3) },
            brief: { kind, project, note, open, done, context, email in
                try await ProjectEngine(kind: kind).brief(for: project, note: note, openTasks: open,
                                                          recentlyDone: done, context: context, includeEmail: email)
            },
            read: { kinds, focus, since, limit in
                await Task.detached(priority: .utility) {
                    ProjectContextReader(home: home, environment: environment).read(kinds, focus: focus, since: since, limit: limit)
                }.value
            },
            availability: { kind in
                await Task.detached(priority: .utility) {
                    ProjectContextReader(home: home, environment: environment).availability(kind)
                }.value
            },
            isInstalled: { ProjectEngine.executable($0) != nil }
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
    var autoFile = true
    var autoBrief = true
    /// Nothing leaves this Mac until the person runs Learn my projects.
    var onboarded = false

    init() {}
    init(from decoder: Decoder) throws {
        let v = try decoder.container(keyedBy: CodingKeys.self)
        engine = try v.decodeIfPresent(ProjectEngineKind.self, forKey: .engine) ?? .claude
        sources = try v.decodeIfPresent(Set<ContextSourceKind>.self, forKey: .sources) ?? Self().sources
        aboutMe = try v.decodeIfPresent(String.self, forKey: .aboutMe) ?? ""
        autoFile = try v.decodeIfPresent(Bool.self, forKey: .autoFile) ?? true
        autoBrief = try v.decodeIfPresent(Bool.self, forKey: .autoBrief) ?? true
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
    @Published var proposals: [ProjectProposal]?
    @Published private(set) var briefing: Set<UUID> = []
    @Published private(set) var briefErrors: [UUID: String] = [:]
    @Published private(set) var filingNow = false

    static let confidenceFloor = 0.6
    static let briefLifetime: TimeInterval = 20 * 60 * 60

    let store: AppStore
    let intelligence: ProjectIntelligence
    var projects: [TaskLabel] { store.labels }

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
    private var briefQueue: Task<Void, Never>?
    private var described: [ProjectDescriptor] = []
    private var describedKey = ""
    private var sessionCache: [String: (key: String, result: UUID?)] = [:]

    init(store: AppStore, directory: URL? = nil, intelligence: ProjectIntelligence = .live()) {
        self.store = store
        self.intelligence = intelligence
        url = (directory ?? store.directory).appendingPathComponent("projects.json")
        load()
        reconcile()
        Publishers.CombineLatest(store.$tasks, store.$labels).dropFirst()
            .receive(on: DispatchQueue.main)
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

    func descriptor(_ label: TaskLabel) -> ProjectDescriptor {
        let profile = profile(label.id)
        let examples = store.tasks.reversed().filter { task in
            // Only learn from choices the person made or left standing by hand.
            task.labelIDs.contains(label.id) && filings[task.id.uuidString].map { $0.manual } ?? true
        }.prefix(12).map(\.title)
        return ProjectDescriptor(id: label.id, name: label.name, goal: profile.goal,
                                 aliases: profile.aliases, folders: profile.folders, examples: Array(examples))
    }
    var descriptors: [ProjectDescriptor] { store.labels.map(descriptor) }

    /// Any session, including history that is not part of the inbox.
    func project(of session: LocalAgentSession) -> UUID? {
        if let filing = filings[session.id], filing.manual || filing.projectID != nil {
            return label(filing.projectID)?.id
        }
        let key = "\(session.title)|\(session.directory)|\(describedKey)"
        if let cached = sessionCache[session.id], cached.key == key { return cached.result }
        let match = ProjectMatcher.match(Self.item(session), projects: described)
        let result = match.flatMap { $0.confidence >= Self.confidenceFloor ? $0.projectID : nil }
        sessionCache[session.id] = (key, result)
        return result
    }
    private func refreshDescribed() {
        // Examples follow task titles, so sessions only re-match on real changes.
        described = descriptors
        describedKey = described.map { ([$0.name] + $0.aliases + $0.folders).joined(separator: ",") }.joined(separator: ";")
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
        settings = value
        save(after: 0.4)
        if resumed { scheduleFiling() }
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
        let used = Dictionary(grouping: store.labels, by: \.color).mapValues(\.count)
        return TaskLabelColor.allCases.min { (used[$0] ?? 0) < (used[$1] ?? 0) } ?? .blue
    }

    func setSession(_ session: LocalAgentSession, project: UUID?) {
        filings[session.id] = ProjectFiling(projectID: project, manual: true)
        save()
        recompute()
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
            changed = changed || !stale.isEmpty
        }
        if labelIDs != knownLabels {
            // Goals and notes outlive a removed tag so Undo brings back everything.
            knownLabels = labelIDs
            sessionCache.removeAll()
        }
        if changed { save() }
        recompute()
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

        var next: [UUID: ProjectStats] = [:]
        for label in store.labels {
            next[label.id] = Self.stats(tasks: store.tasks.filter { members[$0.id]?.contains(label.id) == true },
                                        sessions: sessions.filter { filed[$0.id] == label.id },
                                        profile: profiles[label.id], now: now)
        }
        if next != stats { stats = next }
        let all = Self.stats(tasks: store.tasks, sessions: sessions, profile: nil, now: now)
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
        // An old unanswered question is history, not something waiting today.
        result.waiting = sessions.filter { $0.needsInput || ($0.awaitingReply && now.timeIntervalSince($0.modifiedAt) < 3 * 86_400) }.count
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

    private func scheduleFiling() {
        guard settings.autoFile, !store.labels.isEmpty, !unreadable else { return }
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
        // Parents first, so their subtasks inherit instead of being tagged too.
        let byID = Dictionary(store.tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func depth(_ task: TaskItem) -> Int {
            var count = 0, current = task.parentID, seen = Set<UUID>()
            while let id = current, seen.insert(id).inserted { count += 1; current = byID[id]?.parentID }
            return count
        }
        for task in unfiledTasks.map({ ($0, depth($0)) }).sorted(by: { $0.1 < $1.1 }).map(\.0) {
            var ancestor = task.parentID
            var covered = false, seen = Set<UUID>()
            while let id = ancestor, seen.insert(id).inserted {
                if decisions[id] != nil { covered = true; break }
                ancestor = byID[id]?.parentID
            }
            guard !covered, let match = ProjectMatcher.match(Self.item(task), projects: described),
                  let projectID = match.projectID, match.confidence >= Self.confidenceFloor else { continue }
            decisions[task.id] = projectID
            records[task.id.uuidString] = ProjectFiling(projectID: projectID, manual: false, reason: match.reason, confidence: match.confidence)
        }
        apply(decisions, records: records)
        scheduleEngineFiling()
    }

    private func apply(_ decisions: [UUID: UUID], records: [String: ProjectFiling]) {
        guard !decisions.isEmpty else { return }
        let filed = store.fileTasks(decisions)
        guard !filed.isEmpty else { return }
        for id in filed {
            filings[id.uuidString] = records[id.uuidString]
            lastLabels[id] = decisions[id].map { [$0] } ?? []
        }
        save()
        recompute()
    }

    private var projectSignature: String { store.labels.map(\.name).sorted().joined(separator: "|") }

    private func scheduleEngineFiling() {
        guard settings.onboarded, settings.autoFile, engineTask == nil, Date() > engineRetryAfter else { return }
        engineTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            await self?.fileWithEngine()
            self?.engineTask = nil
        }
    }

    /// Asks the chosen engine only about what the local rules could not place.
    func fileWithEngine(now: Date = Date()) async {
        guard settings.onboarded, settings.autoFile, intelligence.isInstalled(settings.engine) else { return }
        let names = projectSignature
        func undecided(_ item: FilingItem) -> Bool { filings[item.id]?.signature != "\(item.title)#\(names)" }
        var items = unfiledTasks.map(Self.item).filter(undecided)
        if settings.sources.contains(.sessions) {
            items += sessions.filter {
                now.timeIntervalSince($0.modifiedAt) < 14 * 86_400 && sessionProjects[$0.id] == nil && filings[$0.id]?.manual != true
            }.map(Self.item).filter(undecided)
        }
        items = Array(items.prefix(40))
        guard !items.isEmpty else { return }
        filingNow = true
        defer { filingNow = false }
        guard let results = try? await intelligence.file(settings.engine, items, descriptors) else {
            // Offline or signed out. Local rules keep working in the meantime.
            engineRetryAfter = now.addingTimeInterval(600)
            return
        }
        let known = Set(store.labels.map(\.id))
        let byItem = Dictionary(results.map { ($0.itemID, $0) }, uniquingKeysWith: { first, _ in first })
        var decisions: [UUID: UUID] = [:]
        var records: [String: ProjectFiling] = [:]
        let waiting = Set(unfiledTasks.map(\.id.uuidString))
        for item in items where filings[item.id]?.manual != true {
            let result = byItem[item.id]
            guard let projectID = result?.projectID, known.contains(projectID), let result,
                  result.confidence >= Self.confidenceFloor else {
                filings[item.id] = ProjectFiling(projectID: nil, manual: false, signature: "\(item.title)#\(names)")
                continue
            }
            let filing = ProjectFiling(projectID: projectID, manual: false, reason: result.reason, confidence: result.confidence)
            if waiting.contains(item.id), let id = UUID(uuidString: item.id) {
                decisions[id] = projectID
                records[item.id] = filing
            } else if UUID(uuidString: item.id) == nil {
                filings[item.id] = filing
            }
        }
        apply(decisions, records: records)
        save()
        recompute()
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

    private func context(focus: ProjectDescriptor?, days: Double, limit: Int) async -> [ContextExcerpt] {
        let kinds = settings.sources.subtracting([.tasks, .personal, .email])
        var result = await intelligence.read(kinds, focus, Date().addingTimeInterval(-days * 86_400), limit)
        let about = settings.aboutMe.trimmingCharacters(in: .whitespacesAndNewlines)
        if settings.sources.contains(.personal), !about.isEmpty {
            result.insert(ContextExcerpt(source: .personal, title: "About me", text: about), at: 0)
        }
        return result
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
        guard settings.onboarded, settings.autoBrief, briefQueue == nil else { return }
        let due = store.labels.map(\.id).filter { id in
            let value = stats[id] ?? ProjectStats()
            guard value.open + value.doneRecently + value.sessions > 0 else { return false }
            return profiles[id]?.brief.map { now.timeIntervalSince($0.generatedAt) > Self.briefLifetime } ?? true
        }.sorted { (profiles[$0]?.brief?.generatedAt ?? .distantPast) < (profiles[$1]?.brief?.generatedAt ?? .distantPast) }
        guard !due.isEmpty else { return }
        briefQueue = Task { [weak self] in
            for id in due.prefix(8) {
                guard !Task.isCancelled else { break }
                await self?.refreshBrief(id)
            }
            self?.briefQueue = nil
        }
    }

    func refreshBrief(_ id: UUID) async {
        guard let label = label(id), !briefing.contains(id) else { return }
        guard intelligence.isInstalled(settings.engine) else {
            briefErrors[id] = "\(settings.engine.title) isn’t installed on this Mac."
            return
        }
        briefing.insert(id)
        briefErrors[id] = nil
        defer { briefing.remove(id) }
        let descriptor = descriptor(label)
        let excerpts = await context(focus: descriptor, days: 21, limit: 40)
        let members = tasks(in: id)
        let recent = members.filter { $0.completed && ($0.completedAt.map { Date().timeIntervalSince($0) < 21 * 86_400 } ?? false) }
        do {
            let brief = try await intelligence.brief(settings.engine, descriptor, profile(id).note,
                                                     members.filter { !$0.completed }.map(\.title), recent.map(\.title), excerpts,
                                                     settings.sources.contains(.email) && settings.engine == .claude)
            guard store.labels.contains(where: { $0.id == id }) else { return }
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
        } catch {
            // Never write over something we could not read.
            unreadable = true
            self.error = "Couldn’t read project details. The file is unchanged at \(url.path)."
        }
    }

    private func save(after delay: Double = 0) {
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
    func flush() {
        guard saveTask != nil else { return }
        save()
    }

    private func write() {
        guard !unreadable, store.prepareForAuxiliaryWrite() else { return }
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let file = ProjectFile(profiles: profiles.values.sorted { $0.id.uuidString < $1.id.uuidString },
                                   filings: filings, settings: settings)
            try encoder.encode(file).write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            if error != nil { error = nil }
        } catch {
            self.error = "Couldn’t save project details. Check the data folder and retry."
        }
    }
}
