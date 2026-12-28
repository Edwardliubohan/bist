import Foundation
import Combine

/// Owned by the persistent panel view, so navigation never discards a capture
/// draft or silently changes the user's tree and visibility choices.
final class ChecklistViewState: ObservableObject {
    @Published var collapsedParents: Set<UUID> = []
    @Published var showLabels = false
    @Published var showHistory = false
    @Published var inlineSubtaskParentID: UUID?
    let creation = TaskCreationDraft()
    private(set) var lastConsumedFocusRequest = 0

    /// Requests are monotonic within the panel lifetime. Reopening by mouse or
    /// receiving a stale view callback cannot replay an earlier keyboard request.
    func consumeFocusRequest(_ request: Int) -> Bool {
        guard request > lastConsumedFocusRequest else { return false }
        lastConsumedFocusRequest = request
        return true
    }
}

struct ChecklistEntry: Identifiable, Equatable {
    let task: TaskItem
    let depth: Int
    let hasChildren: Bool
    var id: UUID { task.id }
}

struct ActiveChecklist {
    let tasks: [TaskItem]
    let collapsedParents: Set<UUID>
    var now: Date = Date()

    func children(of parentID: UUID) -> [TaskItem] {
        let children = Dictionary(grouping: tasks.filter { $0.parentID != nil }, by: { $0.parentID! })
        var visited: Set<UUID> = [parentID]
        return visibleSiblings(children[parentID] ?? [], children: children, visited: &visited)
    }

    func entries(for horizon: TaskHorizon) -> [ChecklistEntry] {
        let ids = Set(tasks.map(\.id))
        let children = Dictionary(grouping: tasks.filter { $0.parentID != nil }, by: { $0.parentID! })
        var visited = Set<UUID>()
        var result: [ChecklistEntry] = []
        func append(_ task: TaskItem, depth: Int) {
            result.append(ChecklistEntry(task: task, depth: depth,
                                         hasChildren: hasActiveDescendants(task.id, seen: [])))
            let descendants = visibleSiblings(children[task.id] ?? [], children: children, visited: &visited)
            if !collapsedParents.contains(task.id) {
                descendants.forEach { append($0, depth: depth + 1) }
            }
        }
        func hasActiveDescendants(_ parentID: UUID, seen: Set<UUID>) -> Bool {
            guard !seen.contains(parentID) else { return false }
            var next = seen; next.insert(parentID)
            return (children[parentID] ?? []).contains { !$0.isArchived(at: now) || hasActiveDescendants($0.id, seen: next) }
        }
        let roots = tasks.filter { ($0.parentID == nil || !ids.contains($0.parentID!)) && $0.horizon == horizon }
        visibleSiblings(roots, children: children, visited: &visited).forEach { append($0, depth: 0) }
        return result
    }

    /// Archived tasks hand their place to their visible descendants. The
    /// resulting sibling group keeps open tasks in stored order, followed by
    /// completed ones with the most recent completion first.
    private func visibleSiblings(_ candidates: [TaskItem], children: [UUID: [TaskItem]],
                                 visited: inout Set<UUID>) -> [TaskItem] {
        var flattened: [TaskItem] = []
        func collect(_ task: TaskItem) {
            guard visited.insert(task.id).inserted else { return }
            if task.isArchived(at: now) { (children[task.id] ?? []).forEach(collect) }
            else { flattened.append(task) }
        }
        candidates.forEach(collect)
        return Self.completedLast(flattened)
    }

    static func labels(for task: TaskItem, from allLabels: [TaskLabel]) -> [TaskLabel] {
        guard !task.labelIDs.isEmpty else { return [] }
        let ids = Set(task.labelIDs)
        return allLabels.filter { ids.contains($0.id) }
    }

    static func completedLast(_ siblings: [TaskItem]) -> [TaskItem] {
        let open = siblings.filter { !$0.completed }
        let done = siblings.enumerated().filter { $0.element.completed }.sorted { left, right in
            switch (left.element.completedAt, right.element.completedAt) {
            case let (leftDate?, rightDate?) where leftDate != rightDate: return leftDate > rightDate
            case (_?, nil): return true
            case (nil, _?): return false
            default: return left.offset < right.offset
            }
        }.map(\.element)
        return open + done
    }
}

/// Creation intentionally has no session, source, next-action, date, or urgency
/// fields. Nothing reaches the store until the single atomic submit succeeds.
final class TaskCreationDraft: ObservableObject {
    @Published var title = ""
    @Published var details = ""
    @Published var labelIDs: [UUID] = []
    @Published var agentHelpRequested = false
    @Published var pendingBobotTaskID: UUID?
    @Published var detailsExpanded = false
    @Published var parentID: UUID?
    @Published var horizon: TaskHorizon = .shortTerm
    @Published var newLabelName = ""
    @Published var creatingLabel = false
    @Published private(set) var focusRequest = 0
    private(set) var consumedFocusRequest = 0
    private let initialParentID: UUID?

