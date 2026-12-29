import AppKit

import Foundation
import SQLite3
import Darwin

/// Read-only adapter for T3's local projections. No event writes or credentials.
struct T3SessionScan {
    var sessions: [LocalAgentSession] = []
    var connected = false
    var error: String?

    static func read(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                     environment: [String: String] = ProcessInfo.processInfo.environment,
                     serverAlive: Bool? = nil) -> Self {
        let base = environment["T3CODE_HOME"].map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".t3")
        let directory = base.appendingPathComponent("userdata")
        let file = directory.appendingPathComponent("statev2.sqlite")
        guard FileManager.default.fileExists(atPath: file.path) else { return Self() }
        var db: OpaquePointer?
        guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            if let db { sqlite3_close(db) }
            return Self(error: "T3 sessions could not be read. Refresh to retry.")
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 150)
        var alive = false
        if let data = try? Data(contentsOf: directory.appendingPathComponent("server-runtime.json")),
           let runtime = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let pid = runtime["pid"] as? Int32 { alive = kill(pid, 0) == 0 }
        alive = serverAlive ?? alive
        // One consistent snapshot, including responses and questions.
        sqlite3_exec(db, "BEGIN", nil, nil, nil)
        defer { sqlite3_exec(db, "ROLLBACK", nil, nil, nil) }
        let sql = """
        SELECT t.thread_id, t.title, p.workspace_root, t.updated_at,
               json_extract(t.payload_json,'$.worktreePath'),
               json_extract(t.payload_json,'$.settledOverride'),
               r.status, r.completed_at, t.default_provider,
               (SELECT substr(json_extract(m.payload_json,'$.text'),1,12000)
                  FROM orchestration_v2_projection_messages m
                 WHERE m.thread_id=t.thread_id AND m.role='assistant'
                 ORDER BY m.created_at DESC,m.message_id DESC LIMIT 1),
               (SELECT m.updated_at FROM orchestration_v2_projection_messages m
                 WHERE m.thread_id=t.thread_id AND m.role='assistant'
                 ORDER BY m.created_at DESC,m.message_id DESC LIMIT 1),
               (SELECT count(*) FROM orchestration_v2_projection_subagents s
                 WHERE s.thread_id=t.thread_id AND s.status IN ('pending','running','waiting')),
               (SELECT json_object('ownerThreadID', q.thread_id, 'askedAt', q.created_at, 'type', i.type,
                       'prompt', substr(json_extract(i.payload_json,'$.prompt'),1,4000),
                       'questions', json_extract(i.payload_json,'$.questions'))
                  FROM orchestration_v2_projection_runtime_requests q
                  LEFT JOIN orchestration_v2_projection_turn_items i ON i.thread_id=q.thread_id
                       AND json_extract(i.payload_json,'$.requestId')=q.runtime_request_id
                 WHERE (q.thread_id=t.thread_id OR q.thread_id IN (
                    SELECT s.child_thread_id FROM orchestration_v2_projection_subagents s WHERE s.thread_id=t.thread_id)) AND q.status='pending'
                 ORDER BY q.created_at DESC,i.ordinal DESC LIMIT 1)
          FROM orchestration_v2_projection_threads t
          JOIN projection_projects p ON p.project_id=t.project_id
          LEFT JOIN orchestration_v2_projection_runs r ON r.run_id=(
               SELECT run_id FROM orchestration_v2_projection_runs WHERE thread_id=t.thread_id
                ORDER BY CASE WHEN status IN ('queued','preparing','starting','running','waiting') THEN 0 ELSE 1 END,
                         ordinal DESC LIMIT 1)
         WHERE t.deleted_at IS NULL AND t.archived_at IS NULL AND p.deleted_at IS NULL
           AND json_extract(t.payload_json,'$.lineage.relationshipToParent') IS NOT 'subagent'
           AND NOT EXISTS (SELECT 1 FROM orchestration_v2_projection_subagents s WHERE s.child_thread_id=t.thread_id)
         ORDER BY CASE WHEN r.status IN ('queued','preparing','starting','running','waiting') THEN 0 ELSE 1 END,
                  CASE WHEN json_extract(t.payload_json,'$.settledOverride')='settled' THEN 1 ELSE 0 END,
                  t.updated_at DESC LIMIT 100
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            return Self(error: "This T3 session format isn’t supported. Local history is available from the menu.")
        }
        defer { sqlite3_finalize(statement) }
        func string(_ index: Int32) -> String? { sqlite3_column_text(statement, index).map { String(cString: $0) } }
        var result = Self(connected: true)
        var step = sqlite3_step(statement)
        while step == SQLITE_ROW {
            defer { step = sqlite3_step(statement) }
            guard let id = string(0), !id.isEmpty, let workspace = string(2) else { continue }
            let uuid = UUID(uuidString: id) ?? UUID(uuid: (0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0))
            let status = string(6) ?? "idle"
            let childCount = Int(sqlite3_column_int(statement, 11))
            let running = alive && (["queued", "preparing", "starting", "running", "waiting"].contains(status) || childCount > 0)
            let request = string(12)
            let preview = string(9) ?? ""
            let needsInput = request != nil
            var session = LocalAgentSession(provider: (string(8) ?? "").localizedCaseInsensitiveContains("claude") ? .claudeCode : .codex,
                sessionID: uuid, directory: string(4) ?? workspace,
                modifiedAt: [date(string(10)), date(string(7)), date(string(3))].compactMap { $0 }.max() ?? .distantPast,
                name: string(1), activity: SessionDigest.excerpt(preview, limit: 160), preview: preview)
            session.threadID = id
            session.t3BaseDirectory = base.path
            session.externalRunning = running && !needsInput
            session.needsInput = needsInput
            session.requiresT3Response = needsInput
            session.activeThread = string(5) != "settled" || running || needsInput
            session.childCount = childCount
            if needsInput { session.activity = "Waiting for your answer in T3" }
            else if running && preview.isEmpty { session.activity = session.childCount > 0 ? "Working with \(session.childCount) helper\(session.childCount == 1 ? "" : "s")" : "Working in T3…" }
            else if !alive { session.activity = "T3 offline · last saved update" }
            if let request, let data = request.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                session.askedAt = date(object["askedAt"] as? String)
                session.responseThreadID = object["ownerThreadID"] as? String
                // Request state and visible prompts are separate T3 projection records.
                // Structured answers and permission decisions remain in T3.
                if let questions = object["questions"] as? [[String: Any]], !questions.isEmpty {
                    session.question = questions.prefix(5).compactMap { ($0["question"] as? String).map { String($0.prefix(800)) } }.joined(separator: "\n\n")
                    if questions.count == 1 {
                        session.suggestedReplies = Array((questions[0]["options"] as? [[String: Any]] ?? []).compactMap { $0["label"] as? String }.filter { $0.count <= 160 }.prefix(3))
                    }
                } else {
                    session.question = object["prompt"] as? String ?? "Open this request in T3 to review its details."
                }
            }
            result.sessions.append(session)
        }
        guard step == SQLITE_DONE else { return Self(error: "T3 sessions are busy. Refresh to retry.") }
        return result
    }

    static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return parser.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
}

/// Extracts readable source text, never invents an outcome or approval.
enum SessionDigest {
    static func excerpt(_ text: String, limit: Int = 700) -> String {
        String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(limit))
    }
    /// The question a message leaves open, or nil when nothing is being asked of you.
    /// Only the closing counts. A question inside a report, a quote, code or a heading is not an ask.
    static func question(_ text: String) -> String? {
        ask(text).map { String($0.lines[$0.index].trimmingCharacters(in: .whitespacesAndNewlines).prefix(800)) }
    }
    private static func ask(_ text: String) -> (lines: [String], index: Int)? {
        let lines = text.components(separatedBy: .newlines)
        var fenced = false
        var content: [(index: Int, text: String, listed: Bool)] = []
        for (index, line) in lines.enumerated() {
            let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.hasPrefix("```") || value.hasPrefix("~~~") { fenced.toggle(); continue }
            guard !fenced, !value.isEmpty, !value.hasPrefix(">") else { continue }
            let continuesItem = line.first?.isWhitespace == true && content.last?.listed == true
            content.append((index, value, continuesItem || bullet(value) != nil || numbered(value)))
        }
        guard let position = content.lastIndex(where: { asks($0.text) }) else { return nil }
        // After the question only its choices and one closing line may follow.
        let after = content[(position + 1)...].drop { $0.listed }
        guard after.count <= 1 else { return nil }
        return (lines, content[position].index)
    }
    private static func asks(_ value: String) -> Bool {
        let plain = value.trimmingCharacters(in: CharacterSet(charactersIn: "*_ "))
        guard !value.hasPrefix("#"), plain.hasSuffix("?") || plain.hasSuffix("？") else { return false }
        // A bullet that reports something and then wonders aloud is a note, not a request.
        guard let item = bullet(value) else { return true }
        return item.range(of: #"[.!;][*_)"”]*\s|[。！；]"#, options: .regularExpression) == nil
    }
    private static func bullet(_ value: String) -> String? {
        ["- ", "* ", "• "].contains { value.hasPrefix($0) } ? String(value.dropFirst(2)) : nil
    }
    private static func numbered(_ value: String) -> Bool {
        value.range(of: #"^\d{1,2}[.)]\s"#, options: .regularExpression) != nil
    }
    static func summary(_ text: String) -> String {
        let body = ask(text).map { $0.lines.prefix($0.index).joined(separator: "\n") } ?? text
        let paragraphs = body.components(separatedBy: "\n\n").filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return String(paragraphs.prefix(2).joined(separator: "\n\n").prefix(800))
    }
    static func suggestions(_ text: String) -> [String] {
        guard let (lines, index) = ask(text) else { return [] }
        // Only contiguous choices after a question qualify; earlier progress bullets do not.
        var choices: [String] = []
        for line in lines.dropFirst(index + 1) {
            let value = line.trimmingCharacters(in: .whitespaces)
            if value.isEmpty { if choices.isEmpty { continue }; break }
            guard value.hasPrefix("- ") || value.hasPrefix("• ") else { break }
            let choice = String(value.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            guard !choice.isEmpty, choice.count <= 160 else { break }
            if !choices.contains(choice) { choices.append(choice) }
            if choices.count == 3 { break }
        }
        return choices
    }
}

/// Uses T3's supported thread CLI; the app never writes its database.
enum T3Command {
    static func threadURL(_ session: LocalAgentSession, origin: String, environmentID: String, answering: Bool = false) -> URL? {
        guard let threadID = answering ? session.responseThreadID ?? session.threadID : session.threadID,
              var components = URLComponents(string: origin), components.scheme == "http",
              ["127.0.0.1", "localhost", "::1"].contains(components.host ?? ""),
              components.user == nil, components.password == nil else { return nil }
        let environment = environmentID.trimmingCharacters(in: .whitespacesAndNewlines)
        let segment = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/%?#"))
        guard !environment.isEmpty, let environmentPath = environment.addingPercentEncoding(withAllowedCharacters: segment),
              let threadPath = threadID.addingPercentEncoding(withAllowedCharacters: segment) else { return nil }
        components.percentEncodedPath = "/\(environmentPath)/\(threadPath)"
        components.query = nil; components.fragment = nil
        return components.url
    }
    static var application: Bundle? {
        let path = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.t3tools.t3code")
            ?? URL(fileURLWithPath: "/Applications/T3 Code (Beta).app")
        return Bundle(url: path)
    }
    static var entrypoint: String? {
        application?.resourceURL?.appendingPathComponent("app.asar/apps/server/dist/bin.mjs").path
    }
    static var executable: String? { application?.executableURL?.path }
}

extension LocalSessionConnection {
    func openThread(_ session: LocalAgentSession, answering: Bool = false) {
        guard let base = session.t3BaseDirectory,
              let data = try? Data(contentsOf: URL(fileURLWithPath: base).appendingPathComponent("userdata/server-runtime.json")),
              let runtime = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let origin = runtime["origin"] as? String,
              let environment = try? String(contentsOf: URL(fileURLWithPath: base).appendingPathComponent("userdata/environment-id"), encoding: .utf8),
              let url = T3Command.threadURL(session, origin: origin, environmentID: environment, answering: answering) else {
            error = "Open T3 Code to answer this session. Its local server is unavailable."; return
        }
        guard NSWorkspace.shared.open(url) else { error = "Couldn’t open this T3 thread."; return }
        error = nil
    }
    func copyReplyAndOpen(_ text: String, session: LocalAgentSession) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        openThread(session, answering: true)
    }
}
