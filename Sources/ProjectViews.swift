import AppKit
import SwiftUI

enum ProjectFormMode: Hashable { case new, edit(UUID) }

/// What the pages can ask the panel to do.
struct ProjectActions {
    var openTask: (UUID) -> Void = { _ in }
    var openSession: (LocalAgentSession) -> Void = { _ in }
    var openTab: (Int) -> Void = { _ in }
    var selectProject: (UUID?, PageStage.Spot?) -> Void = { _, _ in }
    var newProject: () -> Void = {}
    var editProject: (UUID) -> Void = { _ in }
    var learn: () -> Void = {}
    var addTask: () -> Void = {}
}

// MARK: Everything

struct PortfolioPage: View {
    @ObservedObject var store: AppStore
    @ObservedObject var projects: ProjectStore
    let stage: PageStage
    let actions: ProjectActions

    /// Whatever needs a person leads. Then the most recently active one with work left.
    private var ordered: [TaskLabel] {
        func rank(_ label: TaskLabel) -> (Int, Date) {
            let stats = projects.stats[label.id] ?? ProjectStats()
            let need = stats.health == .needsYou ? 3 : stats.health == .blocked ? 2 : stats.open > 0 ? 1 : 0
            return (need, stats.lastActivity ?? .distantPast)
        }
        guard let lead = store.labels.max(by: { rank($0) < rank($1) }) else { return [] }
        return [lead] + store.labels.filter { $0.id != lead.id }
    }
    private func nextStep(_ label: TaskLabel) -> String? {
        if let step = projects.profile(label.id).brief?.nextStep, !step.isEmpty { return step }
        let next = projects.stats[label.id]?.nextTaskID
        return store.tasks.first { $0.id == next }?.title
    }
    private func card(_ label: TaskLabel, lead: Bool) -> some View {
        ProjectCard(label: label, profile: projects.profile(label.id), stats: projects.stats[label.id] ?? ProjectStats(),
                    briefing: projects.briefing.contains(label.id), lead: lead, nextStep: lead ? nextStep(label) : nil) {
            actions.selectProject(label.id, stage.spots[label.id])
        }
        .projectSpot(glyph: lead ? 52 : 34, inset: lead ? 18 : 14) { stage.spots[label.id] = $0 }
        .id(label.id)
    }

    private var waiting: [LocalAgentSession] {
        projects.sessions.filter { $0.needsInput || ($0.awaitingReply && Date().timeIntervalSince($0.modifiedAt) < 3 * 86_400) }
            .sorted { $0.modifiedAt > $1.modifiedAt }
    }
    private var unfiled: [TaskItem] { store.tasks.filter { !$0.completed && projects.membership[$0.id] == nil } }

    var body: some View {
        ScrollViewReader { scroll in
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Everything").font(BistType.hero)
                    Text(summary).font(BistType.body).foregroundColor(muted).contentTransition(.numericText())
                }.accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                if !projects.settings.onboarded { LearnInvitation(projects: projects, learn: actions.learn) }
                if !waiting.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        KitHeading(title: "Waiting on you", count: waiting.count)
                        ForEach(waiting.prefix(3)) { session in
                            ProjectSessionRow(session: session, label: projects.label(projects.sessionProjects[session.id]), projects: projects) { actions.openSession(session) }
                        }
                        if waiting.count > 3 {
                            BistButton("Show all \(waiting.count)") { actions.openTab(1) }
                                .buttonStyle(.plain).font(BistType.small).foregroundColor(accent).padding(.leading, 8).frame(height: 24)
                        }
                    }
                }
                if store.labels.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("No projects yet").font(BistType.title)
                        Text("A project holds the tasks, agent sessions and notes for one part of your life.")
                            .font(BistType.body).foregroundColor(muted).fixedSize(horizontal: false, vertical: true)
                        KitAction("New project", symbol: "plus", action: actions.newProject)
                    }.kitCard()
                } else {
                    let ordered = self.ordered
                    VStack(spacing: 10) {
                        card(ordered[0], lead: true)
                        Mosaic { ForEach(ordered.dropFirst()) { card($0, lead: false) } }
                    }
                }
                if !unfiled.isEmpty && !store.labels.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        KitHeading(title: "Without a project", count: unfiled.count).padding(.bottom, 2)
                        ForEach(unfiled.prefix(8)) { task in
                            UnfiledRow(task: task, projects: projects, open: { actions.openTask(task.id) })
                        }
                        if unfiled.count > 8 {
                            BistButton("See all in Tasks") { actions.openTab(0) }
                                .buttonStyle(.plain).font(BistType.small).foregroundColor(accent).padding(.leading, 8).frame(height: 24)
                        }
                    }
                }
                if let error = projects.error { Text(error).font(BistType.small).foregroundColor(danger).fixedSize(horizontal: false, vertical: true) }
            }.padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 24).background(OverlayScrollStyle())
        }.scrollIndicators(.never)
            // Coming back from a project lands on its card, not at the top.
            .onAppear { if let last = stage.lastProject { scroll.scrollTo(last) } }
        }
    }
    private var summary: String {
        let all = projects.overall
        let week = all.rhythm.suffix(7).reduce(0, +)
        var parts = ["\(all.open) open", "\(week) finished this week"]
        if !waiting.isEmpty { parts.append("\(waiting.count) waiting on you") }
        return parts.joined(separator: ", ")
    }
}

