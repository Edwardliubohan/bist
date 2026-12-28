import Foundation
import SQLite3

/// Made-up histories in a throwaway home. Nothing here opens real messages.
@main
struct MessageHistoryTests {
    static func main() throws {
        let manager = FileManager.default
        let home = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? manager.removeItem(at: home) }
        func database(_ relative: String, _ sql: String) throws {
            let file = home.appendingPathComponent(relative)
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            var db: OpaquePointer?
            precondition(sqlite3_open(file.path, &db) == SQLITE_OK)
            defer { sqlite3_close(db) }
            precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK, String(cString: sqlite3_errmsg(db)))
        }
        func manifest(_ folder: String, encrypted: Bool) throws {
            let data = try PropertyListSerialization.data(fromPropertyList: ["IsEncrypted": encrypted], format: .binary, options: 0)
            try data.write(to: home.appendingPathComponent(folder + "/Manifest.plist"))
        }
        let reader = MessageHistoryReader(home: home)
        precondition(reader.check().messages == .missing && reader.check().weChat == .missing)

        try database("Library/Messages/chat.db", """
        CREATE TABLE message(text,attributedBody,date,is_from_me,associated_message_type);
        INSERT INTO message VALUES('from years ago',NULL,1000000000000000,1,0);
        INSERT INTO message VALUES('theirs, never read',NULL,2000000000000000,0,0);
        INSERT INTO message VALUES('Loved “theirs, never read”',NULL,2000000000000000,1,2000);
        INSERT INTO message VALUES(NULL,x'4e53537472696e670184012b0568656c6c6f86',700000000000000000,1,0);
        INSERT INTO message VALUES('my password=hunter2',NULL,700000001000000000,1,0);
        INSERT INTO message VALUES('https://example.com/a',NULL,700000002000000000,1,0);
        INSERT INTO message VALUES(char(65532),NULL,700000003000000000,1,0);
        """)
        let root = "Library/Application Support/MobileSync/Backup"
        let main = "ab" + String(repeating: "0", count: 38), second = "cd" + String(repeating: "1", count: 38)
        let account = "Documents/0123456789abcdef0123456789abcdef"
        try database(root + "/phone/Manifest.db", """
        CREATE TABLE Files(fileID,domain,relativePath,flags,file);
        INSERT INTO Files VALUES('\(main)','AppDomain-com.tencent.xin','\(account)/DB/MM.sqlite',1,NULL);
        INSERT INTO Files VALUES('\(second)','AppDomain-com.tencent.xin','\(account)/DB/message_1.sqlite',1,NULL);
        INSERT INTO Files VALUES('../../../../../Messages/chat.db','AppDomain-com.tencent.xin','\(account)/DB/message_2.sqlite',1,NULL);
        INSERT INTO Files VALUES('\(main)','AppDomain-com.other','\(account)/DB/MM.sqlite',1,NULL);
        """)
        try manifest(root + "/phone", encrypted: false)
        let chat = "Chat_0123456789abcdef0123456789abcdef"
        let columns = "(CreateTime,Des,MesLocalID,Message,MesSvrID,Status,TableVer,Type)"
        try database(root + "/phone/ab/" + main, """
        CREATE TABLE \(chat)\(columns);
        INSERT INTO \(chat) VALUES(1600000000,0,1,'今天很开心',1,2,1,1);
        INSERT INTO \(chat) VALUES(1600000001,1,2,'their reply',2,2,1,1);
        INSERT INTO \(chat) VALUES(1600000002,0,3,'<msg>photo</msg>',3,2,1,3);
        INSERT INTO \(chat) VALUES(1600000003,0,4,x'28b52ffd0102',4,2,1,1);
        CREATE TABLE ChatExt_notes(Message);
        """)
        try database(root + "/phone/cd/" + second, """
        CREATE TABLE \(chat)\(columns);
        INSERT INTO \(chat) VALUES(1700000000,0,1,'see you there',1,2,1,1);
        """)

        let access = reader.check()
        precondition(access.messages == .ready && access.weChat == .ready && access.weChatBackup != nil && access.lines.isEmpty, "Checking access reads no words")
        let history = reader.read()
        let texts = history.lines.map(\.text)
        precondition(texts.first == "from years ago", "The whole history counts, oldest first")
        for text in ["hello", "今天很开心", "see you there"] { precondition(texts.contains(text), text) }
        precondition(history.lines.count == 5 && history.lines.filter(\.weChat).count == 2, "\(texts)")
        precondition(history.packed == 1, "Compressed WeChat texts are counted, not guessed")
        for text in ["never read", "their reply", "hunter2", "photo", "example.com"] { precondition(!texts.contains { $0.contains(text) }, text) }
        let left = try manager.subpathsOfDirectory(atPath: home.appendingPathComponent(root).path)
        precondition(!left.contains { $0.hasSuffix("-wal") || $0.hasSuffix("-shm") || $0.hasSuffix("-journal") }, "Reading leaves the backup alone")

        // A newer locked backup does not hide an older open one.
        try database(root + "/locked/Manifest.db", "CREATE TABLE junk(a)")
        try manifest(root + "/locked", encrypted: true)
        precondition(reader.check().weChat == .ready)
        try manager.removeItem(at: home.appendingPathComponent(root + "/phone"))
        precondition(reader.check().weChat == .locked)

        // Long histories are sampled evenly, never cut to the newest.
        var long = MessageHistory()
        long.lines = (0..<20_000).map { .init(text: String(format: "message number %05d", $0), date: Date(timeIntervalSince1970: Double($0)), weChat: false) }
        let (all, everything) = long.parts()
        precondition(everything == 20_000 && all.allSatisfy { $0.count <= MessageHistory.partSize })
        let (some, used) = long.parts(size: 2000, limit: 10)
        precondition(some.count <= 10 && used > 700 && used < 1000 && some.allSatisfy { $0.count <= 2000 }, "\(some.count) \(used)")
        precondition(some.first!.contains("number 00000") && some.last!.contains("number 199"))
        precondition(MessageHistory().parts().texts.isEmpty)
        print("PASS: message history")
    }
}
