import Foundation
import SQLite3

/// What a portrait says about the person, in words they can edit.
struct Personality: Codable, Equatable {
    var text: String
    var messages: Int
    var weChat: Int
    var from: Date?
    var to: Date?
    var generatedAt: Date
    /// Says so when some of the history could not be read.
    var gaps = ""
    /// The newest message already read from each place. WeChat has its own,
    /// because an iPhone backup arrives later than the messages in it.
    var messagesThrough: Date?
    var weChatThrough: Date?
}

extension Personality {
    /// Marks these messages as read.
    mutating func include(_ history: MessageHistory) {
        weChat += history.lines.filter(\.weChat).count
        from = [from, history.lines.first?.date].compactMap { $0 }.min()
        to = [to, history.lines.last?.date].compactMap { $0 }.max()
        messagesThrough = history.lines.last { !$0.weChat }?.date ?? messagesThrough
        weChatThrough = history.lines.last(where: \.weChat)?.date ?? weChatThrough
    }
}

/// Everything the person has written in Messages and WeChat, oldest first.
/// Only their own words. What other people wrote is never collected.
struct MessageHistory: Sendable, Equatable {
    struct Line: Sendable, Equatable {
        let text: String
        let date: Date
        let weChat: Bool
    }
    enum Access: Sendable, Equatable { case ready, needsPermission, missing, locked }

    var lines: [Line] = []
    var messages = Access.missing
    var weChat = Access.missing
    var weChatBackup: Date?
    /// WeChat packs some texts with a dictionary that only ships inside its own app.
    var packed = 0

    /// Only what a portrait has not read yet.
    func since(_ portrait: Personality) -> MessageHistory {
        var new = self
        new.lines = lines.filter { $0.date > ($0.weChat ? portrait.weChatThrough : portrait.messagesThrough) ?? .distantPast }
        return new
    }

    static let partSize = 40_000
    static let partLimit = 24

    /// Splits the whole history into parts one request can hold. Past the limit
    /// it keeps an even spread over the years instead of only the newest.
    func parts(size: Int = partSize, limit: Int = partLimit) -> (texts: [String], used: Int) {
        let cost = lines.reduce(0) { $0 + $1.text.count + 1 }
        let step = max(1, Double(cost) / (Double(size * limit) * 0.95))
        var texts: [String] = [], current = "", length = 0, used = 0, next = 0.0
        for (index, line) in lines.enumerated() where Double(index) >= next {
            next += step
            let count = line.text.count + 1
            if length + count > size, !current.isEmpty {
                texts.append(current)
                (current, length) = ("", 0)
                if texts.count == limit { return (texts, used) }
            }
            current += line.text + "\n"
            length += count
            used += 1
        }
        if !current.isEmpty { texts.append(current) }
        return (texts, used)
    }
}