private struct LearnInvitation: View {
    @ObservedObject var projects: ProjectStore
    let learn: () -> Void
    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Let \(projects.settings.engine.title) work out your projects").font(BistType.title)
                Text("It reads the sources you choose, suggests projects, then sorts new tasks and sessions into them. You approve the list first.")
                    .font(BistType.label).fontWeight(.regular).foregroundColor(muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            KitAction("Set up", prominent: true, action: learn)
        }.padding(14).background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }
}

private struct ProjectCard: View {
    let label: TaskLabel
    let profile: ProjectProfile
    let stats: ProjectStats
    let briefing: Bool
    var lead = false
    var nextStep: String? = nil
    let open: () -> Void
    @State private var hovered = false
    @Environment(\.bistReduced) private var reduced

    private var tint: Color { label.color.tint }
    private var symbol: String { ProjectProfile.symbol(profile.symbol, for: label.name) }
    private var text: String {
        if let brief = profile.brief { return brief.summary }
        if !profile.goal.isEmpty { return profile.goal }
        return stats.open + stats.sessions == 0 ? "Nothing here yet." : "\(stats.open) open tasks and \(stats.sessions) recent sessions."
    }
    var body: some View {
        BistButton(focusRadius: 14, action: open) {
            VStack(alignment: .leading, spacing: lead ? 14 : 10) {
                HStack(spacing: lead ? 14 : 10) {
                    ProjectGlyph(symbol: symbol, tint: tint, size: lead ? 52 : 34, progress: stats.progress)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(label.name).font(lead ? BistType.display : BistType.title).lineLimit(1).truncationMode(.tail)
                        Text(footer).font(BistType.small).foregroundColor(muted).monospacedDigit().lineLimit(1)
                    }.layoutPriority(1)
                    Spacer(minLength: 4)
                    if briefing { ProgressView().controlSize(.mini) }
                    else if lead { HealthPill(health: stats.health) }
                    else if stats.health == .needsYou || stats.health == .blocked { HealthPill(health: stats.health, compact: true) }
                }
                Text(text).font(lead ? BistType.body : BistType.label).fontWeight(.regular).lineSpacing(lead ? 3 : 1)
                    .foregroundColor(ink.opacity(0.86)).lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .topLeading).multilineTextAlignment(.leading)
                if lead, let nextStep {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.turn.down.right").font(.system(size: 11, weight: .semibold)).foregroundColor(tint)
                        Text(nextStep).font(BistType.body).fontWeight(.semibold).lineLimit(1)
                    }.accessibilityHidden(true)
                }
                if !lead { Spacer(minLength: 0) }
                HStack(alignment: .bottom) {
                    if lead { RhythmBars(values: stats.rhythm, tint: tint, height: 22) }
                    Spacer(minLength: 0)
                    HStack(spacing: 5) {
                        Text("Open").font(BistType.label).opacity(hovered ? 1 : 0).offset(x: hovered || reduced ? 0 : 6)
                        Image(systemName: "arrow.right").font(.system(size: 10, weight: .bold)).offset(x: hovered && !reduced ? 2 : 0)
                    }.foregroundColor(hovered ? ink : muted)
                }
            }.padding(lead ? 18 : 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .projectSurface(label.color.wash, symbol: symbol, strong: lead, mark: lead ? 150 : 88)
        }
        .buttonStyle(KitPress(scale: 0.985)).onHover { hovered = $0 }
        .animation(BistMotion.quick(reduced), value: hovered)
        .accessibilityLabel("\(label.name), \(stats.health.title), \(stats.open) open. \(text)\(nextStep.map { " Next, \($0)." } ?? "")")
    }
    private var footer: String {
        guard let progress = stats.progress else { return "\(stats.open) open" }
        return "\(Int((progress * 100).rounded()))% done, \(stats.open) open"
    }
}

