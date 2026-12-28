import AppKit
import SwiftUI

/// Create or edit a project. Name and color are the synced tag; the rest stays here.
struct ProjectForm: View {
    let mode: ProjectFormMode
    @ObservedObject var store: AppStore
    @ObservedObject var projects: ProjectStore
    let close: () -> Void
    let created: (UUID) -> Void
    @State private var name = ""
    @State private var goal = ""
    @State private var aliases = ""
    @State private var folders: [String] = []
    @State private var color: TaskLabelColor = .blue
    @State private var symbol = "circle.hexagongrid"
    @State private var confirmingDelete = false
    @State private var loaded = false
    @State private var failure: String?
    @FocusState private var nameFocused: Bool

    static let symbols = ["circle.hexagongrid", "briefcase.fill", "graduationcap.fill", "house.fill", "heart.fill", "dollarsign",
                          "hammer.fill", "book.fill", "airplane", "figure.run", "paintbrush.fill", "flask.fill",
                          "chevron.left.forwardslash.chevron.right", "person.2.fill", "doc.text.fill", "globe", "shippingbox.fill", "music.note",
                          "cart.fill", "car.fill", "camera.fill", "leaf.fill", "gamecontroller.fill", "star.fill"]

    private var editing: UUID? { if case .edit(let id) = mode { return id }; return nil }
    private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                PanelNavigationButton(title: "Back", symbol: "chevron.left", action: close)
                Spacer()
                KitAction(editing == nil ? "Create project" : "Save", prominent: true, action: save).disabled(clean.isEmpty)
            }.padding(.bottom, 16)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 14) {
                        ProjectGlyph(symbol: ProjectProfile.symbol(symbol, for: name), tint: color.tint, size: 52)
                        VStack(alignment: .leading, spacing: 4) {
                            TextField("Project name", text: $name).textFieldStyle(.plain).font(BistType.display)
                                .bistTextEntry(focused: $nameFocused).onSubmit(save).accessibilityLabel("Project name")
                            TextField("What does done look like?", text: $goal, axis: .vertical).textFieldStyle(.plain).font(BistType.body)
                                .lineLimit(1...3).bistTextEntry().accessibilityLabel("Goal")
                        }
                    }
                    if let failure { Text(failure).font(BistType.small).foregroundColor(danger) }
                    VStack(alignment: .leading, spacing: 8) {
                        KitHeading(title: "Color")
                        HStack(spacing: 6) {
                            ForEach(TaskLabelColor.allCases) { candidate in
                                BistButton(focusRadius: 15) { color = candidate } label: {
                                    Circle().fill(candidate.tint).frame(width: 20, height: 20)
                                        .overlay(Circle().strokeBorder(candidate.tint, lineWidth: 1.5).padding(-4).opacity(color == candidate ? 1 : 0))
                                        .frame(width: 32, height: 32).contentShape(Circle())
                                }.buttonStyle(KitPress()).accessibilityLabel("\(candidate.rawValue.capitalized)").accessibilityAddTraits(color == candidate ? .isSelected : [])
                            }
                        }.padding(.leading, -5)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        KitHeading(title: "Symbol")
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 36), spacing: 6)], alignment: .leading, spacing: 6) {
                            ForEach(symbolChoices, id: \.self) { candidate in
                                BistButton(focusRadius: 9) { symbol = candidate } label: {
                                    ProjectSymbol(symbol: ProjectProfile.symbol(candidate, for: name), size: 14, weight: .medium).frame(width: 36, height: 34)
                                        .foregroundColor(symbol == candidate ? color.tint : muted)
                                        .background(symbol == candidate ? color.tint.opacity(0.14) : ink.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                }.buttonStyle(KitPress()).accessibilityLabel(candidate == ProjectProfile.automaticSymbol ? "Automatic" : candidate).accessibilityAddTraits(symbol == candidate ? .isSelected : [])
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        KitHeading(title: "Sorting")
                        TextField("Also called, for example sublet, apartment", text: $aliases).textFieldStyle(.plain).font(BistType.body).bistTextEntry()
                            .padding(.horizontal, 11).frame(height: 34).background(ink.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
                            .accessibilityLabel("Other words for this project, separated by commas")
                        ForEach(folders, id: \.self) { folder in
                            HStack(spacing: 8) {
                                Image(systemName: "folder.fill").font(.system(size: 11)).foregroundColor(color.tint)
                                Text((folder as NSString).abbreviatingWithTildeInPath).font(BistType.body).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 0)
                                KitIconButton(symbol: "xmark", label: "Remove folder", size: 9) { folders.removeAll { $0 == folder } }
                            }.padding(.leading, 11).padding(.trailing, 3)
                        }
                        KitAction("Add folder", symbol: "folder.badge.plus", action: chooseFolder)
                        Text("Tasks that use these words, and agent sessions in these folders, are filed here on their own.")
                            .font(BistType.small).foregroundColor(muted).fixedSize(horizontal: false, vertical: true)
                    }
                    if let editing {
                        HStack(spacing: 8) {
                            if confirmingDelete {
                                Text("Tasks stay, without a project.").font(BistType.small).foregroundColor(muted)
                                Spacer()
                                KitAction("Keep") { confirmingDelete = false }
                                KitAction("Delete project", symbol: "trash") { if store.deleteLabel(id: editing) { close() } }
                            } else {
                                KitAction("Archive project", symbol: "archivebox") { projects.setArchived(editing, true); close() }
                                    .help("Hides it and its tasks. Restore it from Settings.")
                                Spacer()
                                BistButton("Delete project") { confirmingDelete = true }
                                    .buttonStyle(.plain).font(BistType.label).foregroundColor(danger).frame(height: 30)
                            }
                        }
                    }
                }.padding(.bottom, 20).background(OverlayScrollStyle())
            }
        }.padding(.horizontal, 20).onAppear(perform: load)
    }

    private var symbolChoices: [String] { Self.symbols.contains(symbol) ? Self.symbols : [symbol] + Self.symbols }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let editing, let label = store.labels.first(where: { $0.id == editing }) {
            let profile = projects.profile(editing)
            name = label.name; color = label.color; symbol = profile.symbol; goal = profile.goal
            aliases = profile.aliases.joined(separator: ", "); folders = profile.folders
        } else {
            color = projects.nextColor
            DispatchQueue.main.async { nameFocused = true }
        }
    }
    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.allowsMultipleSelection = true
        panel.prompt = "Add folder"
        // The bist panel floats, so its open panel has to float above it.
        panel.level = .modalPanel
        guard panel.runModal() == .OK else { return }
        for path in panel.urls.map(\.path) where !folders.contains(path) { folders.append(path) }
    }
    private func save() {
        guard !clean.isEmpty else { return }
        var seen = Set<String>()
        let words = aliases.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        let id: UUID
        if let editing {
            guard store.updateLabel(id: editing, name: clean, color: color) else { failure = store.storeError; return }
            id = editing
        } else {
            guard let new = projects.create(name: clean, color: color, symbol: symbol, goal: goal) else { failure = store.storeError; return }
            id = new
        }
        projects.update(id) {
            $0.symbol = symbol; $0.goal = goal.trimmingCharacters(in: .whitespacesAndNewlines)
            $0.aliases = words; $0.folders = folders
        }
        if editing == nil { created(id) } else { close() }
    }
}

