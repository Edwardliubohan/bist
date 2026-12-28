import Foundation
import Combine
import Darwin

enum SessionCollection: String, CaseIterable { case recent, activity, archived, saved, history }

struct SessionWorkspace: Identifiable {
    let directory: String
    let sessions: [LocalAgentSession]
    var id: String { directory }
    var title: String {
        directory == "/" ? "Root folder" : URL(fileURLWithPath: directory).lastPathComponent
    }
}

/// When a snoozed question comes back.
struct SnoozeOption: Identifiable, Equatable {
    let title: String
    let date: Date
    var id: String { title }

    static func options(now: Date = Date(), calendar: Calendar = .current) -> [SnoozeOption] {
        let morning = nextMorning(now: now, calendar: calendar)
        var result = [SnoozeOption(title: "In 1 hour", date: now.addingTimeInterval(3600))]
        if let evening = calendar.date(bySettingHour: 19, minute: 0, second: 0, of: now), evening > result[0].date {
            result.append(SnoozeOption(title: "Tonight", date: evening))
        }
        result.append(SnoozeOption(title: calendar.isDate(morning, inSameDayAs: now) ? "This morning" : "Tomorrow morning", date: morning))
        if let monday = calendar.nextDate(after: calendar.startOfDay(for: now), matching: DateComponents(hour: 9, weekday: 2), matchingPolicy: .nextTime, direction: .forward) {
            // On a Monday before 9 the next match is today, which is not next week.
            let next = calendar.isDate(monday, inSameDayAs: now) ? calendar.date(byAdding: .day, value: 7, to: monday) ?? monday : monday
            if next != morning { result.append(SnoozeOption(title: "Next Monday", date: next)) }
        }
        return result.sorted { $0.date < $1.date }
    }
    /// 9 AM after the next sleep. Before 5 AM that is still today.
    static func nextMorning(now: Date = Date(), calendar: Calendar = .current) -> Date {
        let day = calendar.component(.hour, from: now) < 5 ? now : calendar.date(byAdding: .day, value: 1, to: now) ?? now
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? now.addingTimeInterval(43_200)
    }
    static func text(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) { return time }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) { return "tomorrow \(time)" }
        return "\(date.formatted(.dateTime.weekday(.wide))) \(time)"
    }
}

/// Search, filtering and disclosure are independent from task and session data.
final class SessionBrowserState: ObservableObject {
    @Published var collection: SessionCollection = .recent {
        didSet { if collection != oldValue { query = ""; provider = nil } }
    }
    @Published var selectedID: String?
    @Published var sending = Set<String>()
    @Published var drafts: [String: String] = [:]
    @Published private(set) var readDates: [String: Date] = [:]
    @Published var archiveError: String?
    private let directory: URL?
    private let prepareForWrite: (() -> Bool)?
    private var wake: DispatchWorkItem?