private struct UnfiledRow: View {
    let task: TaskItem
    @ObservedObject var projects: ProjectStore
    let open: () -> Void
    @State private var hovered = false
    var body: some View {
        HStack(spacing: 6) {
            BistButton(focusRadius: 8, action: open) {
                Text(task.title).font(BistType.body).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 32).contentShape(Rectangle())
            }.buttonStyle(.plain)
            ProjectPicker(projects: projects, selection: nil) { _ = projects.setTask(task.id, project: $0) } trigger: { active in
                Text("Choose project").font(BistType.small).foregroundColor(active ? accent : muted)
                    .padding(.horizontal, 8).frame(height: 24).background(ink.opacity(active ? 0.07 : 0.035), in: Capsule())
            }
        }.padding(.leading, 8).padding(.trailing, 4)
            .background(ink.opacity(hovered ? 0.045 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .onHover { hovered = $0 }
    }
}

struct ProjectPicker<Trigger: View>: View {
    @ObservedObject var projects: ProjectStore
    let selection: UUID?
    let select: (UUID?) -> Void
    @ViewBuilder let trigger: (Bool) -> Trigger
    var body: some View {
        KitPicker(title: "Project", selection: selection,
                  options: [KitOption(id: UUID?.none, title: "No project", symbol: "circle.dashed")]
                    + projects.projects.map { KitOption(id: Optional($0.id), title: $0.name, symbol: projects.symbol($0), tint: $0.color.tint) },
                  select: select, trigger: trigger)
    }
}

private struct ProjectSessionRow: View {
    let session: LocalAgentSession
    var label: TaskLabel? = nil
    @ObservedObject var projects: ProjectStore
    let open: () -> Void
    @State private var hovered = false
    private var waiting: Bool { session.awaitingReply }
    private var line: String {
        let text = session.question ?? SessionDigest.question(session.preview) ?? session.activity
        return SessionText.plain(text)
    }
    var body: some View {
        BistButton(focusRadius: 8, action: open) {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: waiting ? "questionmark.bubble.fill" : "bubble.left").font(.system(size: 11))
                    .foregroundColor(waiting ? accent : muted).frame(width: 16, height: 17)
                VStack(alignment: .leading, spacing: 2) {
                    Text(SessionText.plain(session.title)).font(BistType.body).fontWeight(.medium).lineLimit(1)
                    if !line.isEmpty { Text(line).font(BistType.small).foregroundColor(muted).lineLimit(1) }
                }
                Spacer(minLength: 6)
                if let label { ProjectChip(label: label, symbol: projects.symbol(label)) }
                Text(SessionText.age(session.modifiedAt)).font(BistType.small).monospacedDigit().foregroundColor(muted).frame(height: 17)
            }.padding(.horizontal, 8).padding(.vertical, 7).contentShape(Rectangle())
                .background(ink.opacity(hovered ? 0.05 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }.buttonStyle(.plain).onHover { hovered = $0 }
            .accessibilityLabel("\(session.title)\(waiting ? ", waiting on you" : "")")
    }
}

// MARK: One project

private struct SectionTops: PreferenceKey {
    static let defaultValue: [ProjectPage.Section: CGFloat] = [:]
    static func reduce(value: inout [ProjectPage.Section: CGFloat], nextValue: () -> [ProjectPage.Section: CGFloat]) { value.merge(nextValue()) { $1 } }
}

struct ProjectPage: View {
    /// Shared with the card this page grows out of, so the two line up exactly.
    static let glyph: CGFloat = 56, inset: CGFloat = 20, top: CGFloat = 8
    enum Section: Int, CaseIterable {
        case brief, tasks, milestones, sessions, note
        /// The foot of the page, tracked but never shown as a section.
        case end
        static let shown = allCases.dropLast()
        var title: String { ["Status", "Next up", "Milestones", "Sessions", "Note", ""][rawValue] }
    }
    let label: TaskLabel
    @ObservedObject var store: AppStore
    @ObservedObject var projects: ProjectStore
    let stage: PageStage
    let actions: ProjectActions
    @State private var section = Section.brief
    @State private var pinned = false
    @State private var reading = ReadingPosition()
    @EnvironmentObject private var focusContext: BistFocusContext
    @State private var goal = ""
    @State private var milestone = ""
    @State private var showSignals = false
    @State private var dismissed = Set<String>()
    @FocusState private var goalFocused: Bool
    @FocusState private var milestoneFocused: Bool
    @Environment(\.bistReduced) private var reduced

