import SwiftUI

/// The day on one page. One big thing, what is due, then everything else for now.
struct TodaySections: View {
    @ObservedObject var store: AppStore
    @ObservedObject var projects: ProjectStore
    let actions: ProjectActions
    @Environment(\.bistReduced) private var reduced
    private static let shown = 6

    var body: some View {
        let day = projects.today()
        VStack(alignment: .leading, spacing: 20) {
            if let big = day.big {
                BigThingCard(task: big, label: label(big), store: store, projects: projects) { actions.openTask(big.id) }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Nothing on for today").font(BistType.title)
                    Text("Add a task and the longest one becomes your big thing.").font(BistType.body).foregroundColor(muted)
                    KitAction("Add a task", symbol: "plus", action: actions.addTask)
                }.frame(maxWidth: .infinity, alignment: .leading).kitCard()
            }
            VStack(alignment: .leading, spacing: 2) {
                KitHeading(title: "Due today", count: day.due.isEmpty ? nil : day.due.count).padding(.bottom, 2)
                if day.due.isEmpty {
                    Text(projects.plan.due.isEmpty ? "Nothing yet. Right click any task to set a due date." : "Nothing else has to happen today.")
                        .font(BistType.body).foregroundColor(muted).padding(.leading, 8).frame(minHeight: 28)
                }
                ForEach(day.due) { row($0) }
            }
            if !day.next.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    KitHeading(title: "To do", count: day.next.count).padding(.bottom, 2)
                    ForEach(day.next.prefix(Self.shown)) { row($0) }
                    if day.next.count > Self.shown {
                        BistButton("Show all in Tasks") { actions.openTab(0) }
                            .buttonStyle(.plain).font(BistType.small).foregroundColor(accent).padding(.leading, 8).frame(height: 24)
                    }
                }
            }
        }.animation(BistMotion.slide(reduced), value: day)
    }
    private func label(_ task: TaskItem) -> TaskLabel? { projects.label(projects.membership[task.id]?.first) }
    private func row(_ task: TaskItem) -> some View {
        TodayRow(task: task, label: label(task), projects: projects,
                 toggle: { _ = store.setUserCompletion(id: task.id, completed: !task.completed) }, open: { actions.openTask(task.id) })
    }
}

private struct BigThingCard: View {
    let task: TaskItem
    let label: TaskLabel?
    @ObservedObject var store: AppStore
    @ObservedObject var projects: ProjectStore
    let open: () -> Void
    @State private var checkHovered = false
    private var tint: Color { label?.color.tint ?? accent }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(task.completed ? "Big thing done" : "Today’s big thing").font(.system(size: 12, weight: .semibold)).foregroundColor(tint)
                Spacer()
                if task.completed { KitAction("Pick another", symbol: "arrow.right") { projects.pickBigAgain() } }
                else { DayMenuButton(task: task, projects: projects) }
            }.frame(height: 28)
            HStack(alignment: .top, spacing: 12) {
                BistButton(focusRadius: 8) { _ = store.setUserCompletion(id: task.id, completed: !task.completed) } label: {
                    KitCheck(done: task.completed, tint: tint, size: 24, hovered: checkHovered).frame(width: 28, height: 28).contentShape(Rectangle())
                }.buttonStyle(KitPress()).onHover { checkHovered = $0 }
                    .accessibilityLabel(task.completed ? "Mark unfinished: \(task.title)" : "Mark done: \(task.title)")
                BistButton(focusRadius: 8, action: open) {
                    Text(task.title).font(BistType.display).strikethrough(task.completed, color: muted).foregroundColor(task.completed ? muted : ink)
                        .lineLimit(3).multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 28, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Details for \(task.title)")
            }
            HStack(spacing: 8) {
                if let label { ProjectChip(label: label, symbol: projects.symbol(label)) }
                Text(detail).font(BistType.small).foregroundColor(muted).lineLimit(1)
            }.padding(.leading, 40)
            if !task.completed, let next = step {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.turn.down.right").font(.system(size: 11, weight: .semibold)).foregroundColor(tint)
                    Text(next).font(BistType.body).fontWeight(.medium).lineLimit(2)
                }.padding(.leading, 40).accessibilityElement(children: .combine).accessibilityLabel("Start with \(next)")
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(tint.opacity(0.22), lineWidth: 0.75))
        .contextMenu { DayMenu(task: task, projects: projects) }
    }
    /// Where to start, from the task's own next action or its first open subtask.
    private var step: String? {
        if !task.nextAction.isEmpty { return task.nextAction }
        return store.tasks.first { $0.parentID == task.id && !$0.completed }?.title
    }
    private var detail: String {
        let known = projects.plan.estimate(task)
        let minutes = TaskEstimate.text(projects.plan.minutes(task, in: store.tasks))
        var parts = [known?.manual == true ? minutes : "about \(minutes)"]
        if let due = projects.due(task) {
            let text = DayPlan.dueText(due)
            parts.append(text.hasSuffix("late") ? text : "due \(["Today", "Tomorrow"].contains(text) ? text.lowercased() : text)")
        }
        return parts.joined(separator: ", ")
    }
}