/// Which model reads, and exactly what it may read.
struct ConnectionSettings: View {
    @ObservedObject var projects: ProjectStore
    @State private var availability: [ContextSourceKind: ContextAvailability] = [:]
    @State private var about = ""
    private static let sources: [ContextSourceKind] = [.sessions, .claudeMemory, .codexMemory, .claudeMem, .email, .messages, .weChat]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            KitSegmented(items: ProjectEngineKind.allCases.map { .init(id: $0, title: $0.title) }, selection: projects.settings.engine) { kind in
                projects.updateSettings { $0.engine = kind }
            }.accessibilityLabel("Model")
            Text(projects.intelligence.isInstalled(projects.settings.engine)
                 ? "Uses the \(projects.settings.engine == .claude ? "Claude Code" : "Codex") sign-in already on this Mac."
                 : "\(projects.settings.engine == .claude ? "Claude Code" : "Codex") isn’t installed on this Mac.")
                .font(BistType.small).foregroundColor(projects.intelligence.isInstalled(projects.settings.engine) ? muted : danger)
            Text("\(projects.settings.engine.title) always gets task titles, short task notes, project goals and folder names, because that’s how it files things. The switches add more.")
                .font(BistType.small).foregroundColor(muted).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Self.sources) { source in
                    sourceRow(source)
                }
                KitSwitch(title: "Project notes", detail: "Briefs read that project’s note",
                          isOn: Binding(get: { projects.settings.shareNotes }, set: { on in projects.updateSettings { $0.shareNotes = on } }))
            }
            PersonalitySection(projects: projects)
            VStack(alignment: .leading, spacing: 6) {
                Text("About me").font(BistType.body)
                TextEditor(text: $about).font(BistType.body).scrollContentBackground(.hidden).bistTextEntry()
                    .frame(height: 76).padding(8).background(ink.opacity(0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .accessibilityLabel("About me")
                Text("Memories kept on claude.ai and chatgpt.com can’t be read by other apps. Ask either one “what do you remember about me?” and paste the answer here.")
                    .font(BistType.small).foregroundColor(muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { about = projects.settings.aboutMe }
        .onChange(of: about) { projects.updateSettings { $0.aboutMe = String(about.prefix(12_000)) } }
        .task {
            for source in Self.sources { availability[source] = await projects.intelligence.availability(source) }
        }
    }

    @ViewBuilder private func sourceRow(_ source: ContextSourceKind) -> some View {
        let state = availability[source]
        let blocked: Bool = {
            if source == .email, projects.settings.engine != .claude { return true }
            if case .unavailable = state { return true }
            return false
        }()
        KitSwitch(title: source.title, detail: detail(source, state),
                  isOn: Binding(get: { projects.settings.sources.contains(source) && !blocked }, set: { on in
                      projects.updateSettings { if on { $0.sources.insert(source) } else { $0.sources.remove(source) } }
                  })).disabled(blocked)
        if case .needsPermission = state, projects.settings.sources.contains(source) {
            KitAction("Open Full Disk Access", symbol: "lock.open") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") { NSWorkspace.shared.open(url) }
            }.padding(.bottom, 6)
        }
    }
    private func detail(_ source: ContextSourceKind, _ state: ContextAvailability?) -> String {
        if source == .email, projects.settings.engine != .claude { return "Available with Claude" }
        switch state {
        case .ready(let text): return source == .messages ? "\(text). Needs Full Disk Access, already granted" : text
        case .needsPermission(let text), .unavailable(let text): return text
        case nil: return "Checking…"
        }
    }
}

/// A portrait written from everything the person has sent. Runs only when asked.
private struct PersonalitySection: View {
    @ObservedObject var projects: ProjectStore
    @State private var access: MessageHistory?
    @State private var text = ""
    @State private var showsSteps = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Your personality").font(BistType.body)
            Text("Reads every message you’ve sent in Messages and WeChat, up to about a million characters, and writes a portrait of you. Your words go to \(projects.settings.engine.title). What other people wrote isn’t part of it.")
                .font(BistType.small).foregroundColor(muted).fixedSize(horizontal: false, vertical: true)
            source("Messages", detail: messagesDetail, ready: access?.messages == .ready)
            source("WeChat", detail: weChatDetail, ready: access?.weChat == .ready)
            if access?.weChat == .missing || access?.weChat == .locked {
                BistButton { showsSteps.toggle() } label: {
                    Text(showsSteps ? "Hide steps" : "How to add WeChat").font(BistType.small).foregroundColor(accent)
                }.buttonStyle(.plain)
                if showsSteps {
                    Text("""
                    1. Connect your iPhone to this Mac with a cable and pick it in Finder.
                    2. Choose “Back up all of the data on your iPhone to this Mac”.
                    3. Leave “Encrypt local backup” off. bist can’t open a locked backup.
                    4. Turn on “Show this iPhone when on Wi-Fi”, so later backups don’t need the cable.
                    5. Press Apply, then Back Up Now, and come back here.

                    WeChat locks its history on the Mac, but the copy in an iPhone backup is readable. New WeChat messages arrive with each new backup. An unlocked backup holds a lot of private data, so only keep one if you’re fine with that on this Mac.
                    """).font(BistType.small).foregroundColor(muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            if access?.messages == .needsPermission || access?.weChat == .needsPermission {
                KitAction("Open Full Disk Access", symbol: "lock.open") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") { NSWorkspace.shared.open(url) }
                }
            }
            if let progress = projects.portraitProgress {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(progress.total == 0 ? "Opening your messages" : progress.done == progress.total ? "Writing your portrait" : "Read \(progress.done) of \(progress.total) parts")
                        .font(BistType.small).foregroundColor(muted)
                    Spacer()
                    KitAction("Cancel") { projects.cancelPortrait() }
                }
            } else {
                KitAction(projects.settings.personality == nil ? "Read my messages" : "Read again", symbol: "person.text.rectangle") { projects.writePortrait() }
                    .disabled(access?.messages != .ready && access?.weChat != .ready)
            }
            if let error = projects.portraitError {
                Text(error).font(BistType.small).foregroundColor(danger).fixedSize(horizontal: false, vertical: true)
            }
            if let portrait = projects.settings.personality {
                TextEditor(text: $text).font(BistType.body).scrollContentBackground(.hidden).bistTextEntry()
                    .frame(height: 220).padding(8).background(ink.opacity(0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .accessibilityLabel("Your personality")
                Text(caption(portrait)).font(BistType.small).foregroundColor(muted).fixedSize(horizontal: false, vertical: true)
                KitSwitch(title: "Keep it up to date", detail: "About once a day, new messages go to \(projects.settings.engine.title) and it revises this",
                          isOn: Binding(get: { projects.settings.keepPersonality }, set: { on in projects.updateSettings { $0.keepPersonality = on } }))
                KitAction("Delete portrait", symbol: "trash") { projects.updateSettings { $0.personality = nil } }
            }
        }
        .onAppear { text = projects.settings.personality?.text ?? "" }
        .onChange(of: projects.settings.personality?.generatedAt) { text = projects.settings.personality?.text ?? "" }
        .onChange(of: text) {
            guard projects.settings.personality != nil else { return }
            projects.updateSettings { $0.personality?.text = String(text.prefix(12_000)) }
        }
        .task { access = await projects.intelligence.history(false) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { access = await projects.intelligence.history(false) }
        }
    }

    private func source(_ title: String, detail: String, ready: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: ready ? "checkmark.circle.fill" : "circle").font(.system(size: 11)).foregroundColor(ready ? accent : muted)
            Text(title).font(BistType.label)
            Text(detail).font(BistType.small).foregroundColor(muted).fixedSize(horizontal: false, vertical: true)
        }.accessibilityElement(children: .combine)
    }
    private var messagesDetail: String {
        switch access?.messages {
        case .ready: return "Ready"
        case .needsPermission: return "Needs Full Disk Access"
        case .missing, .locked: return "No messages on this Mac"
        case nil: return "Checking…"
        }
    }
    private var weChatDetail: String {
        switch access?.weChat {
        case .ready: return "From your iPhone backup, \(access?.weChatBackup?.formatted(date: .abbreviated, time: .omitted) ?? "")"
        case .needsPermission: return "Needs Full Disk Access"
        case .missing: return "Needs an iPhone backup on this Mac"
        case .locked: return "Your iPhone backup is encrypted"
        case nil: return "Checking…"
        }
    }
    private func caption(_ portrait: Personality) -> String {
        let span = [portrait.from, portrait.to].compactMap { $0?.formatted(.dateTime.month().year()) }.joined(separator: " to ")
        return "From \(portrait.messages.formatted()) messages\(portrait.weChat > 0 ? ", WeChat included" : ""), \(span). \(portrait.gaps.isEmpty ? "" : portrait.gaps + ". ")Edit anything that’s wrong. Learning and briefs use this. Reading again starts over and replaces your edits."
    }
}

