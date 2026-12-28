import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension TaskLabelColor {
    var tint: Color {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0xAD7A38
        return BistPalette.category(NSColor(srgbRed: Double((value >> 16) & 255) / 255,
                                            green: Double((value >> 8) & 255) / 255,
                                            blue: Double(value & 255) / 255, alpha: 1))
    }
}

struct ChecklistPane: View {
    @EnvironmentObject private var bobot: BobotStore
    @ObservedObject var store: AppStore
    let openTask: (UUID) -> Void
    let focusRequest: Int
    let reducedMotion: Bool
    @ObservedObject var viewState: ChecklistViewState
    /// The project this list is narrowed to, with everything that belongs in it.
    var scope: TaskLabel? = nil
    var members: Set<UUID>? = nil
    var projects: ProjectStore? = nil
    @StateObject private var drag = TaskDragState()
    @State private var movingTask: TaskItem?

    private var collapsedParents: Set<UUID> {
        get { viewState.collapsedParents }
        nonmutating set { viewState.collapsedParents = newValue }
    }
    private var tasks: [TaskItem] { members.map { ids in store.tasks.filter { ids.contains($0.id) } } ?? store.tasks }

    var body: some View {
        TaskRetentionClock(tasks: store.tasks) { now in
            content(at: now)
        }
    }