    private var profile: ProjectProfile { projects.profile(label.id) }
    private var stats: ProjectStats { projects.stats[label.id] ?? ProjectStats() }
    private var tint: Color { label.color.tint }
    private var open: [TaskItem] {
        let members = projects.tasks(in: label.id).filter { !$0.completed }
        let ids = Set(members.map(\.id))
        return members.filter { $0.horizon == .shortTerm && !($0.parentID.map(ids.contains) ?? false) }
            + members.filter { $0.horizon == .longerTerm && !($0.parentID.map(ids.contains) ?? false) }
    }
    private var sessions: [LocalAgentSession] {
        projects.sessions(in: label.id).sorted { ($0.awaitingReply ? 1 : 0, $0.modifiedAt) > ($1.awaitingReply ? 1 : 0, $1.modifiedAt) }
    }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    briefSection.modifier(anchor(.brief))
                    nextSection.modifier(anchor(.tasks))
                    milestoneSection.modifier(anchor(.milestones))
                    if !sessions.isEmpty { sessionSection.modifier(anchor(.sessions)) }
                    noteSection.modifier(anchor(.note))
                    if let next { nextProject(next) }
                    Color.clear.frame(height: 0).modifier(anchor(.end))
                }.padding(.horizontal, Self.inset).padding(.top, Self.top).padding(.bottom, 24).background(OverlayScrollStyle())
            }.scrollIndicators(.never).coordinateSpace(name: "projectScroll")
                .background(GeometryReader { proxy in
                    Color.clear.onAppear { reading.height = proxy.size.height }.onChange(of: proxy.size.height) { reading.height = proxy.size.height }
                })
                .onPreferenceChange(SectionTops.self, perform: track)
                .overlay(alignment: .top) { if pinned { sectionBar(scroll).transition(barTransition) } }
                .animation(BistMotion.quick(reduced), value: pinned)
        }
        .onAppear { goal = profile.goal }
        .onChange(of: goal) {
            let text = goal.trimmingCharacters(in: .whitespacesAndNewlines)
            if goalFocused { projects.update(label.id, debounce: true) { $0.goal = text } }
        }
        .onChange(of: profile.goal) { if !goalFocused { goal = profile.goal } }
        .onDisappear { saveGoal(); projects.flush() }
    }

    // MARK: Finding your way

    private func anchor(_ section: Section) -> SectionAnchor { SectionAnchor(section: section) }
    private var barTransition: AnyTransition { reduced ? .opacity : .offset(y: -10).combined(with: .opacity) }
    private func track(_ tops: [Section: CGFloat]) {
        let past = (tops[.brief] ?? 100) < 44
        if past != pinned { pinned = past }
        reading.tops = tops
        // A click has already said where it is going.
        if !reading.jumping { markCurrent() }
    }
    private func markCurrent() {
        let tops = reading.tops
        let current = Section.shown.last { (tops[$0] ?? .infinity) < 110 } ?? .brief
        if current != section { section = current }
    }
    /// Takes over once the name has scrolled away, and says which part you are in.
    private func sectionBar(_ scroll: ScrollViewProxy) -> some View {
        HStack(spacing: 8) {
            BistButton(focusRadius: 8) { jump(to: .brief, scroll, top: true) } label: {
                HStack(spacing: 8) {
                    ProjectGlyph(symbol: projects.symbol(label), tint: tint, size: 24, progress: stats.progress)
                    Text(label.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                }.frame(height: 32).contentShape(Rectangle())
            }.buttonStyle(KitPress()).accessibilityLabel("Back to the top of \(label.name)")
            Spacer(minLength: 4)
            ViewThatFits(in: .horizontal) {
                KitTabs(items: Section.shown.filter { $0 != .sessions || !sessions.isEmpty }.map { .init(id: $0, title: $0.title) },
                        selection: section, fontSize: 11, spacing: 7) { jump(to: $0, scroll) }.fixedSize()
                Text(section.title).font(BistType.small).foregroundColor(muted)
            }
        }.padding(.leading, 14).padding(.trailing, 12).frame(height: 42)
            .background { ZStack { ivory.opacity(0.97); label.color.wash.opacity(0.13) } }
            .overlay(alignment: .bottom) { Rectangle().fill(tint.opacity(0.22)).frame(height: 0.75) }
    }
    private func jump(to target: Section, _ scroll: ScrollViewProxy, top: Bool = false) {
        section = target
        reading.jump += 1
        let jump = reading.jump
        reading.jumping = true
        withAnimation(reduced || focusContext.keyboardNavigation ? nil : .timingCurve(0.3, 0.9, 0.3, 1, duration: 0.42)) {
            if top { scroll.scrollTo("top", anchor: .top) } else { scroll.scrollTo(target, anchor: .top) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard jump == reading.jump else { return }
            reading.jumping = false
            // The last sections cannot reach the top, so the foot of the page
            // counts as arriving. Anywhere else, you scrolled away yourself.
            let landed = abs((reading.tops[target] ?? .infinity) - 52) < 12
            if !landed && (reading.tops[.end] ?? 0) > reading.height { markCurrent() }
        }
    }
    private var next: TaskLabel? {
        guard store.labels.count > 1, let index = store.labels.firstIndex(where: { $0.id == label.id }) else { return nil }
        return store.labels[(index + 1) % store.labels.count]
    }
    /// The page ends in the next one, so you can read straight through your projects.
    private func nextProject(_ next: TaskLabel) -> some View {
        let stats = projects.stats[next.id] ?? ProjectStats()
        return BistButton(focusRadius: 14) { actions.selectProject(next.id, stage.footer) } label: {
            HStack(spacing: 10) {
                ProjectGlyph(symbol: projects.symbol(next), tint: next.color.tint, size: 34, progress: stats.progress)
                VStack(alignment: .leading, spacing: 1) {
                    Text(next.name).font(BistType.title).lineLimit(1)
                    Text("Next project, \(stats.open) open").font(BistType.small).foregroundColor(muted).monospacedDigit()
                }
                Spacer(minLength: 8)
                Image(systemName: "arrow.right").font(.system(size: 12, weight: .bold)).foregroundColor(next.color.tint)
            }.padding(14).projectSurface(next.color.wash, symbol: projects.symbol(next), mark: 70)
        }.buttonStyle(KitPress(scale: 0.985)).padding(.top, 8)
            .projectSpot(glyph: 34, inset: 14) { stage.footer = $0 }
            .accessibilityLabel("Next project, \(next.name), \(stats.open) open")
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            ProjectGlyph(symbol: projects.symbol(label), tint: tint, size: Self.glyph, progress: stats.progress)
                .help(progressText)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(label.name).font(BistType.hero).lineLimit(1).minimumScaleFactor(0.7).layoutPriority(1).accessibilityAddTraits(.isHeader)
                    ViewThatFits(in: .horizontal) { HealthPill(health: stats.health); HealthPill(health: stats.health, compact: true) }
                }
                TextField("What does done look like?", text: $goal, axis: .vertical).textFieldStyle(.plain)
                    .font(BistType.body).foregroundColor(ink.opacity(0.85)).lineLimit(1...3)
                    .bistTextEntry(focused: $goalFocused).onSubmit { saveGoal(); goalFocused = false }
                    .onChange(of: goalFocused) { if !goalFocused { saveGoal() } }
                    .accessibilityLabel("Goal for \(label.name)")
                Text(progressText).font(BistType.small).foregroundColor(muted).monospacedDigit()
                if stats.rhythm.contains(where: { $0 > 0 }) { RhythmBars(values: stats.rhythm, tint: tint, height: 24).padding(.top, 6) }
            }
            Spacer(minLength: 0)
            KitIconButton(symbol: "slider.horizontal.3", label: "Edit project") { actions.editProject(label.id) }
        }
        .background(alignment: .topTrailing) { watermark }
        .id("top")
    }
    /// Drifts slower than the page, which is what makes the header feel deep.
    private var watermark: some View {
        ProjectSymbol(symbol: projects.symbol(label), size: 92).foregroundColor(label.color.wash).opacity(0.17)
            .rotationEffect(.degrees(-10)).fixedSize().frame(width: 110, height: 92)
            .visualEffect { [reduced] content, proxy in
                content.offset(y: reduced ? 0 : -(proxy.frame(in: .named("projectScroll")).minY - 14) * 0.45)
            }
            .offset(x: -26, y: -2).allowsHitTesting(false).accessibilityHidden(true)
    }
    private var progressText: String {
        if !profile.milestones.isEmpty {
            return "\(profile.milestones.filter(\.done).count) of \(profile.milestones.count) milestones, \(stats.open) open"
        }
        return "\(stats.open) open, \(stats.doneRecently) finished in 30 days"
    }
    private func saveGoal() {
        let clean = String(goal.trimmingCharacters(in: .whitespacesAndNewlines).prefix(400))
        if clean != profile.goal, store.labels.contains(where: { $0.id == label.id }) { projects.update(label.id) { $0.goal = clean } }
    }

    // MARK: Brief

    @ViewBuilder private var briefSection: some View {
        let busy = projects.briefing.contains(label.id)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                KitHeading(title: "How it’s going")
                Spacer()
                if let brief = profile.brief {
                    Text("\(brief.engine.title), \(SessionText.age(brief.generatedAt)) ago").font(BistType.small).foregroundColor(muted)
                }
                if projects.settings.onboarded {
                    if busy { ProgressView().controlSize(.mini).frame(width: 28, height: 28) }
                    else { KitIconButton(symbol: "arrow.clockwise", label: "Refresh brief", size: 11) { Task { await projects.refreshBrief(label.id) } } }
                }
            }.frame(height: 28)
            if let brief = profile.brief {
                Text(brief.summary).font(BistType.body).lineSpacing(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                if !brief.nextStep.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.turn.down.right").font(.system(size: 11, weight: .semibold)).foregroundColor(tint)
                        Text(brief.nextStep).font(BistType.body).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if !hasTask(brief.nextStep) {
                            KitIconButton(symbol: "plus", label: "Add next step as a task", size: 11) { add(brief.nextStep) }
                        }
                    }.padding(.leading, 11).padding(.trailing, 5).padding(.vertical, 5)
                        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                if !brief.signals.isEmpty {
                    BistButton(focusRadius: 6) { withAnimation(BistMotion.slide(reduced)) { showSignals.toggle() } } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).rotationEffect(.degrees(showSignals ? 90 : 0))
                            Text("Based on \(brief.signals.count) thing\(brief.signals.count == 1 ? "" : "s")").font(BistType.small)
                        }.foregroundColor(muted).frame(height: 22).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityValue(showSignals ? "Expanded" : "Collapsed")
                    if showSignals {
                        VStack(alignment: .leading, spacing: 9) {
                            ForEach(brief.signals, id: \.self) { signal in
                                HStack(alignment: .top, spacing: 9) {
                                    Image(systemName: signal.source.symbol).font(.system(size: 10, weight: .medium)).foregroundColor(muted).frame(width: 15, height: 15)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(signal.title).font(BistType.label)
                                        if !signal.detail.isEmpty { Text(signal.detail).font(BistType.small).foregroundColor(muted).fixedSize(horizontal: false, vertical: true) }
                                    }
                                }.accessibilityElement(children: .combine)
                            }
                        }.transition(.opacity)
                    }
                }
            } else {
                Text(briefPlaceholder(busy: busy)).font(BistType.body).foregroundColor(muted).fixedSize(horizontal: false, vertical: true)
                if !busy {
                    if projects.settings.onboarded { KitAction("Write a brief", symbol: "sparkles") { Task { await projects.refreshBrief(label.id) } } }
                    else { KitAction("Set up", action: actions.learn) }
                }
            }
            if let error = projects.briefErrors[label.id] {
                Text(error).font(BistType.small).foregroundColor(danger).fixedSize(horizontal: false, vertical: true)
            }
        }.kitCard()
    }
    private func briefPlaceholder(busy: Bool) -> String {
        if busy { return "\(projects.settings.engine.title) is reading the sources you turned on." }
        return projects.settings.onboarded ? "No brief yet. It covers status, the next step, and where that came from."
            : "Connect Claude or ChatGPT to get a short status, the next step, and the evidence behind both."
    }
    private func hasTask(_ title: String) -> Bool { store.tasks.contains { !$0.completed && $0.title.caseInsensitiveCompare(title) == .orderedSame } }
    private func add(_ title: String) { _ = store.addTask(title: String(title.prefix(240)), labelIDs: [label.id]) }

    // MARK: Tasks

    private var suggestions: [String] {
        (profile.brief?.suggestedTasks ?? []).filter { !hasTask($0) && !dismissed.contains($0) }
    }
    private var nextSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                KitHeading(title: "Next up", count: open.count)
                Spacer()
                KitIconButton(symbol: "plus", label: "Add task to \(label.name)", size: 11, action: actions.addTask)
            }
            ForEach(open.prefix(4)) { task in
                NextTaskRow(task: task, tint: tint, toggle: { _ = store.setUserCompletion(id: task.id, completed: true) }, open: { actions.openTask(task.id) })
                    .transition(.opacity.combined(with: .move(edge: .leading)))
            }
            if open.isEmpty && suggestions.isEmpty {
                Text("Nothing open. Add the next step, or enjoy it.").font(BistType.body).foregroundColor(muted).padding(.vertical, 6)
            }
            ForEach(suggestions, id: \.self) { title in
                SuggestionRow(title: title, tint: tint, add: { add(title) }, dismiss: { dismissed.insert(title) })
            }
            if open.count > 4 {
                BistButton("All \(open.count) tasks") { actions.openTab(0) }
                    .buttonStyle(.plain).font(BistType.small).foregroundColor(accent).padding(.leading, 8).frame(height: 26)
            }
        }.animation(BistMotion.slide(reduced), value: open.map(\.id)).animation(BistMotion.slide(reduced), value: suggestions)
    }

    // MARK: Milestones

    private var milestoneSuggestions: [String] {
        (profile.brief?.suggestedMilestones ?? []).filter { text in
            !dismissed.contains("m:" + text) && !profile.milestones.contains { $0.title.caseInsensitiveCompare(text) == .orderedSame }
        }
    }
    private var milestoneSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            KitHeading(title: "Milestones", count: profile.milestones.isEmpty ? nil : profile.milestones.count).frame(height: 28)
            ForEach(profile.milestones) { item in
                MilestoneRow(item: item, tint: tint,
                             toggle: { edit { list in if let i = list.firstIndex(where: { $0.id == item.id }) { list[i].done.toggle() } } },
                             rename: { text in edit { list in if let i = list.firstIndex(where: { $0.id == item.id }) { list[i].title = text } } },
                             delete: { edit { $0.removeAll { $0.id == item.id } } })
            }
            ForEach(milestoneSuggestions, id: \.self) { title in
                SuggestionRow(title: title, tint: tint, add: { edit { $0.append(ProjectMilestone(title: title)) } }, dismiss: { dismissed.insert("m:" + title) })
            }
            HStack(spacing: 10) {
                Image(systemName: "plus").font(.system(size: 10, weight: .semibold)).foregroundColor(muted).frame(width: 18)
                TextField(profile.milestones.isEmpty ? "Add a milestone to measure progress" : "Add a milestone", text: $milestone)
                    .textFieldStyle(.plain).font(BistType.body).bistTextEntry(focused: $milestoneFocused).onSubmit(addMilestone)
                    .accessibilityLabel("New milestone")
            }.padding(.horizontal, 8).frame(height: 32)
        }.animation(BistMotion.slide(reduced), value: profile.milestones)
    }
    private func addMilestone() {
        let clean = milestone.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        edit { $0.append(ProjectMilestone(title: String(clean.prefix(160)))) }
        milestone = ""
        DispatchQueue.main.async { milestoneFocused = true }
    }
    private func edit(_ change: (inout [ProjectMilestone]) -> Void) { projects.update(label.id) { change(&$0.milestones) } }

    // MARK: Sessions and note

    private var sessionSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                KitHeading(title: "Sessions", count: sessions.count)
                Spacer()
                if sessions.count > 3 {
                    BistButton("See all") { actions.openTab(1) }.buttonStyle(.plain).font(BistType.small).foregroundColor(accent).frame(height: 28)
                }
            }.frame(height: 28)
            ForEach(sessions.prefix(3)) { session in ProjectSessionRow(session: session, projects: projects) { actions.openSession(session) } }
        }
    }
    private var noteSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            KitHeading(title: "Note").frame(height: 28)
            NotePreview(text: profile.note) { actions.openTab(2) }
        }
    }
}

