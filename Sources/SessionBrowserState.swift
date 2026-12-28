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

    init(directory: URL? = nil, prepareForWrite: (() -> Bool)? = nil) {
        self.directory = directory
        self.prepareForWrite = prepareForWrite
        if let directory {
            do { readDates = try Self.load(directory) }
            catch { archiveError = "Couldn’t read the session archive. Check sessions-read.json and reopen bist." }
        }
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
    func applyHandled(_ sessions: [LocalAgentSession]) -> [LocalAgentSession] {
        sessions.map { session in
            guard let date = readDates[Self.handledKey(session)], date >= session.modifiedAt else { return session }
            var session = session
            session.handled = true
            return session
        }
    }
    private static func handledKey(_ session: LocalAgentSession) -> String { "handled:\(session.id)" }
    private func mark(_ sessions: [LocalAgentSession], handled: Bool) -> Bool {
        guard !sessions.isEmpty else { return true }
        func mark(_ dates: inout [String: Date]) {
            for session in sessions {
                for key in handled ? [session.id, Self.handledKey(session)] : [session.id] {
                    dates[key] = max(dates[key] ?? .distantPast, session.modifiedAt)
                }
            }
        }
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
                mark(&dates)
                try JSONEncoder().encode(dates).write(to: directory.appendingPathComponent("sessions-read.json"), options: .atomic)
            } else { mark(&dates) }
            readDates = dates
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
            !running.contains($0.id) && (archived || $0.activeThread) && (archived ? isRead($0) && !$0.awaitingReply : !isRead($0) || $0.awaitingReply) &&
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