    private func content(at now: Date) -> some View {
        let tasks = self.tasks
        let baseChecklist = ActiveChecklist(tasks: tasks, collapsedParents: [], now: now)
        let shortRows = baseChecklist.entries(for: .shortTerm)
        let longRows = baseChecklist.entries(for: .longerTerm)
        let visibleChecklist = collapsedParents.isEmpty ? baseChecklist : ActiveChecklist(tasks: tasks, collapsedParents: collapsedParents, now: now)
        let shortVisibleIDs = collapsedParents.isEmpty ? Set(shortRows.map(\.id)) : Set(visibleChecklist.entries(for: .shortTerm).map(\.id))
        let longVisibleIDs = collapsedParents.isEmpty ? Set(longRows.map(\.id)) : Set(visibleChecklist.entries(for: .longerTerm).map(\.id))
        let hierarchyValue = (shortRows + longRows).map { "\($0.id)-\($0.depth)" }
        return ZStack {
            if viewState.showHistory {
                TaskHistoryPane(store: store, members: members, now: now, openTask: openTask) { viewState.showHistory = false }
                    .transition(navigationTransition)
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Text(scope?.name ?? "All tasks").font(BistType.title).lineLimit(1).accessibilityAddTraits(.isHeader)
                        Text("\(tasks.filter { !$0.completed }.count)").font(BistType.label).monospacedDigit().foregroundColor(muted)
                            .contentTransition(.numericText()).accessibilityLabel("\(tasks.filter { !$0.completed }.count) open")
                        if tasks.contains(where: \.isSample) { Text("Sample").font(BistType.small).foregroundColor(accent) }
                        Spacer(minLength: 0)
                        KitIconButton(symbol: "clock.arrow.circlepath", label: "Past tasks") { viewState.showHistory = true }
                    }.padding(.leading, 24).padding(.trailing, 16).frame(height: 32).padding(.bottom, 4)
                    ScrollViewReader { scrollProxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            if tasks.isEmpty, let scope {
                                Text("Nothing in \(scope.name) yet. Add a task below, or drag one here from Everything.")
                                    .font(BistType.body).foregroundColor(muted).fixedSize(horizontal: false, vertical: true)
                                    .padding(.horizontal, 9).padding(.vertical, 18)
                            } else if tasks.isEmpty {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("Your next step, right here.").font(BistType.title)
                                    Text("Add a task below. Projects and subtasks keep the rest in order.").font(BistType.body).foregroundColor(muted)
                                    BistButton("Try sample tasks") { _ = store.loadSamples() }
                                        .buttonStyle(.plain).font(BistType.label).foregroundColor(accent)
                                }.padding(.horizontal, 9).padding(.vertical, 22)
                            } else {
                                section(.shortTerm, rows: shortRows, visibleIDs: shortVisibleIDs, scrollProxy: scrollProxy)
                                section(.longerTerm, rows: longRows, visibleIDs: longVisibleIDs, scrollProxy: scrollProxy)
                                if tasks.allSatisfy(\.completed) {
                                    Text(tasks.contains { !$0.isArchived(at: now) } ? "All done. Finished tasks move to Past tasks after a day." : "Nothing open\(scope.map { " in \($0.name)" } ?? ""). Add the next thing below.")
                                        .font(BistType.body).foregroundColor(muted).padding(12)
                                }
                            }
                        }
                        .animation(TaskListMotion.hierarchy(reduced: reducedMotion), value: hierarchyValue)
                        .padding(.horizontal, 16).padding(.bottom, 12)
                    }
                    }
                    TaskUndoLine(store: store).padding(.horizontal, 19).padding(.bottom, 7)
                    TaskComposer(store: store, draft: viewState.creation, scope: scope) { parentID in
                        if let parentID { collapsedParents.remove(parentID) }
                    }.padding(.horizontal, 16).padding(.bottom, 14)
                }.transition(reducedMotion ? .opacity : .offset(x: -18).combined(with: .opacity))
            }
        }
        .clipped()
        .animation(reducedMotion ? nil : .timingCurve(0.23, 1, 0.32, 1, duration: 0.20), value: viewState.showHistory)
        .popover(item: $movingTask) { task in
            TaskMovePicker(store: store, taskID: task.id) { movingTask = nil }
        }
        .onAppear(perform: consumeFocusRequest)
        .onChange(of: focusRequest) { consumeFocusRequest() }
    }

    private func section(_ horizon: TaskHorizon, rows: [ChecklistEntry], visibleIDs: Set<UUID>,
                         scrollProxy: ScrollViewProxy) -> some View {
        let inlineAnchor = inlineSubtaskAnchor(in: rows, visibleIDs: visibleIDs)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Text(horizon.title).font(.system(size: 12, weight: .semibold))
                Text("\(rows.filter { $0.depth == 0 }.count)").font(BistType.small).monospacedDigit().foregroundColor(muted)
                Spacer()
                BistButton {
                    viewState.creation.parentID = nil
                    viewState.creation.horizon = horizon
                    viewState.creation.requestFocus()
                } label: { Image(systemName: "plus").font(.system(size: 11, weight: .medium)).frame(width: 28, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundColor(muted).accessibilityLabel("Add task to \(horizon.title)")
            }.padding(.leading, 8).padding(.top, 5).frame(height: 36)
                .contentShape(Rectangle())
                .background(drag.target == .list(horizon) ? accent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .animation(TaskListMotion.feedback(reduced: reducedMotion), value: drag.target == .list(horizon))
                .onDrop(of: [.text], delegate: TaskRowDropDelegate(rowID: nil, horizon: horizon, store: store, drag: drag, didMove: revealMovedParent))
            let split = inlineAnchor.map { $0.index + 1 } ?? rows.endIndex
            taskRows(rows[..<split], deferred: rows.count > 32, horizon: horizon, visibleIDs: visibleIDs, scrollProxy: scrollProxy)
            if let inline = inlineAnchor, let parentID = viewState.inlineSubtaskParentID {
                let inlineID = "inline-subtask-\(parentID)"
                InlineSubtaskEntry(store: store, parentID: parentID, depth: inline.depth,
                                   reveal: { scrollProxy.scrollTo(inlineID, anchor: .center) },
                                   close: { viewState.inlineSubtaskParentID = nil })
                    .id(inlineID)
                    .transition(.opacity)
                taskRows(rows[split...], deferred: rows.count > 32, horizon: horizon, visibleIDs: visibleIDs, scrollProxy: scrollProxy)
            }
        }
    }

    @ViewBuilder
    private func taskRows(_ rows: ArraySlice<ChecklistEntry>, deferred: Bool, horizon: TaskHorizon,
                          visibleIDs: Set<UUID>, scrollProxy: ScrollViewProxy) -> some View {
        if deferred {
            let visible = collapsedParents.isEmpty ? rows : rows.filter { visibleIDs.contains($0.id) }[...]
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(visible) { entry in
                    row(entry, horizon: horizon, visibleIDs: visibleIDs, scrollProxy: scrollProxy)
                }
            }
            .frame(height: CGFloat(visible.count) * TaskRowReveal.height, alignment: .top)
            .clipped()
            .animation(TaskListMotion.disclosure(reduced: reducedMotion), value: collapsedParents)
        } else {
            ForEach(rows) { entry in
                row(entry, horizon: horizon, visibleIDs: visibleIDs, scrollProxy: scrollProxy)
            }
        }
    }

    @ViewBuilder
    private func row(_ entry: ChecklistEntry, horizon: TaskHorizon, visibleIDs: Set<UUID>,
                     scrollProxy: ScrollViewProxy) -> some View {
        let rowPlacement: TaskPlacement? = {
            switch drag.target {
            case .before(entry.id), .after(entry.id), .inside(entry.id): return drag.target
            default: return nil
            }
        }()
        let allLabels = ActiveChecklist.labels(for: entry.task, from: store.labels)
        let rowLabels = allLabels.filter { $0.id != scope?.id }
        ChecklistRow(entry: entry, labels: rowLabels,
                     tint: (scope ?? allLabels.first)?.color.tint ?? accent,
                     symbol: rowLabels.first.map { projects?.symbol($0) ?? "tag.fill" } ?? "tag.fill",
                     filingReason: projects?.automaticFiling(entry.task)?.reason,
                     collapsed: collapsedParents.contains(entry.id), reducedMotion: reducedMotion,
                     agentMark: bobot.agentMark(for: entry.task),
                     dragProvider: { drag.provider(for: entry.id) },
                     toggleUser: { _ = store.setUserCompletion(id: entry.id, completed: !entry.task.completed) },
                     toggleChildren: {
                         if collapsedParents.contains(entry.id) { collapsedParents.remove(entry.id) }
                         else { collapsedParents.insert(entry.id) }
                     }, addSubtask: { beginInlineSubtask(under: entry.id) },
                     toggleHorizon: entry.task.parentID == nil ? { toggleHorizon(entry.id) } : nil,
                     delete: entry.task.parentID == nil ? { _ = store.deleteTask(id: entry.id, includingSubtasks: true) } : nil,
                     open: { openTask(entry.id) })
        .equatable()
        .overlay(TaskDropIndicator(placement: rowPlacement, rowID: entry.id, depth: entry.depth, reducedMotion: reducedMotion))
        .onDrop(of: [.text], delegate: TaskRowDropDelegate(rowID: entry.id, horizon: horizon, store: store, drag: drag, didMove: revealMovedParent))
        .id(entry.id)
        .modifier(TaskRowReveal(progress: visibleIDs.contains(entry.id) ? 1 : 0))
        .animation(TaskListMotion.disclosure(reduced: reducedMotion), value: visibleIDs.contains(entry.id))
        .allowsHitTesting(visibleIDs.contains(entry.id))
        .disabled(!visibleIDs.contains(entry.id))
        .accessibilityHidden(!visibleIDs.contains(entry.id))
        .environment(\.bistFocusReveal, { scrollProxy.scrollTo(entry.id, anchor: .center) })
        .contextMenu {
            Button("Open details") { openTask(entry.id) }
            Button(entry.task.completed ? "Mark mine unfinished" : "Mark mine done") {
                _ = store.setUserCompletion(id: entry.id, completed: !entry.task.completed)
            }
            Button("Add subtask") { beginInlineSubtask(under: entry.id) }
            if let projects { DayMenu(task: entry.task, projects: projects) }
            Button("Move to…") { movingTask = entry.task }
            if entry.task.parentID != nil {
                Button("Move out one level") {
                    let parent = store.tasks.first { $0.id == entry.task.parentID }
                    if let grandparent = parent?.parentID { _ = store.moveTask(id: entry.id, to: .inside(grandparent)) }
                    else { _ = store.moveTask(id: entry.id, to: .list(entry.task.horizon)) }
                }
            }
            Menu("Move to list") {
                ForEach(TaskHorizon.allCases) { destination in
                    Button(destination.title) { _ = store.moveTask(id: entry.id, to: .list(destination)) }
                        .disabled(destination == entry.task.horizon && entry.task.parentID == nil)
                }
            }
            Divider()
            Button("Delete task", role: .destructive) { _ = store.deleteTask(id: entry.id) }
            if entry.hasChildren {
                Button("Delete task and subtasks", role: .destructive) { _ = store.deleteTask(id: entry.id, includingSubtasks: true) }
            }
            Menu("Project") {
                ForEach(projects?.projects ?? store.labels) { label in
                    Toggle(label.name, isOn: Binding(get: { entry.task.labelIDs.contains(label.id) }, set: { selected in
                        var ids = entry.task.labelIDs
                        if selected { ids.append(label.id) } else { ids.removeAll { $0 == label.id } }
                        _ = store.setTaskLabels(id: entry.id, labelIDs: ids)
                    }))
                }
            }
        }
    }

    /// The entry sits after the parent's last open subtask, so a new subtask
    /// lands directly above it and completed subtasks stay beneath.
    private func inlineSubtaskAnchor(in rows: [ChecklistEntry], visibleIDs: Set<UUID>) -> (index: Int, depth: Int)? {
        guard let parentID = viewState.inlineSubtaskParentID,
              let parentIndex = rows.firstIndex(where: { $0.id == parentID }),
              visibleIDs.contains(parentID), !rows[parentIndex].task.completed else { return nil }
        let parentDepth = rows[parentIndex].depth
        var anchor = parentIndex
        var blockOpen = false
        var index = parentIndex + 1
        while index < rows.count, rows[index].depth > parentDepth {
            if rows[index].depth == parentDepth + 1 { blockOpen = !rows[index].task.completed }
            if blockOpen && visibleIDs.contains(rows[index].id) { anchor = index }
            index += 1
        }
        return (anchor, parentDepth + 1)
    }

    private func beginInlineSubtask(under parentID: UUID) {
        collapsedParents.remove(parentID)
        viewState.inlineSubtaskParentID = parentID
    }

    /// The next row slides under the pointer after a toggle, so the second
    /// click of a double-click would otherwise move a different task.
    private func toggleHorizon(_ id: UUID) {
        if let event = NSApp.currentEvent, [.leftMouseDown, .leftMouseUp].contains(event.type),
           event.clickCount > 1 { return }
        _ = store.toggleTaskHorizon(id: id)
    }

    private func revealMovedParent(_ id: UUID?) {
        if let id { collapsedParents.remove(id) }
    }

    private var navigationTransition: AnyTransition {
        reducedMotion ? .opacity : .offset(x: 24).combined(with: .opacity)
    }

    private func consumeFocusRequest() {
        guard viewState.consumeFocusRequest(focusRequest) else { return }
        viewState.showHistory = false
        viewState.creation.requestFocus()
    }
}