    init(directory: URL? = nil, prepareForWrite: (() -> Bool)? = nil) {
        self.directory = directory
        self.prepareForWrite = prepareForWrite
        if let directory {
            do { readDates = try Self.load(directory) }
            catch { archiveError = "Couldn’t read the session archive. Check sessions-read.json and reopen bist." }
        }
        scheduleWake()
    }
    private static func load(_ directory: URL) throws -> [String: Date] {
        let file = directory.appendingPathComponent("sessions-read.json")
        do { return try JSONDecoder().decode([String: Date].self, from: Data(contentsOf: file)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [:] }
    }
    /// Back to the questions waiting for you, whatever was open before.
    func showInbox() { collection = .recent; selectedID = nil }
    func isRead(_ session: LocalAgentSession) -> Bool { (readDates[session.id] ?? .distantPast) >= session.modifiedAt }
    @discardableResult func read(_ session: LocalAgentSession) -> Bool { read([session]) }
    /// One locked write for any number of updates, so Mark all read cannot hide a partial failure.
    @discardableResult func read(_ sessions: [LocalAgentSession]) -> Bool { mark(sessions, handled: false) }
    /// "Doesn't need me." Clears a question at this revision. The thread's next message can ask again.
    @discardableResult func handle(_ session: LocalAgentSession) -> Bool { mark([session], handled: true) }
    /// Adds what you decided about each thread, which is whether you handled it or put it off.
    func applyHandled(_ sessions: [LocalAgentSession], now: Date = Date()) -> [LocalAgentSession] {
        sessions.map { session in
            var session = session
            if let date = readDates[Self.handledKey(session)], date >= session.modifiedAt { session.handled = true }
            if let seen = readDates["snoozed-at:\(session.id)"], seen >= session.askRevision {
                session.snoozedUntil = snoozeDate(session.id, now: now)
            }
            return session
        }
    }

    // MARK: Snooze

    /// Puts a question off at this revision. It comes back at the date, or sooner if the thread moves.
    @discardableResult func snooze(_ session: LocalAgentSession, until date: Date, now: Date = Date()) -> Bool {
        setSnooze(session.id, until: date, now: now) { dates in
            dates["snoozed-at:\(session.id)"] = session.askRevision
            dates[session.id] = max(dates[session.id] ?? .distantPast, session.modifiedAt)
        }
    }
    @discardableResult func snooze(_ job: BobotJob, until date: Date, now: Date = Date()) -> Bool {
        guard let id = Self.snoozeID(job) else { return false }
        return setSnooze(id, until: date, now: now) { _ in }
    }
    @discardableResult func wake(_ session: LocalAgentSession) -> Bool { clearSnooze(session.id) }
    @discardableResult func wake(_ job: BobotJob) -> Bool { Self.snoozeID(job).map(clearSnooze) ?? false }
    func snoozedUntil(_ job: BobotJob, now: Date = Date()) -> Date? { Self.snoozeID(job).flatMap { snoozeDate($0, now: now) } }

    /// Each Bobot question has its own id, so a new one is never hidden by an old snooze.
    private static func snoozeID(_ job: BobotJob) -> String? { job.pendingQuestion.map { "bobot:\(job.id):\($0.id)" } }
    private func snoozeDate(_ id: String, now: Date) -> Date? { readDates["snoozed:\(id)"].flatMap { $0 > now ? $0 : nil } }
    private func setSnooze(_ id: String, until date: Date, now: Date, also change: (inout [String: Date]) -> Void) -> Bool {
        write { dates in
            for (key, value) in dates where key.hasPrefix("snoozed:") && value <= now {
                dates[key] = nil
                dates["snoozed-at:" + key.dropFirst("snoozed:".count)] = nil
            }
            dates["snoozed:\(id)"] = date
            change(&dates)
        }
    }
    private func clearSnooze(_ id: String) -> Bool {
        write { $0["snoozed:\(id)"] = nil; $0["snoozed-at:\(id)"] = nil }
    }
    /// Nothing else changes when a snooze runs out, so publish then. Wall time keeps it right across sleep.
    private func scheduleWake() {
        wake?.cancel()
        wake = nil
        let now = Date()
        guard let next = readDates.filter({ $0.key.hasPrefix("snoozed:") && $0.value > now }).values.min() else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.readDates = self.readDates
            self.scheduleWake()
        }
        wake = item
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + next.timeIntervalSince(now) + 0.05, execute: item)
    }
    private static func handledKey(_ session: LocalAgentSession) -> String { "handled:\(session.id)" }
    private func mark(_ sessions: [LocalAgentSession], handled: Bool) -> Bool {
        guard !sessions.isEmpty else { return true }
        return write { dates in
            for session in sessions {
                for key in handled ? [session.id, Self.handledKey(session)] : [session.id] {
                    dates[key] = max(dates[key] ?? .distantPast, session.modifiedAt)
                }
            }
        }
    }
    private func write(_ change: (inout [String: Date]) -> Void) -> Bool {
        do {
            var dates = readDates
            if let directory {
                if let prepareForWrite { guard prepareForWrite() else { throw CocoaError(.fileWriteUnknown) } }
                else { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
                let descriptor = open(directory.appendingPathComponent(".sessions-read.lock").path, O_CREAT | O_RDWR, 0o600)
                guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
                defer { close(descriptor) }
                guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { throw CocoaError(.fileWriteUnknown) }
                defer { flock(descriptor, LOCK_UN) }
                dates = try Self.load(directory)
                change(&dates)
                try JSONEncoder().encode(dates).write(to: directory.appendingPathComponent("sessions-read.json"), options: .atomic)
            } else { change(&dates) }
            readDates = dates
            scheduleWake()
            archiveError = nil
            return true
        } catch {
            archiveError = "Couldn’t archive this update. Check the data folder, then open it to retry."
            return false
        }
    }
    func acknowledge(_ session: LocalAgentSession, visible: Bool, running: Bool) {
        guard visible, selectedID == session.id, !running, !isRead(session) else { return }
        read(session)
    }
    func inbox(_ sessions: [LocalAgentSession], running: Set<String>, archived: Bool = false) -> [LocalAgentSession] {
        sessions.filter {
            !running.contains($0.id) && (archived || $0.activeThread) && !$0.snoozed && (archived ? isRead($0) && !$0.awaitingReply : !isRead($0) || $0.awaitingReply) &&
            (provider == nil || provider == $0.provider) && matches("\($0.title) \($0.activity) \($0.directory) \($0.sessionID) \($0.provider.displayName)")
        }.sorted { $0.modifiedAt > $1.modifiedAt }
    }

    func recentSections(_ sessions: [LocalAgentSession], running: Set<String>) ->
        (questions: [LocalAgentSession], running: [LocalAgentSession], notices: [LocalAgentSession]) {
        var questions: [LocalAgentSession] = []
        var notices: [LocalAgentSession] = []
        for session in inbox(sessions, running: running) {
            if session.awaitingReply { questions.append(session) }
            else { notices.append(session) }
        }
        return (questions, sessions.filter { running.contains($0.id) }, notices)
    }

    @Published var query = ""
    @Published var provider: SessionProvider?
    @Published var expandedWorkspaces = Set<String>()
    var isSearching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func matches(_ text: String) -> Bool {
        query.split(whereSeparator: \.isWhitespace).allSatisfy { text.localizedCaseInsensitiveContains(String($0)) }
    }
    func workspaces(_ sessions: [LocalAgentSession]) -> [SessionWorkspace] {
        let filtered = sessions.filter {
            (provider == nil || provider == $0.provider) && matches("\($0.directory) \($0.sessionID.uuidString) \($0.provider.displayName)")
        }
        return Dictionary(grouping: filtered, by: \.directory).map { directory, values in
            SessionWorkspace(directory: directory, sessions: values.sorted {
                $0.modifiedAt == $1.modifiedAt ? $0.id < $1.id : $0.modifiedAt > $1.modifiedAt
            })
        }.sorted {
            let first = $0.sessions[0].modifiedAt, second = $1.sessions[0].modifiedAt
            return first == second ? $0.directory < $1.directory : first > second
        }
    }
    func savedLinks(_ sessions: [SessionItem]) -> [SessionItem] {
        sessions.filter {
            (provider == nil || provider == $0.provider) && matches("\($0.title) \($0.url ?? "") \($0.provider.displayName)")
        }
    }
    func toggle(_ workspace: String) {
        if !expandedWorkspaces.insert(workspace).inserted { expandedWorkspaces.remove(workspace) }
    }
}