    init(parentID: UUID? = nil) { self.parentID = parentID; initialParentID = parentID }
    var expanded: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !details.isEmpty ||
            !labelIDs.isEmpty || agentHelpRequested || !newLabelName.isEmpty || detailsExpanded
    }
    func requestFocus() { focusRequest += 1 }
    func consumeFocus() -> Bool {
        guard focusRequest > consumedFocusRequest else { return false }
        consumedFocusRequest = focusRequest; return true
    }
    func reconcileLabels(available ids: Set<UUID>) {
        labelIDs = labelIDs.filter { ids.contains($0) }
    }
    /// Global capture falls back to its current list when its chosen parent is
    /// deleted. Inspector capture stays pinned so its draft can return via Undo.
    func reconcileParent(tasks: [TaskItem]) {
        if let initialParentID {
            if let parent = tasks.first(where: { $0.id == initialParentID }) {
                parentID = parent.id
                horizon = parent.horizon
            }
            return
        }
        guard let parentID else { return }
        if let parent = tasks.first(where: { $0.id == parentID }) {
            horizon = parent.horizon
        } else {
            self.parentID = nil
        }
    }
    func cancel() {
        resetFields()
        parentID = initialParentID; horizon = .shortTerm
        // Invalidate any focus callback queued before the user cancelled.
        focusRequest += 1; consumedFocusRequest = focusRequest
    }
    @MainActor
    @discardableResult func submit(to store: AppStore) -> Bool {
        reconcileParent(tasks: store.tasks)
        guard store.addTask(title: title, details: details, labelIDs: labelIDs,
                            agentHelpRequested: agentHelpRequested, parentID: parentID, horizon: horizon) else { return false }
        resetFields()
        return true
    }
    private func resetFields() {
        title = ""; details = ""; labelIDs = []; agentHelpRequested = false
        detailsExpanded = false; newLabelName = ""; creatingLabel = false
    }
}

struct InspectorText: Equatable {
    var title: String
    var nextAction: String
    var notes: String
    var source: String
    var sourceURL: String
    var agentHelpRequested: Bool

    init(task: TaskItem) {
        title = task.title; nextAction = task.nextAction; notes = task.notes
        source = task.source ?? ""; sourceURL = task.sourceURL ?? ""
        agentHelpRequested = task.agentHelpRequested
    }
    init(title: String, nextAction: String, notes: String, source: String, sourceURL: String, agentHelpRequested: Bool) {
        self.title = title; self.nextAction = nextAction; self.notes = notes
        self.source = source; self.sourceURL = sourceURL
        self.agentHelpRequested = agentHelpRequested
    }
}

extension InspectorText {
    var normalized: InspectorText {
        func clean(_ value: String) -> String { value.trimmingCharacters(in: .whitespacesAndNewlines) }
        return InspectorText(title: clean(title), nextAction: clean(nextAction), notes: clean(notes), source: clean(source),
                             sourceURL: clean(sourceURL), agentHelpRequested: agentHelpRequested)
    }
}

/// A task's unsaved text lives beyond the inspector's view lifetime. Model-only
/// organization changes do not reset it; conflicting text never overwrites it.
final class TaskInspectorDraft: ObservableObject {
    @Published var title: String
    @Published var nextAction: String
    @Published var notes: String
    @Published var source: String
    @Published var sourceURL: String
    @Published var agentHelpRequested: Bool
    @Published var detailsExpanded = false
    @Published var moreExpanded = false
    @Published var newLabelName = ""
    @Published var creatingLabel = false
    let subtaskCreation: TaskCreationDraft
    var subtaskTitle: String {
        get { subtaskCreation.title }
        set { subtaskCreation.title = newValue }
    }
    @Published private(set) var incoming: InspectorText?
    private var baseline: InspectorText