struct TaskComposer: View {
    @EnvironmentObject private var bobot: BobotStore
    @ObservedObject var store: AppStore
    @ObservedObject var draft: TaskCreationDraft
    var scope: TaskLabel? = nil
    var showsParent = true
    var onCreated: (UUID?) -> Void = { _ in }
    @FocusState private var nameFocused: Bool
    @EnvironmentObject private var focusContext: BistFocusContext

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let parentID = draft.parentID, showsParent {
                Label("Subtask of \(store.tasks.first(where: { $0.id == parentID })?.title ?? "task")", systemImage: "arrow.turn.down.right")
                    .font(BistType.small).foregroundColor(muted).lineLimit(1)
            } else if draft.expanded && draft.horizon == .longerTerm {
                Text("Longer term").font(BistType.small).foregroundColor(muted)
            }
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "plus").font(.system(size: 11, weight: .semibold)).foregroundColor(accent).frame(width: 18, height: 26)
                TextField(draft.parentID == nil ? (scope.map { "Add to \($0.name)" } ?? "Add a task") : "Add a subtask", text: $draft.title, axis: .vertical)
                    .textFieldStyle(.plain).font(BistType.body).lineLimit(1...3).fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 5).onSubmit(submit)
                    .accessibilityLabel("Task name").bistTextEntry(focused: $nameFocused)
                if draft.expanded {
                    BistButton { draft.cancel(); nameFocused = false } label: {
                        Image(systemName: "xmark").font(.system(size: 8)).frame(width: 20, height: 25)
                    }.buttonStyle(.plain).foregroundColor(muted).help("Cancel task").accessibilityLabel("Cancel task")
                    BistButton(action: submit) {
                        Image(systemName: "arrow.turn.down.left").font(.system(size: 10, weight: .medium)).frame(width: 23, height: 25)
                    }.buttonStyle(.plain).foregroundColor(accent).help("Add task · Return").accessibilityLabel("Add task")
                        .disabled(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } else {
                    Text("⌘N").font(BistType.small).foregroundColor(muted).frame(height: 25)
                    BistButton { draft.detailsExpanded = true } label: {
                        Image(systemName: "chevron.down").font(.system(size: 8)).frame(width: 23, height: 25)
                    }.buttonStyle(.plain).foregroundColor(muted).accessibilityLabel("Show optional task details")
                }
            }
            if draft.expanded {
                HStack(spacing: 7) {
                    BistButton { draft.detailsExpanded.toggle() } label: {
                        HStack(spacing: 3) {
                            Image(systemName: draft.detailsExpanded ? "chevron.down" : "chevron.right").font(.system(size: 7))
                            Text("Details").font(.system(size: 10))
                        }.frame(height: 23)
                    }.buttonStyle(.plain).foregroundColor(muted).accessibilityLabel("\(draft.detailsExpanded ? "Hide" : "Show") optional details")
                    TaskTagPicker(store: store, selectedIDs: $draft.labelIDs,
                                  newLabelName: $draft.newLabelName, creatingLabel: $draft.creatingLabel, compact: true)
                    AgentHelpToggle(isOn: $draft.agentHelpRequested, compact: true)
                    Spacer(minLength: 0)
                }.frame(height: 25)
                if draft.detailsExpanded {
                    TextEditor(text: $draft.details).font(.system(size: 11)).bistTextEntry().scrollContentBackground(.hidden)
                        .frame(height: 42).padding(6).background(surfaceHighlight.opacity(0.45), in: RoundedRectangle(cornerRadius: 7))
                        .accessibilityLabel("Optional task details")
                }
            }
            if let id = draft.pendingBobotTaskID {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Task saved. Bobot assignment needs retry.").font(.system(size: 10)).foregroundColor(danger)
                    BistButton("Retry Bobot assignment") {
                        if let task = store.tasks.first(where: { $0.id == id }), bobot.assign(task) { draft.pendingBobotTaskID = nil }
                    }.buttonStyle(.plain).foregroundColor(accent).font(.system(size: 11))
                }
            }
        }.padding(.horizontal, 10).padding(.vertical, 6)
            .background(surfaceHighlight.opacity(nameFocused ? 0.8 : 0.48), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(nameFocused ? accent.opacity(0.6) : ink.opacity(0.09), lineWidth: nameFocused ? 1.2 : 0.75))
            .animation(.easeOut(duration: 0.14), value: nameFocused)
            .onChange(of: draft.expanded) {
                if !draft.expanded { draft.detailsExpanded = false; draft.creatingLabel = false }
            }
            .onAppear {
                draft.reconcileLabels(available: Set(store.labels.map(\.id)))
                draft.reconcileParent(tasks: store.tasks)
                consumeFocus()
            }
            .onChange(of: store.labels.map(\.id)) { draft.reconcileLabels(available: Set(store.labels.map(\.id))) }
            .onChange(of: store.tasks) { draft.reconcileParent(tasks: store.tasks) }
            .onChange(of: draft.focusRequest) { consumeFocus() }
    }
    private func submit() {
        guard !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        draft.reconcileParent(tasks: store.tasks)
        let parent = draft.parentID
        let sendToBobot = draft.agentHelpRequested
        // Added at the last moment, so leaving the project leaves the draft alone.
        if parent == nil, let scope, !draft.labelIDs.contains(scope.id) { draft.labelIDs.append(scope.id) }
        if draft.submit(to: store) {
            if sendToBobot, let task = store.tasks.last, !bobot.assign(task) { draft.pendingBobotTaskID = task.id }
            onCreated(parent)
        }
    }
    private func consumeFocus() {
        guard draft.consumeFocus() else { return }
        let request = draft.focusRequest
        let generation = focusContext.textDismissGeneration
        DispatchQueue.main.async {
            if draft.focusRequest == request && focusContext.textDismissGeneration == generation { nameFocused = true }
        }
    }
}

