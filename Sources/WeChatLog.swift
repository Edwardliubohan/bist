import Foundation
import SQLite3

/// WeChat messages macOS showed as notifications, saved as they arrive.
/// Clearing Notification Center would lose them, so bist keeps its own copy.
/// Reads only what was on screen and never touches WeChat.
struct WeChatLog: Sendable {
    struct Entry: Codable, Equatable, Sendable {
        let chat: String
        let text: String
        let date: Date
    }
    enum Access: Sendable, Equatable { case needsPermission, ready(saved: Int) }

    /// Long enough for briefs, short enough that this never becomes an archive
    /// of what other people wrote.
    static let lifetime: TimeInterval = 90 * 86_400
    static let limit = 20_000
    private static let lock = NSLock()

    let file: URL
    private let notifications: URL

    init(directory: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        file = directory.appendingPathComponent("wechat-messages.json")
        notifications = home.appendingPathComponent("Library/Group Containers/group.com.apple.usernoted/db2/db")
    }

    var access: Access {
        ProjectContextReader.query(notifications, "SELECT data FROM record LIMIT 0") { _ in } ? .ready(saved: entries.count) : .needsPermission
    }
    var entries: [Entry] { Self.lock.withLock { load() ?? [] } }

    /// Saves anything not seen before. Returns how many were new.
    @discardableResult
    func collect(now: Date = Date()) -> Int {
        Self.lock.withLock {
            // A log that can't be read is left alone, never replaced.
            guard let saved = load() else { return 0 }
            let cutoff = now.addingTimeInterval(-Self.lifetime)
            var shown: [Entry] = []
            ProjectContextReader.query(notifications, """
            SELECT r.data, r.delivered_date FROM record r JOIN app a ON a.app_id = r.app_id
            WHERE lower(a.identifier) = 'com.tencent.xinwechat' AND length(r.data) < 262144
            ORDER BY r.rec_id DESC LIMIT 2000
            """) { row in
                guard let blob = sqlite3_column_blob(row, 0) else { return }
                let data = Data(bytes: blob, count: Int(sqlite3_column_bytes(row, 0)))
                // Whole milliseconds, so a saved date still equals the original.
                let stamp = (sqlite3_column_double(row, 1) * 1000).rounded() / 1000
                if let entry = Self.entry(data, Date(timeIntervalSinceReferenceDate: stamp)), entry.date >= cutoff { shown.append(entry) }
            }
            func key(_ entry: Entry) -> String { "\(Int64((entry.date.timeIntervalSinceReferenceDate * 1000).rounded()))|\(entry.chat)|\(entry.text)" }
            var seen = Set(saved.map(key))
            let new = shown.filter { seen.insert(key($0)).inserted }
            let kept = saved.filter { $0.date >= cutoff }
            guard !new.isEmpty || kept.count != saved.count else { return 0 }
            let all = (kept + new).sorted { $0.date < $1.date }.suffix(Self.limit)
            guard let data = try? JSONEncoder().encode(Array(all)), (try? data.write(to: file, options: .atomic)) != nil else { return 0 }
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            return new.count
        }
    }

    private func load() -> [Entry]? {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) }
    }

    /// The chat it came from and the words macOS showed.
    private static func entry(_ data: Data, _ date: Date) -> Entry? {
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let request = root["req"] as? [String: Any], let body = request["body"] as? String else { return nil }
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !ProjectContextReader.isCode(text) else { return nil }
        let chat = [request["titl"], request["subt"]].compactMap { $0 as? String }.filter { !$0.isEmpty }.joined(separator: ", ")
        return Entry(chat: ProjectContextReader.redact(String(chat.prefix(160))), text: ProjectContextReader.redact(String(text.prefix(2000))), date: date)
    }
}
