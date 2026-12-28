import AppKit
import SwiftUI

struct TaskInspector: View {
    let taskID: UUID
    @ObservedObject var store: AppStore
    var projects: ProjectStore? = nil
    let close: () -> Void
    let reviewAgentResults: () -> Void
    let drafts: TaskInspectorDrafts

    var body: some View {
        if let task = store.tasks.first(where: { $0.id == taskID }) {
            TaskInspectorContent(taskID: taskID, store: store, projects: projects, close: close,
                                 reviewAgentResults: reviewAgentResults, draft: drafts.draft(for: task))
        } else { MissingTask(close: close) }
    }
}

private struct MissingTask: View {
    let close: () -> Void
    var body: some View {
        VStack(spacing: 12) {
            Text("This task is no longer in your list.").font(BistType.body).foregroundColor(muted)
            KitAction("Back to tasks", action: close)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A page you edit in place. Text saves itself a moment after you stop typing.
private struct TaskInspectorContent: View {
    @EnvironmentObject private var bobot: BobotStore
    let taskID: UUID
    @ObservedObject var store: AppStore
    let projects: ProjectStore?
    let close: () -> Void
    let reviewAgentResults: () -> Void
    @ObservedObject var draft: TaskInspectorDraft
    @State private var localError: String?
    @State private var movePresented = false
    @State private var checkHovered = false
    @State private var confirmingDelete = false
    @State private var edited = false
    @Environment(\.bistReduced) private var reduced

    private var task: TaskItem? { store.tasks.first { $0.id == taskID } }
    private var link: URL? { AppStore.safeURL(draft.sourceURL.trimmingCharacters(in: .whitespacesAndNewlines)) }

    var body: some View {
        if let task {
            let tint = ActiveChecklist.labels(for: task, from: store.labels).first?.color.tint ?? accent
            VStack(alignment: .leading, spacing: 0) {
                topBar(task).padding(.bottom, 14)
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if draft.incoming != nil { conflictNotice }
                        titleRow(task, tint: tint)
                        properties(task)
                        notes
                        subtasksSection(tint: tint)
                        agentSection(task)
                        sourceSection
                    }.padding(.bottom, 24).background(OverlayScrollStyle())
                }
                if let error = localError ?? store.storeError {
                    Text(error).font(BistType.small).foregroundColor(danger).fixedSize(horizontal: false, vertical: true).padding(.vertical, 8)
                }
            }
            .padding(.horizontal, 20)
            .onAppear { draft.reconcile(with: task) }
            .onChange(of: InspectorText(task: task)) { _, _ in if let task = self.task { draft.reconcile(with: task) } }
            .task(id: draft.text) {
                guard draft.isDirty else { return }
                do { try await Task.sleep(for: .milliseconds(800)) } catch { return }
                _ = persist()
            }
            .onDisappear {
                if draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let task = self.task { draft.title = task.title }
                _ = persist()
            }
        } else { MissingTask(close: close) }
    }

    private func topBar(_ task: TaskItem) -> some View {
        HStack(spacing: 6) {
            PanelNavigationButton(title: "Back", symbol: "chevron.left", action: close)
                .accessibilityHint("Your changes are already saved.")
            Spacer()
            if task.isSample { Text("Sample").font(BistType.small).foregroundColor(muted) }
            Text(draft.isDirty ? "Editing" : "Saved").font(BistType.small).foregroundColor(muted).opacity(edited ? 1 : 0)
                .contentTransition(.opacity).animation(BistMotion.quick(reduced), value: draft.isDirty).padding(.trailing, 4)
                .accessibilityHidden(!edited).onChange(of: draft.isDirty) { if draft.isDirty { edited = true } }
            KitIconButton(symbol: "arrow.turn.down.right", label: "Move task") { movePresented = true }
                .popover(isPresented: $movePresented) { TaskMovePicker(store: store, taskID: taskID) { movePresented = false } }
            KitIconButton(symbol: "trash", label: "Delete task") {
                if hasSubtasks { confirmingDelete = true } else if store.deleteTask(id: taskID) { close() }
            }
        }.confirmationDialog("This task has subtasks", isPresented: $confirmingDelete) {
            Button("Delete task and subtasks", role: .destructive) { if store.deleteTask(id: taskID, includingSubtasks: true) { close() } }
            Button("Delete task, keep subtasks", role: .destructive) { if store.deleteTask(id: taskID) { close() } }
            Button("Cancel", role: .cancel) {}
        }
    }
    private var hasSubtasks: Bool { store.tasks.contains { $0.parentID == taskID } }

    private func titleRow(_ task: TaskItem, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 12) {
            BistButton(focusRadius: 8) { _ = store.setUserCompletion(id: taskID, completed: !task.completed) } label: {
                KitCheck(done: task.completed, tint: tint, size: 21, hovered: checkHovered).frame(width: 24, height: 28).contentShape(Rectangle())
            }.buttonStyle(KitPress()).onHover { checkHovered = $0 }
                .accessibilityLabel(task.completed ? "Mark mine unfinished" : "Mark mine done")
                .accessibilityValue(task.completed ? "Done by me" : "Not done by me")
            VStack(alignment: .leading, spacing: 5) {
                TextField("Task name", text: $draft.title, axis: .vertical).textFieldStyle(.plain).font(.system(size: 20, weight: .semibold))
                    .foregroundColor(task.completed ? muted : ink).lineLimit(1...4).bistTextEntry().accessibilityLabel("Task name")
                TextField("Next action", text: $draft.nextAction, prompt: Text("What’s the very next step?"), axis: .vertical)
                    .textFieldStyle(.plain).font(BistType.body).foregroundColor(ink.opacity(0.85)).lineLimit(1...3)
                    .bistTextEntry().accessibilityLabel("Next action")
            }
        }
    }

