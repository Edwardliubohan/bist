import Foundation
import SQLite3

@main
struct ProjectContextTests {
    static func main() throws {
        let manager = FileManager.default
        let home = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? manager.removeItem(at: home) }
        func path(_ relative: String) throws -> URL {
            let file = home.appendingPathComponent(relative)
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            return file
        }
        let reader = ProjectContextReader(home: home, environment: [:])
        for credential in ["OPENAI_API_KEY=privatevalue", "password is privatevalue", "Authorization: Bearer privatevalue", "{\"access_token\":\"privatevalue\"}", "client_secret: privatevalue"] {
            precondition(!ProjectContextReader.redact(credential).contains("privatevalue"))
        }
        guard case .needsPermission = reader.availability(.messages) else { fatalError() }
        let secret = "sk-abcdefghijk1234567890"
        try "Ratchet \(secret) password=hunter2\n-----BEGIN PRIVATE KEY-----\nprivatevalue".write(to: path(".claude/projects/test/memory/a.md"), atomically: true, encoding: .utf8)
        try "token: abcdef12345".write(to: path(".codex/memories/MEMORY.md"), atomically: true, encoding: .utf8)
        try #"{"type":"session_meta","payload":{"id":"12345678-1111-1111-1111-111111111111","cwd":"/src/example","title":"Sample"}}"#.write(to: path(".codex/sessions/session.jsonl"), atomically: true, encoding: .utf8)
        func database(_ relative: String, _ sql: String) throws {
            var db: OpaquePointer?
            let file = try path(relative)
            precondition(sqlite3_open(file.path, &db) == SQLITE_OK)
            defer { sqlite3_close(db) }
            precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        }
        try database(".claude-mem/claude-mem.db", """
        CREATE TABLE session_summaries(project,request,learned,completed,next_steps,created_at_epoch);
        INSERT INTO session_summaries VALUES('other','start',NULL,NULL,'later',unixepoch()*1000);
        """)
        try database("Library/Messages/chat.db", """
        CREATE TABLE message(text,attributedBody,date);
        INSERT INTO message VALUES('Your verification code is 123456',NULL,(unixepoch()-978307200)*1000000000);
        INSERT INTO message VALUES(NULL,x'4e53537472696e670184012b0568656c6c6f86',(unixepoch()-978307200)*1000000000);
        INSERT INTO message VALUES('old',NULL,1);
        """)
        guard case .needsPermission = reader.availability(.weChat) else { fatalError() }
        func note(_ title: String, _ body: String) throws -> String {
            try PropertyListSerialization.data(fromPropertyList: ["app": "x", "req": ["titl": title, "body": body]], format: .binary, options: 0)
                .map { String(format: "%02x", $0) }.joined()
        }
        let shown = "Library/Group Containers/group.com.apple.usernoted/db2/db"
        try database(shown, """
        CREATE TABLE app(app_id INTEGER PRIMARY KEY, identifier);
        CREATE TABLE record(rec_id INTEGER PRIMARY KEY, app_id, data BLOB, delivered_date);
        INSERT INTO app VALUES(1,'com.tencent.xinWeChat'),(2,'com.example.other');
        INSERT INTO record(app_id,data,delivered_date) VALUES(2,x'\(note("Other", "not for us"))',unixepoch()-978307200);
        """)
        guard case .ready(let empty) = reader.availability(.weChat), empty.hasPrefix("No WeChat") else { fatalError() }
        try database(shown, """
        INSERT INTO record(app_id,data,delivered_date) VALUES
          (1,x'\(note("Ratchet 群", "明天见"))',unixepoch()-978307200),
          (1,x'\(note("Bank", "您的验证码 445566"))',unixepoch()-978307200),
          (1,x'\(note("Old", "long ago"))',1),
          (1,x'00ff',unixepoch()-978307200);
        """)
        guard case .ready(let some) = reader.availability(.weChat), some.hasPrefix("Only") else { fatalError() }
        let chats = reader.read([.weChat], focus: nil, since: nil, limit: 10)
        precondition(chats.map(\.title) == ["WeChat, Ratchet 群"] && chats.map(\.text) == ["明天见"], "Only recent WeChat words, without codes")
        precondition(!ProjectSettings().sources.contains(.weChat) && !reader.read([.messages], focus: nil, since: nil, limit: 10).contains { $0.source == .weChat })
        let kinds = Set(ContextSourceKind.allCases)
        let focus = ProjectDescriptor(id: UUID(), name: "Ratchet")
        let rows = reader.read(kinds, focus: focus, since: nil, limit: 10)
        precondition(rows.count == 6 && rows.first?.source == .claudeMemory)
        precondition(rows.first { $0.source == .sessions }?.title == "Sample")
        precondition(rows.first { $0.source == .messages }?.text == "hello")
        for value in [secret, "hunter2", "privatevalue", "abcdef12345", "123456"] {
            precondition(!rows.contains { $0.text.contains(value) })
        }
        precondition(reader.read(kinds, focus: nil, since: .distantFuture, limit: 10).isEmpty)
        precondition(reader.read(kinds, focus: focus, since: nil, limit: 1).count == 1)
    }
}