extension SessionProvider {
    var shortName: String {
        switch self { case .codex: return "Codex"; case .claudeCode: return "Claude"; case .muse: return "Meta Muse" }
    }
    var symbol: String {
        switch self { case .codex: return "command"; case .claudeCode: return "asterisk"; case .muse: return "infinity" }
    }
}

/// Who is doing running work. Claude and Chat are threads you started. Bobot is working a bist task.
enum SessionSource: Equatable {
    case claude, chat, bobot
    init(_ provider: SessionProvider) { self = provider == .claudeCode ? .claude : .chat }
    var label: String {
        switch self { case .claude: return "Claude"; case .chat: return "Chat"; case .bobot: return "Bobot" }
    }
}

/// Keyboard triage and search for the Sessions lists. Pure, so order rules stay testable.
enum SessionTriage {
    /// The row one step from `id` in display order. Starts at an end when nothing valid is selected.
    static func neighbor(of id: String?, in order: [String], step: Int) -> String? {
        guard !order.isEmpty else { return nil }
        guard let id, let index = order.firstIndex(of: id) else { return step < 0 ? order.last : order.first }
        let next = index + step
        return order.indices.contains(next) ? order[next] : nil
    }
    static func search(_ sessions: [LocalAgentSession], browser: SessionBrowserState) -> [LocalAgentSession] {
        sessions.filter { browser.matches("\($0.title) \($0.activity) \($0.directory) \($0.provider.displayName)") }
    }
}
