import Foundation
import SQLite3

struct ProjectContextReader: Sendable {
    private let home: URL
    private let environment: [String: String]
    private let claude: URL
    private let codex: URL
    private let messages: URL
    private let notifications: URL
    private let summaries: URL

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
         environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.home = home
        self.environment = environment
        claude = environment["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".claude")
        codex = environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".codex")
        messages = home.appendingPathComponent("Library/Messages/chat.db")
        notifications = home.appendingPathComponent("Library/Group Containers/group.com.apple.usernoted/db2/db")
        summaries = home.appendingPathComponent(".claude-mem/claude-mem.db")
    }

    func availability(_ kind: ContextSourceKind) -> ContextAvailability {
        let paths: [URL]
        switch kind {
        case .messages:
            return query(messages, "SELECT date FROM message LIMIT 0") { _ in } ? .ready("Last 30 days") : .needsPermission("Allow Full Disk Access for Messages")
        case .weChat:
            // WeChat encrypts its own history. macOS keeps the notifications it showed.
            var seen = false
            guard query(notifications, "\(Self.weChatRows) LIMIT 1", row: { _ in seen = true }) else {
                return .needsPermission("Allow Full Disk Access for WeChat notifications")
            }
            return .ready(seen ? "Only messages still in Notification Center" : "No WeChat messages in Notification Center right now")
        case .claudeMem:
            return query(summaries, "SELECT project FROM session_summaries LIMIT 0") { _ in } ? .ready("Session summaries") : .unavailable("No session summaries")
        case .claudeMemory: paths = [claude.appendingPathComponent("projects")]
        case .codexMemory: paths = [codex.appendingPathComponent("memories")]
        case .sessions:
            let base = environment["T3CODE_HOME"].map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".t3")
            paths = [claude.appendingPathComponent("projects"), codex.appendingPathComponent("sessions"), base.appendingPathComponent("userdata/statev2.sqlite")]
        case .personal, .tasks: return .ready("In bist")
        case .email:
            let gmail = GmailAccess.current(home: home)
            if gmail.widened { return .unavailable("Off, because your Claude settings pre-approve connector tools") }
            return gmail.connected ? .ready("Read only, through Gmail in Claude") : .unavailable("Connect Gmail in your Claude settings first")
        }
        return paths.contains { FileManager.default.isReadableFile(atPath: $0.path) } ? .ready("Local files") : .unavailable("No local files found")
    }

    func read(_ kinds: Set<ContextSourceKind>, focus: ProjectDescriptor?, since: Date?, limit: Int) -> [ContextExcerpt] {
        guard limit > 0 else { return [] }
        let terms = focus.map { [$0.name] + Array($0.aliases.prefix(20)) } ?? []
        let folders = focus.map { Array($0.folders.prefix(20)) } ?? []
        var rows = [(score: Int, excerpt: ContextExcerpt)]()
        func add(_ source: ContextSourceKind, _ title: String, _ text: String, _ date: Date, directory: String = "") {
            guard date >= (since ?? .distantPast) else { return }
            let safe = Self.redact(String(text.prefix(4096))).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !safe.isEmpty else { return }
            let label = Self.redact(String(title.prefix(160)))
            var score = 0
            if focus != nil {
                let combined = label + " " + directory + " " + safe
                let normalized = ProjectMatcher.normalized(combined)
                if folders.contains(where: { !$0.isEmpty && combined.contains($0) }) { score += 2 }
                if terms.contains(where: { ProjectMatcher.contains(normalized, $0) }) { score += 1 }
            }
            rows.append((score, ContextExcerpt(source: source, title: label, text: String(safe.prefix(1200)), date: date)))
        }
        func session(_ value: LocalAgentSession) {
            add(.sessions, value.title, value.directory + "\n" + value.preview, value.modifiedAt, directory: value.directory)
        }
        if kinds.contains(.sessions) {
            for value in T3SessionScan.read(home: home, environment: environment).sessions { session(value) }
            for (provider, root) in [(SessionProvider.codex, codex.appendingPathComponent("sessions")), (.claudeCode, claude.appendingPathComponent("projects"))] {
                for (file, date) in files(root, extension: "jsonl").prefix(60) where date >= (since ?? .distantPast) {
                    if let value = LocalSessionScan.parse(file: file, provider: provider, modified: date) { session(value) }
                }
            }
        }
        for (source, root) in [(ContextSourceKind.claudeMemory, claude.appendingPathComponent("projects")), (.codexMemory, codex.appendingPathComponent("memories"))] where kinds.contains(source) {
            for (file, date) in files(root, extension: "md", claudeMemory: source == .claudeMemory).prefix(150) where date >= (since ?? .distantPast) {
                guard let handle = try? FileHandle(forReadingFrom: file) else { continue }
                defer { try? handle.close() }
                guard let data = try? handle.read(upToCount: 8192) else { continue }
                add(source, file.lastPathComponent, String(decoding: data, as: UTF8.self), date, directory: file.path)
            }
        }
        if kinds.contains(.claudeMem) {
            query(summaries, """
            SELECT substr(project,1,160), substr(request,1,1000), substr(learned,1,1000),
                   substr(completed,1,1000), substr(next_steps,1,1000), created_at_epoch
            FROM session_summaries ORDER BY rowid DESC LIMIT 250
            """) { statement in
                let epoch = sqlite3_column_double(statement, 5)
                let date = Date(timeIntervalSince1970: epoch > 1e11 ? epoch / 1000 : epoch)
                let text = (1...4).map { Self.string(statement, $0) }.joined(separator: "\n")
                add(.claudeMem, Self.string(statement, 0), text, date)
            }
        }
        if kinds.contains(.messages) {
            let cutoff = max(since ?? .distantPast, Date().addingTimeInterval(-30 * 86400))
            query(messages, """
            SELECT substr(text,1,4096), CASE WHEN text IS NULL THEN substr(attributedBody,1,32768) END, date
            FROM message ORDER BY rowid DESC LIMIT 500
            """) { statement in
                let stamp = sqlite3_column_double(statement, 2)
                let date = Date(timeIntervalSinceReferenceDate: stamp > 1e12 ? stamp / 1e9 : stamp)
                guard date >= cutoff else { return }
                var body = Self.string(statement, 0)
                if let blob = sqlite3_column_blob(statement, 1) {
                    body = Self.attributed(Data(bytes: blob, count: Int(sqlite3_column_bytes(statement, 1)))) ?? ""
                }
                guard !Self.isCode(body) else { return }
                add(.messages, "Messages", body, date)
            }
        }
        if kinds.contains(.weChat) {
            let cutoff = max(since ?? .distantPast, Date().addingTimeInterval(-30 * 86400))
            query(notifications, "\(Self.weChatRows) ORDER BY r.rec_id DESC LIMIT 500") { statement in
                guard let blob = sqlite3_column_blob(statement, 0),
                      let note = Self.notification(Data(bytes: blob, count: Int(sqlite3_column_bytes(statement, 0)))) else { return }
                let date = Date(timeIntervalSinceReferenceDate: sqlite3_column_double(statement, 1))
                guard date >= cutoff, !Self.isCode(note.body) else { return }
                add(.weChat, note.title.isEmpty ? "WeChat" : "WeChat, \(note.title)", note.body, date)
            }
        }
        return rows.sorted { left, right in
            if left.score != right.score { return left.score > right.score }
            return (left.excerpt.date ?? .distantPast) > (right.excerpt.date ?? .distantPast)
        }.prefix(min(200, limit)).map(\.excerpt)
    }

    private func files(_ root: URL, extension suffix: String, claudeMemory: Bool = false) -> [(URL, Date)] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .isDirectoryKey]
        guard let entries = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var values = [(URL, Date)]()
        for case let file as URL in entries.prefix(6000) {
            if file.lastPathComponent == "subagents" || file.lastPathComponent.contains("t3code-claude-title-") { entries.skipDescendants(); continue }
            guard let info = try? file.resourceValues(forKeys: keys), info.isSymbolicLink != true else { continue }
            if info.isDirectory == true {
                if entries.level >= 8 || (claudeMemory && entries.level >= 2 && file.lastPathComponent != "memory") { entries.skipDescendants() }
                continue
            }
            guard info.isRegularFile == true, file.pathExtension == suffix,
                  !claudeMemory || file.deletingLastPathComponent().lastPathComponent == "memory" else { continue }
            values.append((file, info.contentModificationDate ?? .distantPast))
        }
        return values.sorted { $0.1 > $1.1 }
    }

    @discardableResult
    private func query(_ file: URL, _ sql: String, row: (OpaquePointer) -> Void) -> Bool {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard sqlite3_open_v2(file.path, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else { return false }
        sqlite3_busy_timeout(database, 120)
        var cursor: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &cursor, nil) == SQLITE_OK, let cursor else { return false }
        defer { sqlite3_finalize(cursor) }
        var status = sqlite3_step(cursor)
        while status == SQLITE_ROW { row(cursor); status = sqlite3_step(cursor) }
        return status == SQLITE_DONE
    }

    private static func string(_ statement: OpaquePointer, _ column: Int32) -> String {
        sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
    }

    private static let weChatRows = """
    SELECT r.data, r.delivered_date FROM record r JOIN app a ON a.app_id = r.app_id
    WHERE lower(a.identifier) = 'com.tencent.xinwechat' AND length(r.data) < 262144
    """
    /// The chat it came from and the words macOS showed.
    private static func notification(_ data: Data) -> (title: String, body: String)? {
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let request = root["req"] as? [String: Any], let body = request["body"] as? String else { return nil }
        let title = [request["titl"], request["subt"]].compactMap { $0 as? String }.filter { !$0.isEmpty }.joined(separator: ", ")
        return (title, body)
    }

    private static func attributed(_ data: Data) -> String? {
        guard let name = data.range(of: Data("NSString".utf8)),
              let marker = data.range(of: Data([0x2b]), in: name.upperBound..<min(data.count, name.upperBound + 16)),
              marker.upperBound < data.count else { return nil }
        var offset = marker.upperBound
        var length = Int(data[offset])
        offset += 1
        if length == 0x81 {
            guard offset + 2 <= data.count else { return nil }
            length = Int(data[offset]) + 256 * Int(data[offset + 1])
            offset += 2
        }
        guard length > 0, offset + length <= data.count else { return nil }
        return String(data: data[offset..<(offset + length)], encoding: .utf8)
    }

    private static let code = #"(?i)(?:verification|security|login|one[- ]time|passcode|otp|code|验证码|动态码)"#
    private static func isCode(_ body: String) -> Bool {
        body.range(of: #"^\s*[0-9 -]{4,12}\s*$"#, options: .regularExpression) != nil ||
            (body.count < 220 && body.range(of: code, options: .regularExpression) != nil && body.range(of: #"\d{3,}"#, options: .regularExpression) != nil)
    }

    private static let secrets = [
        #"(?is)-----BEGIN [^-]*PRIVATE KEY-----.*?(?:-----END [^-]*PRIVATE KEY-----|\z)"#,
        #"(?i)\b(?:sk-|gh[pousr]_|github_pat_|xox[baprs]-|AKIA|AIza|eyJ)[\w./+=-]{8,}"#,
        #"(?i)\b(?:bearer|(?:[\w-]*(?:token|api[ _-]?key|secret|password|passwd|passphrase)|otp|passcode))['\"]?\s*(?:[:=]|\bis\b|\s)\s*(?:\"[^\"\n]*\"|'[^'\n]*'|[^\s,;]+)"#,
        #"(?i)\b\d{4,8}\b(?=.{0,35}(?:code|otp|verification))"#,
        code + #"[^\n\d]{0,35}\d[\d -]{3,9}"#
    ].map { try! NSRegularExpression(pattern: $0) }

    static func redact(_ text: String) -> String {
        secrets.reduce(text) { value, regex in
            regex.stringByReplacingMatches(in: value, range: NSRange(value.startIndex..., in: value), withTemplate: "[redacted]")
        }
    }
}

/// What the signed-in Claude CLI may do with Gmail. Reading is two tools. Everything else is denied by name,
/// and the CLI runs in dontAsk mode, which refuses any tool that is not on the allow list.
struct GmailAccess: Sendable {
    let connected: Bool
    /// A user rule that already allows MCP tools would widen the allow list, so email stays off.
    let widened: Bool
    let otherServers: [String]

    var usable: Bool { connected && !widened }
    /// Denying the other servers also keeps their tool schemas out of the prompt.
    var denied: [String] { Self.writes + ["mcp__plugin_*"] + otherServers }

    private static let prefix = "mcp__claude_ai_Gmail__"
    static let reads = ["search_threads", "get_thread"].map { prefix + $0 }
    static let writes = ["send_message", "send_draft", "reply", "forward", "create_draft", "update_draft", "delete_draft", "get_draft", "list_drafts",
                         "trash_message", "trash_thread", "untrash_message", "untrash_thread", "mark_message_spam", "mark_thread_spam",
                         "unmark_message_spam", "unmark_thread_spam", "label_message", "label_thread", "unlabel_message", "unlabel_thread",
                         "apply_sensitive_message_label", "apply_sensitive_thread_label", "update_message_labels", "create_label", "update_label",
                         "delete_label", "list_labels", "get_message", "download_gmail_attachment"].map { prefix + $0 }

    static func current(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> GmailAccess {
        func json(_ path: String) -> [String: Any] {
            guard let data = try? Data(contentsOf: home.appendingPathComponent(path)) else { return [:] }
            return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        }
        let state = json(".claude.json")
        let connectors = state["claudeAiMcpEverConnected"] as? [String] ?? []
        let servers = (state["mcpServers"] as? [String: Any]).map { Array($0.keys) } ?? []
        let allow = (json(".claude/settings.json")["permissions"] as? [String: Any])?["allow"] as? [String] ?? []
        let names = (connectors.filter { $0 != "claude.ai Gmail" } + servers).map { name in
            "mcp__" + String(name.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") ? $0 : "_" })
        }
        return GmailAccess(connected: connectors.contains("claude.ai Gmail"), widened: allow.contains { $0.hasPrefix("mcp") || $0 == "*" }, otherServers: names)
    }
}
