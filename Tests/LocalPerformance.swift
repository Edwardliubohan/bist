import Foundation

@main @MainActor
struct LocalPerformance {
    static func measure(_ name: String, samples: Int = 21, operation: (Int) throws -> Void) rethrows {
        var times = [Double]()
        for index in 0...samples {
            let start = DispatchTime.now().uptimeNanoseconds
            try operation(index)
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            if index > 0 { times.append(Double(elapsed) / 1_000_000) }
        }
        times.sort()
        print(name, String(format: "median %.3f ms, p95 %.3f ms", times[samples / 2], times[(samples * 95 - 1) / 100]))
    }

    static func main() throws {
        for (count, deep, acknowledged) in [(40, false, false), (500, false, false), (2000, false, false),
                                             (500, false, true), (1200, true, false)] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("bist-speed-\(UUID())")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: directory) }
            var tasks = (0..<count).map { index in
                TaskItem(id: UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", index))!,
                         title: "Task \(index)", notes: "Review the draft and send feedback",
                         createdAt: Date(timeIntervalSince1970: 1700000000.125 + Double(index)))
            }
            if deep {
                for index in 1..<count { tasks[index].parentID = tasks[index - 1].id }
            }
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .custom { try BistDateCoding.encode($0, to: $1) }
            try encoder.encode(BistSnapshot(tasks: tasks)).write(to: directory.appendingPathComponent("state.json"))
            if acknowledged {
                let bridge = try BistReplicaBridge(store: AppStore(directory: directory), note: NoteStore(directory: directory))
                try bridge.database.acknowledge(bridge.database.pendingRecords())
            }
            let pending = acknowledged ? 0 : count
            print(count, deep ? "nested tasks" : "tasks", pending, "pending")
            measure("reopen", samples: 7) { _ in
                let store = AppStore(directory: directory)
                let sync = BistSyncCoordinator(store: store, note: NoteStore(directory: directory), useBundledSupabaseDefaults: false)
                precondition(sync.error == nil && !sync.enabled && sync.pendingCount == pending && store.tasks == tasks)
            }
            if deep { continue }
            let store = AppStore(directory: directory)
            let note = NoteStore(directory: directory)
            let sync = BistSyncCoordinator(store: store, note: note, useBundledSupabaseDefaults: false)
            if !acknowledged {
                let source = tasks.last!.id
                measure("move destinations", samples: 9) { _ in
                    #if BASELINE
                    let choices = store.tasks.filter { !$0.completed && store.canMoveTask(id: source, to: .inside($0.id)) }
                    #else
                    let choices = store.parentChoices(for: source, includeCompleted: false)
                    #endif
                    precondition(choices.count == count - 1 && choices.first?.id == tasks.first?.id)
                }
            }
            measure("note keystroke") { index in
                note.update(String(repeating: "a", count: index + 1))
                precondition(note.error == nil && sync.error == nil && sync.pendingCount == pending + 1)
            }
            measure("toggle completion") { index in
                precondition(store.setUserCompletion(id: tasks.last!.id, completed: index.isMultiple(of: 2)))
                precondition(sync.error == nil && sync.pendingCount == pending + (acknowledged ? 2 : 1))
            }
            measure("capture") { index in
                precondition(store.addTask(title: "Capture \(index)"))
                precondition(sync.error == nil && store.tasks.count == count + index + 1)
            }
            let exported = AppStore(directory: directory).tasks
            precondition(exported.count == store.tasks.count)
            for (saved, live) in zip(exported, store.tasks) {
                var normalized = live
                precondition(abs(saved.createdAt.timeIntervalSince(live.createdAt)) < 0.000001)
                normalized.createdAt = saved.createdAt
                precondition(saved == normalized)
            }
            precondition(NoteStore(directory: directory).text == note.text)
            let database = try ReplicaDatabase(directory: directory.appendingPathComponent("sync"))
            let expectedIDs = try database.pendingRecords().map(\.id)
            try measure("collect outbox IDs") { _ in
                #if BASELINE
                let ids = try database.pendingRecords().map(\.id)
                #else
                let ids = try database.pendingRecordIDs()
                #endif
                precondition(ids == expectedIDs)
            }
        }
    }
}