private struct AgentHelpToggle: View {
    @Binding var isOn: Bool
    var compact = false
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            BistButton { isOn.toggle() } label: {
                HStack(spacing: compact ? 4 : 7) {
                    if !compact { Image(systemName: "sparkles").font(.system(size: 10)).foregroundColor(isOn ? accent : muted) }
                    Text("Ask Bobot").font(.system(size: compact ? 10 : 11)).fixedSize()
                    if !compact { Spacer() }
                    Capsule().fill(isOn ? accent : muted.opacity(0.25)).frame(width: compact ? 23 : 28, height: compact ? 13 : 16)
                        .overlay(Circle().fill(.white).frame(width: compact ? 9 : 12, height: compact ? 9 : 12).offset(x: isOn ? 5 : -5))
                }.frame(height: compact ? 23 : 25).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Ask Bobot").accessibilityValue(isOn ? "Assign when saved" : "Off")
                .help("Assigns the task name and details to Bobot when saved.")
            if isOn && !compact { Text("Save to queue this task for Bobot. Follow it in Sessions.").font(.system(size: 9)).foregroundColor(muted) }
        }
    }
}

/// A real popover owns dismissal and focus; option rows remain compact and use
/// the same mouse/keyboard treatment as the rest of bist.
struct TaskTagPicker: View {
    @EnvironmentObject private var focusContext: BistFocusContext
    @State private var presentationID = UUID()
    @ObservedObject var store: AppStore
    @Binding var selectedIDs: [UUID]
    @Binding var newLabelName: String
    @Binding var creatingLabel: Bool
    var compact = false
    @State private var presented = false
    private var selected: [TaskLabel] { store.labels.filter { selectedIDs.contains($0.id) } }
    var body: some View {
        BistButton {
            focusContext.setPickerPresented(id: presentationID, presented: true)
            presented = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "tag").font(.system(size: 10))
                Text(selected.isEmpty ? "Project" : selected.map(\.name).joined(separator: ", ")).font(.system(size: 10)).lineLimit(1)
                    .truncationMode(.tail).frame(maxWidth: compact ? 55 : nil, alignment: .leading)
                Image(systemName: "chevron.down").font(.system(size: 7, weight: .semibold))
            }.padding(.horizontal, compact ? 6 : 8).frame(width: compact ? 88 : nil, height: compact ? 23 : 25)
                .background((selected.first?.color.tint ?? accent).opacity(0.10), in: Capsule())
        }.buttonStyle(.plain).foregroundColor(selected.first?.color.tint ?? muted)
            .accessibilityLabel("Choose project").accessibilityValue(selected.map(\.name).joined(separator: ", "))
            .popover(isPresented: $presented, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Project").font(.system(size: 12, weight: .semibold))
                        Spacer()
                        BistButton("Done") { presented = false }.buttonStyle(.plain).font(.system(size: 10, weight: .medium)).foregroundColor(accent)
                    }
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(store.labels) { label in
                                BistButton {
                                    if selectedIDs.contains(label.id) { selectedIDs.removeAll { $0 == label.id } }
                                    else { selectedIDs.append(label.id) }
                                } label: {
                                    HStack(spacing: 7) {
                                        Circle().fill(label.color.tint).frame(width: 7, height: 7)
                                        Text(label.name).font(BistType.body).lineLimit(1)
                                        Spacer()
                                        if selectedIDs.contains(label.id) { Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).foregroundColor(accent) }
                                    }.padding(.horizontal, 7).frame(height: 29).contentShape(Rectangle())
                                        .background(selectedIDs.contains(label.id) ? label.color.tint.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6))
                                }.buttonStyle(.plain).accessibilityLabel(label.name).accessibilityValue(selectedIDs.contains(label.id) ? "Selected" : "Not selected")
                            }
                        }.background(OverlayScrollStyle())
                    }.frame(height: min(174, CGFloat(max(1, store.labels.count)) * 31))
                    if creatingLabel {
                        NewTagEntry(name: $newLabelName, create: createLabel)
                    } else {
                        BistButton { creatingLabel = true } label: { Label("New project", systemImage: "plus").font(BistType.small) }
                            .buttonStyle(.plain).foregroundColor(accent)
                    }
                    if let error = store.storeError { Text(error).font(.system(size: 9)).foregroundColor(danger).fixedSize(horizontal: false, vertical: true) }
                }.padding(12).frame(width: 260).foregroundColor(ink)
                    .onExitCommand { presented = false }
            }
            .onChange(of: presented) { focusContext.setPickerPresented(id: presentationID, presented: presented) }
            .onDisappear { focusContext.setPickerPresented(id: presentationID, presented: false) }
            .onAppear(perform: pruneSelection)
            .onChange(of: store.labels.map(\.id)) { pruneSelection() }
    }
    private func pruneSelection() {
        let known = Set(store.labels.map(\.id))
        let retained = selectedIDs.filter { known.contains($0) }
        if retained != selectedIDs { selectedIDs = retained }
    }
    private func createLabel() {
        if store.addLabel(name: newLabelName, color: .amber), let label = store.labels.last {
            if !selectedIDs.contains(label.id) { selectedIDs.append(label.id) }
            newLabelName = ""; creatingLabel = false
        }
    }
}