    init(task: TaskItem) {
        let initial = InspectorText(task: task)
        title = initial.title; nextAction = initial.nextAction; notes = initial.notes
        source = initial.source; sourceURL = initial.sourceURL; baseline = initial
        agentHelpRequested = initial.agentHelpRequested
        subtaskCreation = TaskCreationDraft(parentID: task.id)
    }
    var text: InspectorText {
        InspectorText(title: title, nextAction: nextAction, notes: notes, source: source, sourceURL: sourceURL,
                      agentHelpRequested: agentHelpRequested)
    }
    /// Trailing spaces while typing are not a change worth saving.
    var isDirty: Bool { text.normalized != baseline.normalized }
    func reconcile(with task: TaskItem) {
        let latest = InspectorText(task: task)
        guard latest != baseline else { incoming = nil; return }
        if !isDirty || text == latest { load(latest) }
        else { incoming = latest }
    }
    func acceptedSave(_ task: TaskItem) { load(InspectorText(task: task)) }
    fileprivate func rebase(_ value: InspectorText) { baseline = value; incoming = nil }
    func useLatest() { if let incoming { load(incoming) } }
    func keepDraft() { if let incoming { baseline = incoming; self.incoming = nil } }
    private func load(_ value: InspectorText) {
        baseline = value; incoming = nil
        title = value.title; nextAction = value.nextAction; notes = value.notes
        source = value.source; sourceURL = value.sourceURL
        agentHelpRequested = value.agentHelpRequested
    }
    @MainActor
    @discardableResult func save(to store: AppStore, taskID: UUID) -> Bool {
        guard let task = store.tasks.first(where: { $0.id == taskID }) else { return false }
        reconcile(with: task)
        guard incoming == nil else { return false }
        let link = sourceURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard store.updateTask(id: taskID, title: title, notes: notes, nextAction: nextAction,
                               source: source, sourceURL: link.isEmpty ? nil : link,
                               agentHelpRequested: agentHelpRequested) else { return false }
        if let saved = store.tasks.first(where: { $0.id == taskID }) { acceptedSave(saved) }
        return true
    }
}

extension TaskInspectorDraft {
    /// Saves without touching what is on screen, so the caret never moves.
    @MainActor
    @discardableResult func autosave(to store: AppStore, taskID: UUID) -> Bool {
        guard let task = store.tasks.first(where: { $0.id == taskID }) else { return false }
        guard isDirty else { return true }
        let typed = text
        reconcile(with: task)
        guard incoming == nil else { return false }
        // A half-typed link or an empty title waits. Everything else still saves.
        var ready = typed
        if typed.normalized.title.isEmpty { ready.title = task.title }
        let link = typed.normalized.sourceURL
        if !link.isEmpty, AppStore.safeURL(link) == nil { ready.sourceURL = task.sourceURL ?? "" }
        if ready.normalized != InspectorText(task: task).normalized {
            let url = ready.normalized.sourceURL
            guard store.updateTask(id: taskID, title: ready.title, notes: ready.notes, nextAction: ready.nextAction,
                                   source: ready.source, sourceURL: url.isEmpty ? nil : url,
                                   agentHelpRequested: ready.agentHelpRequested) else { return false }
        }
        if let saved = store.tasks.first(where: { $0.id == taskID }) { rebase(InspectorText(task: saved)) }
        return !isDirty
    }
}

final class TaskInspectorDrafts: ObservableObject {
    private var drafts: [UUID: TaskInspectorDraft] = [:]
    private var deletedDraftIDs: [UUID] = []
    private let deletedDraftLimit: Int

    /// Deleted tasks can return through Undo. Keep their entire inspector draft
    /// (including an unsent subtask) for this panel session, bounded separately
    /// from live tasks. Only the exact UUID can reclaim a retained draft.
    init(deletedDraftLimit: Int = 100) {
        self.deletedDraftLimit = max(0, deletedDraftLimit)
    }

    func draft(for task: TaskItem) -> TaskInspectorDraft {
        deletedDraftIDs.removeAll { $0 == task.id }
        if let draft = drafts[task.id] { return draft }
        let draft = TaskInspectorDraft(task: task)
        drafts[task.id] = draft
        return draft
    }
    /// Saves everything typed so far. False when some text still can't be saved.
    @MainActor func saveAll(to store: AppStore) -> Bool {
        let live = Set(store.tasks.map(\.id))
        var complete = true
        for (id, draft) in drafts where live.contains(id) && draft.isDirty {
            complete = draft.autosave(to: store, taskID: id) && complete
        }
        return complete
    }
    func retainTasks(ids: Set<UUID>, undoableIDs: @autoclosure () -> Set<UUID>? = nil) {
        if drafts.keys.allSatisfy(ids.contains) {
            deletedDraftIDs.removeAll()
            return
        }
        if let undoableIDs = undoableIDs() {
            let recoverable = ids.union(undoableIDs)
            drafts = drafts.filter { recoverable.contains($0.key) }
            deletedDraftIDs.removeAll { !recoverable.contains($0) || ids.contains($0) }
            return
        }
        deletedDraftIDs.removeAll { ids.contains($0) }
        let alreadyDeleted = Set(deletedDraftIDs)
        let newlyDeleted = drafts.keys.filter { !ids.contains($0) && !alreadyDeleted.contains($0) }
        // Stable ordering when a subtree disappears in one update. Repeated
        // reconciliation must not refresh the age of an already deleted draft.
        deletedDraftIDs.append(contentsOf: newlyDeleted.sorted { $0.uuidString < $1.uuidString })
        let excess = max(0, deletedDraftIDs.count - deletedDraftLimit)
        for id in deletedDraftIDs.prefix(excess) { drafts.removeValue(forKey: id) }
        deletedDraftIDs.removeFirst(excess)
    }
}