/// Setup, progress and review are one page, so nothing jumps between windows.
struct LearnProjectsPage: View {
    @ObservedObject var projects: ProjectStore
    let close: () -> Void
    @State private var rejected = Set<UUID>()
    @Environment(\.bistReduced) private var reduced

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                PanelNavigationButton(title: "Back", symbol: "chevron.left", action: close)
                Spacer()
                if let proposals = projects.proposals {
                    let count = proposals.filter { !rejected.contains($0.id) }.count
                    KitAction(proposals.isEmpty ? "Done" : count == 0 ? "Skip these" : "Use \(count)", prominent: true) {
                        projects.accept(proposals.filter { !rejected.contains($0.id) })
                        close()
                    }
                } else if projects.learning {
                    KitAction("Cancel") { projects.cancelLearning() }
                } else {
                    KitAction("Learn my projects", symbol: "sparkles", prominent: true) { rejected = []; projects.learn() }
                        .disabled(!projects.intelligence.isInstalled(projects.settings.engine))
                }
            }.padding(.bottom, 16)
            ScrollView {
                Group {
                    if let proposals = projects.proposals { review(proposals) }
                    else if projects.learning { progress }
                    else { setup }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 24).background(OverlayScrollStyle())
            }
        }.padding(.horizontal, 20)
            .animation(BistMotion.settle(reduced), value: projects.learning)
            .animation(BistMotion.settle(reduced), value: projects.proposals)
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Learn my projects").font(BistType.display)
                Text("Pick who reads and what they may read. Text from the sources you turn on goes to that company through your own account. Nothing in them is changed.")
                    .font(BistType.body).foregroundColor(muted).fixedSize(horizontal: false, vertical: true)
            }
            if let error = projects.learnError {
                Text(error).font(BistType.body).foregroundColor(danger).fixedSize(horizontal: false, vertical: true)
            }
            ConnectionSettings(projects: projects)
        }
    }
    private var progress: some View {
        VStack(spacing: 14) {
            LearningPulse()
            Text("\(projects.settings.engine.title) is reading").font(BistType.title)
            Text("This usually takes a minute or two. You can keep using bist.").font(BistType.body).foregroundColor(muted)
        }.frame(maxWidth: .infinity).padding(.top, 90)
    }
    private func review(_ proposals: [ProjectProposal]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(proposals.isEmpty ? "Nothing new to suggest" : "Here’s what I found").font(BistType.display)
                Text(proposals.isEmpty ? "Your current projects already cover what the sources mention." : "Uncheck anything that isn’t a project. You can rename the rest later.")
                    .font(BistType.body).foregroundColor(muted)
            }
            ForEach(proposals) { proposal in
                let on = !rejected.contains(proposal.id)
                BistButton(focusRadius: 13) { if on { rejected.insert(proposal.id) } else { rejected.remove(proposal.id) } } label: {
                    HStack(alignment: .top, spacing: 12) {
                        ProjectGlyph(symbol: proposal.symbol, tint: proposal.color.tint, size: 36)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 7) {
                                Text(proposal.name).font(BistType.title)
                                if proposal.existingID != nil { Text("Adds detail").font(BistType.small).foregroundColor(muted) }
                            }
                            if !proposal.goal.isEmpty { Text(proposal.goal).font(BistType.body).fixedSize(horizontal: false, vertical: true) }
                            Text(proposal.reason).font(BistType.small).foregroundColor(muted).fixedSize(horizontal: false, vertical: true)
                        }.multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        KitCheck(done: on, tint: proposal.color.tint, size: 19)
                    }.kitCard().opacity(on ? 1 : 0.5).contentShape(Rectangle())
                }.buttonStyle(KitPress(scale: 0.99)).accessibilityLabel("\(proposal.name). \(proposal.goal)").accessibilityValue(on ? "Included" : "Left out")
            }
        }
    }
}

/// Three project colors orbiting slowly. Still when motion is reduced.
private struct LearningPulse: View {
    @Environment(\.bistReduced) private var reduced
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduced)) { context in
            let time = reduced ? 0 : context.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(Array([TaskLabelColor.blue, .green, .amber, .rose].enumerated()), id: \.offset) { index, color in
                    let angle = time * 0.9 + Double(index) * .pi / 2
                    Circle().fill(color.tint).frame(width: 11, height: 11)
                        .offset(x: cos(angle) * 20, y: sin(angle) * 20)
                        .scaleEffect(1 + 0.12 * sin(time * 2 + Double(index)))
                }
            }.frame(width: 60, height: 60)
        }.accessibilityHidden(true)
    }
}