/// Focus state lives inside the popover's own hosting hierarchy.
private struct NewTagEntry: View {
    @Binding var name: String
    let create: () -> Void
    @FocusState private var focused: Bool
    @State private var isMounted = false

    var body: some View {
        HStack(spacing: 6) {
            TextField("New project name", text: $name).textFieldStyle(.plain).bistTextEntry(focused: $focused).font(.system(size: 11))
                .padding(7).background(surfaceHighlight.opacity(0.55), in: RoundedRectangle(cornerRadius: 6))
                .onSubmit(create).accessibilityLabel("New project name")
            BistButton("Create", action: create).buttonStyle(.plain).font(.system(size: 10, weight: .medium)).foregroundColor(accent)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .onAppear {
            isMounted = true
            DispatchQueue.main.async { if isMounted { focused = true } }
        }
        .onDisappear { isMounted = false }
    }
}

private struct TaskHistoryPane: View {
    @ObservedObject var store: AppStore
    var members: Set<UUID>? = nil
    let now: Date
    private var archived: [TaskItem] { store.archivedTasks(at: now).filter { members?.contains($0.id) ?? true } }
    let openTask: (UUID) -> Void
    let close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            PanelNavigationButton(title: "Back to tasks", symbol: "chevron.left", action: close)
            HStack { Text("Past tasks").font(BistType.display); Spacer(); Text("\(archived.count)").font(BistType.small).foregroundColor(muted) }
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(archived) { task in
                        HStack(spacing: 8) {
                            BistButton { openTask(task.id) } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "checkmark").font(.system(size: 10, weight: .medium)).foregroundColor(accent)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(task.title).font(BistType.body).lineLimit(1)
                                        Text(task.completedAt.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Completion date unknown")
                                            .font(BistType.small).foregroundColor(muted)
                                    }
                                    Spacer()
                                    AgentDoneMark(task: task)
                                }.padding(.vertical, 7).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            BistButton {
                                _ = store.setUserCompletion(id: task.id, completed: false)
                            } label: {
                                Image(systemName: "arrow.uturn.backward").font(.system(size: 11)).frame(width: 26, height: 26)
                            }.buttonStyle(.plain).accessibilityLabel("Reopen \(task.title)")
                        }.padding(.horizontal, 6)
                            .contextMenu {
                                Button("Mark mine unfinished") { _ = store.setUserCompletion(id: task.id, completed: false) }
                                Button("Delete task", role: .destructive) { _ = store.deleteTask(id: task.id) }
                            }
                    }
                    if archived.isEmpty { Text("Completed tasks appear here after 24 hours.").font(.system(size: 11)).foregroundColor(muted).padding(.top, 22) }
                }
            }
            TaskUndoLine(store: store)
        }.padding(.horizontal, 20).padding(.bottom, 19)
    }
}