private struct TodayRow: View {
    let task: TaskItem
    let label: TaskLabel?
    @ObservedObject var projects: ProjectStore
    let toggle: () -> Void
    let open: () -> Void
    @State private var hovered = false
    @State private var checkHovered = false
    var body: some View {
        HStack(spacing: 10) {
            BistButton(focusRadius: 7, action: toggle) {
                KitCheck(done: task.completed, tint: label?.color.tint ?? accent, size: 17, hovered: checkHovered).frame(width: 18, height: 32).contentShape(Rectangle())
            }.buttonStyle(KitPress()).onHover { checkHovered = $0 }.accessibilityLabel("Mark done: \(task.title)")
            BistButton(focusRadius: 7, action: open) {
                HStack(spacing: 8) {
                    Text(task.title).font(BistType.body).lineLimit(1)
                    Spacer(minLength: 0)
                    if let due = projects.due(task), due != DayPlan.day(Date()) {
                        Text(DayPlan.dueText(due)).font(BistType.small).foregroundColor(due < DayPlan.day(Date()) ? danger : muted)
                    }
                    if let label { ProjectSymbol(symbol: projects.symbol(label), size: 10).foregroundColor(label.color.tint).frame(width: 16).help(label.name) }
                }.frame(height: 32).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Details for \(task.title)\(label.map { ", \($0.name)" } ?? "")")
            DayMenuButton(task: task, projects: projects).opacity(hovered ? 1 : 0)
        }.padding(.leading, 8).padding(.trailing, 2)
            .background(ink.opacity(hovered ? 0.045 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .onHover { hovered = $0 }
            .contextMenu { DayMenu(task: task, projects: projects) }
    }
}

private struct DayMenuButton: View {
    let task: TaskItem
    @ObservedObject var projects: ProjectStore
    var body: some View {
        Menu { DayMenu(task: task, projects: projects) } label: { Image(systemName: "ellipsis").frame(width: 28, height: 28) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().bistPointingHand()
            .accessibilityLabel("Plan \(task.title)")
    }
}

/// When it is due, how long it takes, and whether it is the day's big thing.
struct DayMenu: View {
    let task: TaskItem
    let projects: ProjectStore
    var body: some View {
        if !task.completed {
            Button("Make it today’s big thing") { projects.setBig(task.id) }
                .disabled(projects.plan.big.map { $0.taskID == task.id && $0.day == DayPlan.day(Date()) } ?? false)
        }
        Menu("Due") {
            ForEach(DueChoice.allCases, id: \.self) { choice in
                Button(choice.title) { projects.setDue(task.id, choice.date()) }
            }
            if projects.due(task) != nil {
                Divider()
                Button("No due date") { projects.setDue(task.id, nil) }
            }
        }
        Menu("Takes") {
            ForEach(TaskEstimate.choices, id: \.self) { minutes in
                Button(TaskEstimate.text(minutes)) { projects.setMinutes(task.id, minutes) }
            }
            if projects.plan.estimate(task)?.manual == true {
                Divider()
                Button("Guess for me") { projects.setMinutes(task.id, nil) }
            }
        }
    }
}

enum DueChoice: CaseIterable {
    case today, tomorrow, nextWeek
    var title: String {
        switch self { case .today: return "Today"; case .tomorrow: return "Tomorrow"; case .nextWeek: return "Next Monday" }
    }
    func date(now: Date = Date(), calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        switch self {
        case .today: return today
        case .tomorrow: return calendar.date(byAdding: .day, value: 1, to: today) ?? today
        case .nextWeek: return calendar.nextDate(after: today, matching: DateComponents(weekday: 2), matchingPolicy: .nextTime) ?? today
        }
    }
}

/// Due and Takes in the task inspector. Its own view, so it follows the plan.
struct DayProperties: View {
    let task: TaskItem
    @ObservedObject var projects: ProjectStore
    @State private var presented = false
    @State private var hovered = false
    var body: some View {
        let due = projects.due(task)
        BistButton(focusRadius: 8) { presented = true } label: {
            KitPropertyLabel(title: "Due", value: due.map { DayPlan.dueText($0) } ?? "None", symbol: "calendar.badge.clock",
                             tint: due.map { $0 < DayPlan.day(Date()) } ?? false ? danger : muted, hovered: hovered || presented, placeholder: due == nil)
        }.buttonStyle(.plain).onHover { hovered = $0 }.accessibilityLabel("Due, \(due.map { DayPlan.dueText($0) } ?? "none")")
            .popover(isPresented: $presented, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        ForEach(DueChoice.allCases, id: \.self) { choice in KitAction(choice.title) { set(choice.date()) } }
                    }
                    DatePicker("Due date", selection: Binding(get: { due.flatMap { DayPlan.date($0) } ?? Date() }, set: { set($0) }), displayedComponents: .date)
                        .datePickerStyle(.graphical).labelsHidden()
                    if due != nil { KitAction("No due date", symbol: "xmark") { set(nil) } }
                }.padding(12)
            }
        let known = projects.plan.estimate(task)
        KitPicker(title: "Takes", selection: known?.manual == true ? known?.minutes : nil,
                  options: [KitOption(id: Int?.none, title: "Guess for me", symbol: "sparkle")]
                    + TaskEstimate.choices.map { KitOption(id: Optional($0), title: TaskEstimate.text($0), symbol: "clock") },
                  select: { projects.setMinutes(task.id, $0) }) { active in
            KitPropertyLabel(title: "Takes", value: (known?.manual == true ? "" : "About ") + TaskEstimate.text(projects.plan.minutes(task, in: projects.store.tasks)),
                             symbol: "clock", hovered: active, placeholder: known?.manual != true)
        }
    }
    private func set(_ date: Date?) { projects.setDue(task.id, date); presented = false }
}