/// Reads history without changing it. WeChat for Mac encrypts its chats, but
/// WeChat on iPhone keeps plain ones, and a Finder backup copies them here.
struct MessageHistoryReader: Sendable {
    private let chat: URL
    private let backups: URL

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        chat = home.appendingPathComponent("Library/Messages/chat.db")
        backups = home.appendingPathComponent("Library/Application Support/MobileSync/Backup")
    }

    /// Access only. Reads no message text.
    func check() -> MessageHistory { read(texts: false) }

    func read(texts: Bool = true) -> MessageHistory {
        var result = MessageHistory()
        result.messages = !FileManager.default.fileExists(atPath: chat.path) ? .missing
            : ProjectContextReader.query(chat, "SELECT is_from_me FROM message LIMIT 0") { _ in } ? .ready : .needsPermission
        if texts, result.messages == .ready { result.lines += sentMessages() }
        readWeChat(into: &result, texts: texts)
        result.lines.sort { $0.date < $1.date }
        return result
    }

    private static func line(_ body: String, _ date: Date, weChat: Bool) -> MessageHistory.Line? {
        // The placeholder macOS leaves where a photo or file was.
        let text = body.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !ProjectContextReader.isCode(text),
              text.range(of: #"^https?://\S+$"#, options: .regularExpression) == nil else { return nil }
        let flat = ProjectContextReader.redact(text).replacingOccurrences(of: "\n", with: " ")
        return MessageHistory.Line(text: String(flat.prefix(2000)), date: date, weChat: weChat)
    }

    private func sentMessages() -> [MessageHistory.Line] {
        var lines: [MessageHistory.Line] = []
        // Tapbacks repeat the other person's words, so they are left out.
        ProjectContextReader.query(chat, """
        SELECT substr(text,1,4096), CASE WHEN text IS NULL THEN substr(attributedBody,1,32768) END, date
        FROM message WHERE is_from_me = 1 AND ifnull(associated_message_type,0) = 0
        """) { row in
            let stamp = sqlite3_column_double(row, 2)
            var body = ProjectContextReader.string(row, 0)
            if let blob = sqlite3_column_blob(row, 1) {
                body = ProjectContextReader.attributed(Data(bytes: blob, count: Int(sqlite3_column_bytes(row, 1)))) ?? ""
            }
            let date = Date(timeIntervalSinceReferenceDate: stamp > 1e12 ? stamp / 1e9 : stamp)
            if let line = Self.line(body, date, weChat: false) { lines.append(line) }
        }
        return lines
    }

    private func readWeChat(into result: inout MessageHistory, texts: Bool) {
        let manager = FileManager.default
        let folders: [URL]
        do {
            folders = try manager.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        } catch {
            let code = (error as NSError).code
            result.weChat = code == NSFileReadNoPermissionError ? .needsPermission : .missing
            return
        }
        // Newest backup first. An older open one still beats a newer locked one.
        let dated = folders.compactMap { folder -> (URL, Date)? in
            let manifest = folder.appendingPathComponent("Manifest.db")
            guard let date = (try? manager.attributesOfItem(atPath: manifest.path))?[.modificationDate] as? Date else { return nil }
            return (folder, date)
        }.sorted { $0.1 > $1.1 }
        for (folder, date) in dated {
            if let data = try? Data(contentsOf: folder.appendingPathComponent("Manifest.plist")),
               let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
               plist["IsEncrypted"] as? Bool == true { result.weChat = .locked; continue }
            var files: [URL] = []
            ProjectContextReader.query(folder.appendingPathComponent("Manifest.db"), """
            SELECT fileID FROM Files WHERE domain = 'AppDomain-com.tencent.xin' AND relativePath LIKE 'Documents/%/DB/%.sqlite'
              AND (relativePath LIKE '%/DB/MM.sqlite' OR relativePath LIKE '%/DB/message\\_%.sqlite' ESCAPE '\\')
            """, immutable: true) { row in
                let id = ProjectContextReader.string(row, 0)
                // A backup names files by hash. Anything else is not a file name.
                guard id.count == 40, id.allSatisfy(\.isHexDigit) else { return }
                files.append(folder.appendingPathComponent(String(id.prefix(2))).appendingPathComponent(id))
            }
            guard !files.isEmpty else { continue }
            result.weChat = .ready
            result.weChatBackup = date
            if texts { files.forEach { readChats($0, into: &result) } }
            return
        }
    }

    private func readChats(_ file: URL, into result: inout MessageHistory) {
        var tables: [String] = []
        ProjectContextReader.query(file, "SELECT name FROM sqlite_master WHERE type = 'table' AND name LIKE 'Chat\\_%' ESCAPE '\\'", immutable: true) { row in
            let name = ProjectContextReader.string(row, 0)
            if name.count == 37, name.dropFirst(5).allSatisfy(\.isHexDigit) { tables.append(name) }
        }
        for table in tables {
            // Des 0 is sent and Type 1 is plain text.
            ProjectContextReader.query(file, "SELECT Message, CreateTime FROM \(table) WHERE Des = 0 AND Type = 1", immutable: true) { row in
                guard let bytes = sqlite3_column_blob(row, 0) else { return }
                let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(row, 0)))
                guard !data.starts(with: [0x28, 0xB5, 0x2F, 0xFD]), let body = String(data: data, encoding: .utf8) else { result.packed += 1; return }
                if let line = Self.line(body, Date(timeIntervalSince1970: sqlite3_column_double(row, 1)), weChat: true) { result.lines.append(line) }
            }
        }
    }
}