private struct ChecklistRow: View, Equatable {
    let entry: ChecklistEntry
    let labels: [TaskLabel]
    let tint: Color
    let symbol: String
    let filingReason: String?
    let collapsed: Bool
    let reducedMotion: Bool
    let agentMark: AgentMarkState?
    let dragProvider: () -> NSItemProvider
    let toggleUser: () -> Void
    let toggleChildren: () -> Void
    let addSubtask: () -> Void
    let toggleHorizon: (() -> Void)?
    let delete: (() -> Void)?
    let open: () -> Void
    @State private var hovered = false
    @State private var checkHovered = false
    @FocusState private var actionsFocused: Bool

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.entry == rhs.entry &&
        lhs.labels == rhs.labels &&
        lhs.tint == rhs.tint && lhs.symbol == rhs.symbol && lhs.filingReason == rhs.filingReason &&
        lhs.collapsed == rhs.collapsed &&
        lhs.reducedMotion == rhs.reducedMotion &&
        lhs.agentMark == rhs.agentMark &&
        (lhs.toggleHorizon != nil) == (rhs.toggleHorizon != nil) &&
        (lhs.delete != nil) == (rhs.delete != nil)
    }

    var body: some View {
        HStack(spacing: 0) {
            TaskDragGrip()
                .foregroundColor(muted.opacity(hovered ? 0.9 : 0)).frame(width: 16, height: TaskRowReveal.height)
                .contentShape(Rectangle()).onDrag(dragProvider) {
                    HStack(spacing: 9) {
                        TaskDragGrip().foregroundColor(accent)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.task.title).font(.system(size: 11, weight: .medium)).lineLimit(1)
                            if entry.hasChildren {
                                Text("With subtasks").font(.system(size: 9)).foregroundColor(muted)
                            }
                        }
                    }.foregroundColor(ink).padding(.horizontal, 12).padding(.vertical, 9)
                        .frame(maxWidth: 260, alignment: .leading)
                        .background(ivory, in: RoundedRectangle(cornerRadius: 9))
                        .shadow(color: ink.opacity(0.14), radius: 8, x: 0, y: 4)
                }
                .accessibilityLabel("Drag \(entry.task.title) to move or nest")
            BistButton(focusRadius: 5, action: toggleUser) {
                KitCheck(done: entry.task.completed, tint: tint, hovered: checkHovered)
                    .frame(width: 26, height: TaskRowReveal.height).contentShape(Rectangle())
            }.buttonStyle(KitPress()).onHover { checkHovered = $0 }
                .accessibilityLabel("\(entry.task.completed ? "Mark mine unfinished" : "Mark mine done"): \(entry.task.title)")
                .accessibilityValue(entry.task.completed ? "Done by me" : "Not done by me")
                .accessibilityHint("Subtasks stay as they are. Checking every subtask checks this task too.")
            Color.clear.frame(width: CGFloat(min(entry.depth, 5)) * 12)
            if entry.hasChildren {
                BistButton(focusRadius: 4, action: toggleChildren) {
                    Image(systemName: "chevron.right").font(.system(size: 8, weight: .medium))
                        .rotationEffect(.degrees(collapsed ? 0 : 90))
                        .animation(TaskListMotion.disclosure(reduced: reducedMotion), value: collapsed)
                        .foregroundColor(muted).frame(width: 22, height: 26).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("\(collapsed ? "Expand" : "Collapse") subtasks of \(entry.task.title)")
                    .accessibilityValue(collapsed ? "Collapsed" : "Expanded")
            } else { Color.clear.frame(width: 22) }
            BistButton(focusRadius: 4, action: open) {
                Text(entry.task.title).font(BistType.body)
                    .foregroundColor(entry.task.completed ? muted : ink).strikethrough(entry.task.completed, color: muted.opacity(0.6))
                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, showsActions ? actionsWidth : 0)
                    .frame(height: TaskRowReveal.height).contentShape(Rectangle())
            }.buttonStyle(.plain).overlay(alignment: .trailing) { actions }.accessibilityLabel("Details for \(entry.task.title), level \(entry.depth + 1)")
            if let label = labels.first {
                ProjectChip(label: label, symbol: symbol, extra: labels.count - 1, automatic: filingReason != nil)
                    .frame(maxWidth: 104, alignment: .trailing).fixedSize(horizontal: false, vertical: true).padding(.leading, 6)
                    .help(filingReason.map { "Filed for you. \($0)" } ?? "")
                    .accessibilityLabel("Project: \(labels.map(\.name).joined(separator: ", "))\(filingReason == nil ? "" : ", filed automatically")")
            }
            if agentMark != nil {
                AgentDoneMarkView(status: agentMark, title: entry.task.title).frame(width: 22, height: 26)
            }
        }
        .padding(.trailing, 6)
        .frame(height: TaskRowReveal.height)
        .background(ink.opacity(hovered ? 0.05 : 0), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onHover { hovered = $0 }
        .animation(TaskListMotion.hierarchy(reduced: reducedMotion), value: entry.depth)
        .animation(reducedMotion ? nil : .easeOut(duration: 0.14), value: entry.task.completed)
    }
}