/// Plain storage, so following the scroll redraws nothing.
private final class ReadingPosition {
    var tops: [ProjectPage.Section: CGFloat] = [:]
    var height: CGFloat = 0
    var jumping = false
    var jump = 0
}

private struct SectionAnchor: ViewModifier {
    let section: ProjectPage.Section
    func body(content: Content) -> some View {
        content.background(GeometryReader { proxy in
            Color.clear.preference(key: SectionTops.self, value: [section: proxy.frame(in: .named("projectScroll")).minY])
        })
        // The place a jump lands, far enough above to clear the pinned bar.
        .background { Color.clear.id(section).padding(.top, -52) }
    }
}

private struct NotePreview: View {
    let text: String
    let open: () -> Void
    @State private var hovered = false
    var body: some View {
        BistButton(focusRadius: 13, action: open) {
            Text(text.isEmpty ? "Write down what you’d want to remember about this." : text)
                .font(BistType.body).lineSpacing(3).foregroundColor(text.isEmpty ? muted : ink.opacity(0.9)).lineLimit(5)
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).kitCard(hovered: hovered)
        }.buttonStyle(KitPress(scale: 0.99)).onHover { hovered = $0 }.accessibilityLabel("Open project note")
    }
}

private struct NextTaskRow: View {
    let task: TaskItem
    let tint: Color
    let toggle: () -> Void
    let open: () -> Void
    @State private var hovered = false
    @State private var checkHovered = false
    var body: some View {
        HStack(spacing: 10) {
            BistButton(focusRadius: 7, action: toggle) {
                KitCheck(done: task.completed, tint: tint, size: 17, hovered: checkHovered).frame(width: 18, height: 32).contentShape(Rectangle())
            }.buttonStyle(KitPress()).onHover { checkHovered = $0 }.accessibilityLabel("Mark done: \(task.title)")
            BistButton(focusRadius: 7, action: open) {
                HStack {
                    Text(task.title).font(BistType.body).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundColor(muted).opacity(hovered ? 1 : 0)
                }.frame(height: 32).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Details for \(task.title)")
        }.padding(.horizontal, 8).background(ink.opacity(hovered ? 0.045 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .onHover { hovered = $0 }
    }
}

/// Suggested by an engine, added only by a click.
private struct SuggestionRow: View {
    let title: String
    let tint: Color
    let add: () -> Void
    let dismiss: () -> Void
    @State private var hovered = false
    var body: some View {
        HStack(spacing: 10) {
            BistButton(focusRadius: 7, action: add) {
                HStack(spacing: 10) {
                    Image(systemName: "plus").font(.system(size: 9, weight: .bold)).foregroundColor(tint).frame(width: 17, height: 17)
                        .overlay(RoundedRectangle(cornerRadius: 5.5, style: .continuous).strokeBorder(tint.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [2.5, 2])))
                    Text(title).font(BistType.body).foregroundColor(hovered ? ink : muted).lineLimit(1)
                    Spacer(minLength: 0)
                }.frame(height: 32).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Add suggestion: \(title)")
            KitIconButton(symbol: "xmark", label: "Dismiss suggestion", size: 9, action: dismiss).opacity(hovered ? 1 : 0)
        }.padding(.leading, 8).padding(.trailing, 2)
            .background(ink.opacity(hovered ? 0.045 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .onHover { hovered = $0 }.help("Suggested. Click to add.")
    }
}

private struct MilestoneRow: View {
    let item: ProjectMilestone
    let tint: Color
    let toggle: () -> Void
    let rename: (String) -> Void
    let delete: () -> Void
    @State private var text = ""
    @State private var hovered = false
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 10) {
            BistButton(focusRadius: 9, action: toggle) {
                Image(systemName: item.done ? "flag.fill" : "flag").font(.system(size: 12, weight: .medium)).foregroundColor(item.done ? tint : muted)
                    .contentTransition(.symbolEffect(.replace)).frame(width: 18, height: 32).contentShape(Rectangle())
            }.buttonStyle(KitPress()).accessibilityLabel("\(item.done ? "Reopen" : "Reach") milestone \(item.title)")
            TextField("Milestone", text: $text).textFieldStyle(.plain).font(BistType.body).foregroundColor(item.done ? muted : ink)
                .strikethrough(item.done, color: muted.opacity(0.6)).bistTextEntry(focused: $focused)
                .onSubmit { focused = false }.onChange(of: focused) { if !focused { commit() } }.accessibilityLabel("Milestone name")
            KitIconButton(symbol: "xmark", label: "Delete milestone", size: 9, action: delete).opacity(hovered ? 1 : 0)
        }.padding(.leading, 8).padding(.trailing, 2)
            .background(ink.opacity(hovered ? 0.045 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .onHover { hovered = $0 }
            .onAppear { text = item.title }.onChange(of: item.title) { if !focused { text = item.title } }
    }
    private func commit() {
        let clean = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
        if clean.isEmpty { text = item.title } else if clean != item.title { rename(clean) }
    }
}

/// The project's own note, saved as you type.
struct ProjectNotePane: View {
    let label: TaskLabel
    @ObservedObject var projects: ProjectStore
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            NoteEditor(text: Binding(get: { projects.profile(label.id).note },
                                     set: { text in projects.update(label.id, debounce: true) { $0.note = text } }))
                .foregroundColor(ink).bistInteractionRegion(.text).accessibilityLabel("Note for \(label.name)")
            if let error = projects.error { Text(error).font(BistType.small).foregroundColor(danger) }
            else { Text(projects.settings.shareNotes ? "Saved on this Mac. Briefs can read it" : "Saved on this Mac with \(label.name)").font(BistType.small).foregroundColor(muted) }
        }.padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 16)
            .onDisappear { projects.flush() }
    }
}

extension ContextSourceKind {
    var title: String {
        switch self {
        case .tasks: return "Tasks in bist"
        case .sessions: return "Agent sessions"
        case .claudeMemory: return "Claude Code memory"
        case .codexMemory: return "ChatGPT and Codex memory"
        case .claudeMem: return "claude-mem summaries"
        case .email: return "Gmail"
        case .messages: return "Messages"
        case .personal: return "About me"
        }
    }
    var symbol: String {
        switch self {
        case .tasks: return "checklist"
        case .sessions: return "terminal"
        case .claudeMemory, .codexMemory: return "brain"
        case .claudeMem: return "clock.arrow.circlepath"
        case .email: return "envelope"
        case .messages: return "message"
        case .personal: return "person.text.rectangle"
        }
    }
}