    // MARK: Properties

    private func properties(_ task: TaskItem) -> some View {
        let labels = ActiveChecklist.labels(for: task, from: store.labels)
        let parents = store.parentChoices(for: taskID, includeCompleted: true)
        return VStack(alignment: .leading, spacing: 0) {
            if let projects {
                ProjectPicker(projects: projects, selection: labels.first?.id) { _ = projects.setTask(taskID, project: $0) } trigger: { active in
                    KitPropertyLabel(title: "Project", value: labels.isEmpty ? "None" : labels.map(\.name).joined(separator: ", "),
                                     symbol: labels.first.map(projects.symbol) ?? "circle.dashed",
                                     tint: labels.first?.color.tint ?? muted, hovered: active, placeholder: labels.isEmpty)
                }
                if let filing = projects.automaticFiling(task) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Image(systemName: "sparkle").font(.system(size: 8))
                        Text("Filed for you. \(filing.reason)").fixedSize(horizontal: false, vertical: true)
                    }.font(BistType.small).foregroundColor(muted).padding(.leading, 87).padding(.bottom, 5)
                }
            }
            KitPicker(title: "When", selection: task.horizon,
                      options: TaskHorizon.allCases.map { KitOption(id: $0, title: $0.title, symbol: $0 == .shortTerm ? "sun.max" : "calendar") },
                      select: { if $0 != task.horizon || task.parentID != nil { _ = store.moveTask(id: taskID, to: .list($0)) } }) { active in
                KitPropertyLabel(title: "When", value: task.horizon.title, symbol: task.horizon == .shortTerm ? "sun.max" : "calendar", hovered: active)
            }.help(task.parentID == nil ? "" : "Changing this moves the task and its subtasks out of its parent.")
            if let projects { DayProperties(task: task, projects: projects) }
            KitPicker(title: "Parent", selection: task.parentID,
                      options: [KitOption(id: UUID?.none, title: "None")] + parents.map { KitOption(id: Optional($0.id), title: $0.title) },
                      select: { _ = store.reparentTask(id: taskID, parentID: $0) }) { active in
                let parent = task.parentID.flatMap { id in store.tasks.first { $0.id == id } }
                KitPropertyLabel(title: "Part of", value: parent?.title ?? "None", symbol: "arrow.turn.down.right", hovered: active, placeholder: parent == nil)
            }
            if !store.sessions.isEmpty || task.linkedSessionID != nil {
                KitPicker(title: "Saved session", selection: task.linkedSessionID,
                          options: [KitOption(id: UUID?.none, title: "None")] + store.sessions.map { KitOption(id: Optional($0.id), title: "\($0.provider.displayName): \($0.title)") },
                          select: { _ = store.linkTask(id: taskID, sessionID: $0) }) { active in
                    let session = task.linkedSessionID.flatMap { id in store.sessions.first { $0.id == id } }
                    KitPropertyLabel(title: "Session", value: session?.title ?? "None", symbol: "bubble.left", hovered: active, placeholder: session == nil)
                }.disabled(task.agentCompletion != nil)
            }
        }.padding(.horizontal, -9)
    }

    // MARK: Text

    private var notes: some View {
        VStack(alignment: .leading, spacing: 8) {
            KitHeading(title: "Notes")
            ZStack(alignment: .topLeading) {
                // Invisible copy of the text, so the editor is as tall as its words.
                Text(draft.notes + " ").font(BistType.body).padding(.horizontal, 5).frame(maxWidth: .infinity, minHeight: 58, alignment: .topLeading)
                    .opacity(0).accessibilityHidden(true)
                if draft.notes.isEmpty {
                    Text("Add detail, links or context").font(BistType.body).foregroundColor(muted).padding(.horizontal, 5).allowsHitTesting(false).accessibilityHidden(true)
                }
                TextEditor(text: $draft.notes).font(BistType.body).scrollContentBackground(.hidden).scrollDisabled(true).bistTextEntry()
                    .accessibilityLabel("Task notes")
            }.padding(.horizontal, 7).padding(.vertical, 10)
                .background(surfaceHighlight.opacity(0.48), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(ink.opacity(0.075), lineWidth: 0.75))
        }
    }

    private func subtasksSection(tint: Color) -> some View {
        TaskRetentionClock(tasks: store.tasks) { now in
            let subtasks = ActiveChecklist(tasks: store.tasks, collapsedParents: [], now: now).children(of: taskID)
            VStack(alignment: .leading, spacing: 4) {
                KitHeading(title: "Subtasks", count: subtasks.isEmpty ? nil : subtasks.filter { !$0.completed }.count).padding(.bottom, 2)
                ForEach(subtasks) { subtask in
                    SubtaskRow(task: subtask, tint: tint) { _ = store.setUserCompletion(id: subtask.id, completed: !subtask.completed) }
                }
                TaskComposer(store: store, draft: draft.subtaskCreation, showsParent: false).padding(.top, 2)
            }.animation(BistMotion.slide(reduced), value: subtasks.map(\.id))
        }
    }

    // MARK: Agent

    private func agentSection(_ task: TaskItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                KitHeading(title: "Agent")
                AgentDoneMark(task: task)
            }
            BobotAssignment(task: task, saveDraft: { persist() ? store.tasks.first { $0.id == taskID } : nil })
            if let result = task.agentCompletion {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Result reviewed by you", systemImage: "checkmark.seal.fill").font(BistType.label).foregroundColor(accent)
                    Text(result.summary).font(BistType.body).fixedSize(horizontal: false, vertical: true)
                    Text("Observed \(result.observedAt.formatted(date: .abbreviated, time: .shortened)), reviewed \(result.reviewedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(BistType.small).foregroundColor(muted)
                    HStack(spacing: 8) {
                        if let url = AppStore.safeURL(result.artifactURL) {
                            KitAction("Open result", symbol: "arrow.up.right") { NSWorkspace.shared.open(url) }
                        }
                        KitAction("Clear review") { _ = store.clearAgentCompletion(taskID: taskID) }
                            .help("Removes this local record. Your own checkmark stays.")
                    }
                }.kitCard()
            } else if task.linkedSessionID != nil {
                KitAction("Review agent results", symbol: "checkmark.seal") { if persist() { reviewAgentResults() } }
            }
        }
    }

    // MARK: Source

    @ViewBuilder private var sourceSection: some View {
        if draft.moreExpanded || !draft.source.isEmpty || !draft.sourceURL.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    KitHeading(title: "Source")
                    Spacer()
                    if let link { KitIconButton(symbol: "arrow.up.right", label: "Open source", size: 11) { NSWorkspace.shared.open(link) } }
                }.frame(height: 24)
                line("Where this came from", text: $draft.source, label: "Source")
                line("https://…", text: $draft.sourceURL, label: "Source link")
            }
        } else {
            BistButton { draft.moreExpanded = true } label: {
                Label("Add source link", systemImage: "link").font(BistType.small).foregroundColor(muted).frame(height: 28).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }
    private func line(_ prompt: String, text: Binding<String>, label: String) -> some View {
        TextField(prompt, text: text).textFieldStyle(.plain).font(BistType.body).bistTextEntry()
            .padding(.horizontal, 11).frame(height: 34).background(ink.opacity(0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .accessibilityLabel(label)
    }

    private var conflictNotice: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("This task changed somewhere else while you were editing. Your text is still here.").font(BistType.body)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                KitAction("Keep mine", prominent: true) { draft.keepDraft(); _ = persist() }
                KitAction("Use the other one") { draft.useLatest(); localError = nil }
            }
        }.padding(13).frame(maxWidth: .infinity, alignment: .leading)
            .background(accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    /// False means the text on screen is not in the store yet.
    private func persist() -> Bool {
        localError = nil
        guard draft.isDirty else { return true }
        let saved = draft.autosave(to: store, taskID: taskID)
        let text = draft.sourceURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty, AppStore.safeURL(text) == nil {
            localError = "The link needs to start with http or https. Everything else is saved."
        }
        return saved
    }
}

private struct SubtaskRow: View {
    let task: TaskItem
    let tint: Color
    let toggle: () -> Void
    @State private var hovered = false
    var body: some View {
        HStack(spacing: 10) {
            BistButton(focusRadius: 7, action: toggle) {
                KitCheck(done: task.completed, tint: tint, hovered: hovered).frame(width: 20, height: 30).contentShape(Rectangle())
            }.buttonStyle(KitPress()).accessibilityLabel("\(task.completed ? "Reopen" : "Complete") subtask \(task.title)")
            Text(task.title).font(BistType.body).foregroundColor(task.completed ? muted : ink)
                .strikethrough(task.completed, color: muted.opacity(0.6)).lineLimit(2)
            Spacer(minLength: 0)
            AgentDoneMark(task: task)
        }.frame(minHeight: 30).onHover { hovered = $0 }
    }
}