extension ChecklistRow {
    private static let actionWidth: CGFloat = 25
    private var showsActions: Bool { hovered || actionsFocused }
    private var actionsWidth: CGFloat {
        Self.actionWidth * CGFloat((entry.task.completed ? 0 : 1) + (toggleHorizon == nil ? 0 : 1) + (delete == nil ? 0 : 1)) + 2
    }
    /// Sits at the end of the title, which shortens to make room. The project
    /// stays where it was, so nothing on the row gets covered.
    private var actions: some View {
        HStack(spacing: 0) {
            if !entry.task.completed { action("plus", help: "Add subtask", label: "Add subtask to \(entry.task.title)", perform: addSubtask) }
            if let toggleHorizon {
                let destination = entry.task.horizon.other
                action(destination.moveSymbol, help: "Move to \(destination.title)", label: "Move \(entry.task.title) to \(destination.title)", perform: toggleHorizon)
            }
            if let delete {
                action("trash", help: entry.hasChildren ? "Delete task and subtasks" : "Delete task", label: "Delete \(entry.task.title)", perform: delete)
            }
        }
        .fixedSize()
        .focused($actionsFocused)
        .opacity(showsActions ? 1 : 0).allowsHitTesting(showsActions)
        .animation(reducedMotion ? nil : .easeOut(duration: 0.12), value: hovered)
    }
    private func action(_ symbol: String, help: String, label: String, perform: @escaping () -> Void) -> some View {
        BistButton(focusRadius: 6, action: perform) {
            Image(systemName: symbol).font(.system(size: 11, weight: .medium)).frame(width: Self.actionWidth, height: 26).contentShape(Rectangle())
        }.buttonStyle(KitPress()).foregroundColor(muted).help(help).accessibilityLabel(label)
    }
}

/// Return adds the subtask and keeps the field open for the next one.
/// Escape, or leaving the field empty, closes it.
private struct InlineSubtaskEntry: View {
    @ObservedObject var store: AppStore
    let parentID: UUID
    let depth: Int
    let reveal: () -> Void
    let close: () -> Void
    @State private var title = ""
    @State private var isMounted = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Color.clear.frame(width: 16 + 26 + CGFloat(min(depth, 5)) * 12)
            Image(systemName: "plus").font(.system(size: 9)).foregroundColor(accent).frame(width: 16, height: 26)
            TextField("Add a subtask", text: $title)
                .textFieldStyle(.plain).font(BistType.body)
                .bistTextEntry(focused: $focused)
                .onSubmit(submit)
                .onExitCommand(perform: close)
                .accessibilityLabel("New subtask name")
            BistButton(action: close) {
                Image(systemName: "xmark").font(.system(size: 8)).frame(width: 20, height: 26)
            }.buttonStyle(.plain).foregroundColor(muted).help("Done adding subtasks").accessibilityLabel("Done adding subtasks")
        }
        .frame(height: TaskRowReveal.height)
        .padding(.trailing, 8)
        .background(surfaceHighlight.opacity(0.22), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(accent.opacity(focused ? 0.45 : 0.2), lineWidth: 0.8))
        .onAppear {
            isMounted = true
            DispatchQueue.main.async { if isMounted { focused = true; reveal() } }
        }
        .onDisappear { isMounted = false }
        .onChange(of: focused) {
            guard !focused else { return }
            DispatchQueue.main.async {
                if isMounted && !focused && title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { close() }
            }
        }
    }

    private func submit() {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let parent = store.tasks.first(where: { $0.id == parentID }) else { close(); return }
        if store.addTask(title: title, parentID: parentID, horizon: parent.horizon) {
            title = ""
            DispatchQueue.main.async { if isMounted { focused = true; reveal() } }
        }
    }
}

struct AgentDoneMark: View {
    let task: TaskItem
    @EnvironmentObject private var bobot: BobotStore
    var body: some View {
        AgentDoneMarkView(status: bobot.agentMark(for: task), title: task.title)
    }
}

private struct AgentDoneMarkView: View {
    let status: AgentMarkState?
    let title: String
    var body: some View {
        if let status {
            Group {
                if status.done {
                    Image(systemName: "checkmark.seal.fill").font(.system(size: 12)).foregroundColor(accent)
                } else {
                    Circle().strokeBorder(muted.opacity(0.3), lineWidth: 0.8).frame(width: 10, height: 10)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Agent completion for \(title)")
            .accessibilityValue(status.value)
            .accessibilityHint(status.hint)
        }
    }
}

private struct TaskUndoLine: View {
    @ObservedObject var store: AppStore
    var body: some View {
        if let error = store.storeError {
            Text(error).font(.system(size: 10)).foregroundColor(danger).frame(maxWidth: .infinity, alignment: .leading).lineLimit(3)
        } else if store.canUndo {
            HStack(spacing: 7) {
                Text(store.lastActionLabel ?? "Updated").font(BistType.small).foregroundColor(muted).lineLimit(1)
                Spacer()
                BistButton("Undo") { _ = store.undo() }.buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundColor(accent)
                    .accessibilityLabel("Undo last local action")
            }.frame(height: 22)
        }
    }
}

/// Projection only: archiving never rewrites data or adds an Undo action.
struct TaskRetentionClock<Content: View>: View {
    let tasks: [TaskItem]
    @ViewBuilder let content: (Date) -> Content
    @State private var now = Date()

    var body: some View {
        content(now)
            .task(id: tasks.compactMap(\.archiveDate)) {
                while !Task.isCancelled {
                    now = Date()
                    guard let next = tasks.compactMap(\.archiveDate).filter({ $0 > now }).min() else { return }
                    do { try await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow))) }
                    catch { return }
                }
            }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in now = Date() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in now = Date() }
    }
}
