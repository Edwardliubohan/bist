import AppKit
import SwiftUI

/// Every project, on every screen. Choosing one scopes the whole panel.
struct ProjectRail: View {
    @ObservedObject var store: AppStore
    @ObservedObject var projects: ProjectStore
    @ObservedObject var state: PanelState
    let compact: Bool
    @Namespace private var selection
    @State private var lifted: Lift?
    @GestureState private var dragging = false
    @Environment(\.bistReduced) private var reduced

    /// The project being carried, and how far from its own place.
    private struct Lift { let id: UUID; var offset: CGFloat }
    private static let spacing: CGFloat = 2
    private static let step = RailMetrics.rowHeight + spacing

    static let wideWidth: CGFloat = 172
    static let compactWidth: CGFloat = 50
    static func isCompact(panelWidth: CGFloat) -> Bool { panelWidth < 560 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 48).contentShape(Rectangle())
                .bistInteractionRegion(.drag).accessibilityHidden(true)
            row(id: nil, name: "Everything", count: projects.overall.open, waiting: projects.overall.waiting) {
                ZStack {
                    Circle().fill(ink.opacity(0.08))
                    Image(systemName: "square.grid.2x2.fill").font(.system(size: 9)).foregroundColor(ink.opacity(0.75))
                }.frame(width: 24, height: 24)
            }.padding(.bottom, compact ? 8 : 12)
            if !compact {
                Text("Projects").font(.system(size: 11, weight: .semibold)).foregroundColor(muted)
                    .padding(.leading, 16).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
            }
            ScrollView {
                VStack(spacing: Self.spacing) {
                    ForEach(projects.projects) { label in
                        let stats = projects.stats[label.id] ?? ProjectStats()
                        row(id: label.id, name: label.name, count: stats.open, waiting: stats.waiting) {
                            ProjectGlyph(symbol: projects.symbol(label), tint: label.color.tint, size: 24, progress: stats.progress)
                        }
                        .modifier(LiftedRow(lifted: lifted?.id == label.id, reduced: reduced))
                        .offset(y: shift(label.id))
                        .animation(lifted?.id == label.id ? nil : BistMotion.slide(reduced), value: landing)
                        .zIndex(lifted?.id == label.id ? 1 : 0)
                        .highPriorityGesture(reorder(label.id))
                        .contextMenu {
                            Button("Move up") { move(label.id, by: -1) }.disabled(label.id == projects.projects.first?.id)
                            Button("Move down") { move(label.id, by: 1) }.disabled(label.id == projects.projects.last?.id)
                            Divider()
                            Button("Edit project…") { state.projectForm = .edit(label.id) }
                            Button("Refresh brief") { Task { await projects.refreshBrief(label.id) } }
                                .disabled(!projects.settings.onboarded)
                            Divider()
                            Button("Archive project") { withAnimation(BistMotion.slide(reduced)) { projects.setArchived(label.id, true) } }
                        }
                        .accessibilityAction(named: "Move up") { move(label.id, by: -1) }
                        .accessibilityAction(named: "Move down") { move(label.id, by: 1) }
                    }
                    newProject
                }.padding(.bottom, 8).background(OverlayScrollStyle())
                    .coordinateSpace(name: "rail")
            }
            // A cancelled drag never reaches onEnded. Put the row back.
            .onChange(of: dragging) { _, active in
                if !active, lifted != nil { withAnimation(BistMotion.slide(reduced)) { lifted = nil } }
            }
            footer
        }
        .frame(width: compact ? Self.compactWidth : Self.wideWidth)
        .frame(maxHeight: .infinity)
        .background(ink.opacity(0.032))
        .overlay(alignment: .trailing) { Rectangle().fill(ink.opacity(0.08)).frame(width: 0.75).allowsHitTesting(false) }
        .animation(BistMotion.slide(reduced), value: state.selectedProject)
        .accessibilityElement(children: .contain).accessibilityLabel("Projects")
    }

    private func row<Glyph: View>(id: UUID?, name: String, count: Int, waiting: Int, @ViewBuilder glyph: () -> Glyph) -> some View {
        RailRow(name: name, count: count, waiting: waiting, selected: state.selectedProject == id, compact: compact,
                space: selection, glyph: glyph(),
                select: { state.selectProject(id) },
                drop: { taskID in projects.setTask(taskID, project: id) })
    }

    /// Where the carried project would land if it were let go now.
    private var landing: Int? {
        guard let lifted, let from = projects.projects.firstIndex(where: { $0.id == lifted.id }) else { return nil }
        return min(projects.projects.count - 1, max(0, from + Int((lifted.offset / Self.step).rounded())))
    }
    /// The carried row follows the pointer and the ones it passes step aside.
    private func shift(_ id: UUID) -> CGFloat {
        guard let lifted, let landing, let from = projects.projects.firstIndex(where: { $0.id == lifted.id }),
              let index = projects.projects.firstIndex(where: { $0.id == id }) else { return 0 }
        if index == from {
            return min(CGFloat(projects.projects.count - 1 - from) * Self.step, max(-CGFloat(from) * Self.step, lifted.offset))
        }
        if index > from && index <= landing { return -Self.step }
        if index < from && index >= landing { return Self.step }
        return 0
    }
    private func reorder(_ id: UUID) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named("rail"))
            .updating($dragging) { _, active, _ in active = true }
            .onChanged { value in lifted = Lift(id: id, offset: value.translation.height) }
            .onEnded { value in
                lifted = Lift(id: id, offset: value.translation.height)
                let target = landing
                withAnimation(BistMotion.slide(reduced)) {
                    if let target { move(id, toActive: target) }
                    lifted = nil
                }
            }
    }
    /// Archived projects keep their hidden places in the full order.
    private func move(_ id: UUID, toActive target: Int) {
        let shown = projects.projects
        guard shown.indices.contains(target), let index = store.labels.firstIndex(where: { $0.id == shown[target].id }) else { return }
        _ = store.moveLabel(id: id, to: index)
    }
    private func move(_ id: UUID, by step: Int) {
        guard let index = projects.projects.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(BistMotion.slide(reduced)) { move(id, toActive: index + step) }
    }

    private var newProject: some View {
        BistButton(focusRadius: 9) { state.projectForm = .new } label: {
            HStack(spacing: 9) {
                Image(systemName: "plus").font(.system(size: 10, weight: .semibold)).frame(width: 24, height: 24)
                if !compact { Text("New project").font(.system(size: 12, weight: .medium)); Spacer(minLength: 0) }
            }.foregroundColor(muted).padding(.horizontal, compact ? 5 : 8).frame(height: 34)
                .frame(maxWidth: .infinity, alignment: compact ? .center : .leading).contentShape(Rectangle())
        }.buttonStyle(KitPress()).padding(.horizontal, compact ? 6 : 8).accessibilityLabel("New project").help("New project")
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            if projects.learning || projects.filingNow || !projects.briefing.isEmpty {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.mini).frame(width: 24)
                    if !compact {
                        Text(projects.learning ? "Learning…" : projects.filingNow ? "Sorting…" : "Catching up…")
                            .font(BistType.small).foregroundColor(muted)
                    }
                }.padding(.horizontal, compact ? 13 : 16).frame(height: 22).transition(.opacity)
                    .accessibilityLabel("\(projects.settings.engine.title) is working")
            }
            HStack(spacing: 0) {
                KitIconButton(symbol: "gearshape", label: "Settings", size: 13, active: state.showSettings) { state.toggleSettings() }
                if !compact { Spacer() }
            }.padding(.horizontal, compact ? 11 : 14)
        }.padding(.bottom, 10)
    }
}

private enum RailMetrics { static let rowHeight: CGFloat = 36 }

private struct LiftedRow: ViewModifier {
    let lifted: Bool
    let reduced: Bool
    func body(content: Content) -> some View {
        content
            .background {
                if lifted {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(ivory)
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(surfaceHighlight.opacity(0.9)))
                        .shadow(color: .black.opacity(0.18), radius: 7, y: 3).padding(.horizontal, 8)
                }
            }
            .scaleEffect(lifted && !reduced ? 1.03 : 1)
            .animation(BistMotion.quick(reduced), value: lifted)
    }
}

private struct RailRow<Glyph: View>: View {
    let name: String
    let count: Int
    /// Agent sessions here that stopped to ask something.
    let waiting: Int
    let selected: Bool
    let compact: Bool
    let space: Namespace.ID
    let glyph: Glyph
    let select: () -> Void
    let drop: (UUID) -> Bool
    @State private var hovered = false
    @State private var targeted = false
    @Environment(\.bistReduced) private var reduced

    var body: some View {
        BistButton(focusRadius: 9, action: select) {
            HStack(spacing: 9) {
                glyph.overlay(alignment: .topTrailing) {
                    if waiting > 0 {
                        Circle().fill(accent).frame(width: 7, height: 7)
                            .overlay(Circle().strokeBorder(ivory, lineWidth: 1.25)).offset(x: 2, y: -1)
                    }
                }.scaleEffect(reduced ? 1 : targeted ? 1.15 : hovered && !selected ? 1.08 : 1)
                if !compact {
                    Text(name).font(.system(size: 13, weight: selected ? .semibold : .medium)).lineLimit(1)
                        .foregroundColor(selected || hovered ? ink : ink.opacity(0.78))
                    Spacer(minLength: 0)
                    if count > 0 {
                        Text("\(count)").font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundColor(muted)
                            .contentTransition(.numericText())
                    }
                }
            }
            .padding(.horizontal, compact ? 5 : 8).frame(height: RailMetrics.rowHeight)
            .frame(maxWidth: .infinity, alignment: compact ? .center : .leading)
            .background {
                if targeted {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(accent.opacity(0.16))
                } else if selected {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(surfaceHighlight.opacity(0.9))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(ink.opacity(0.07), lineWidth: 0.75))
                        .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
                        .matchedGeometryEffect(id: "rail", in: space)
                } else if hovered {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(ink.opacity(0.05))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(KitPress(scale: 0.98)).padding(.horizontal, compact ? 6 : 8)
        .onHover { hovered = $0 }
        .animation(BistMotion.quick(reduced), value: hovered)
        .animation(BistMotion.quick(reduced), value: targeted)
        .onDrop(of: [.text], isTargeted: $targeted) { providers in
            guard let provider = providers.first else { return false }
            provider.loadObject(ofClass: NSString.self) { object, _ in
                guard let text = object as? String, text.hasPrefix("bist-task:"),
                      let id = UUID(uuidString: String(text.dropFirst("bist-task:".count))) else { return }
                Task { @MainActor in _ = drop(id) }
            }
            return true
        }
        .help([compact ? name : nil, waitingText].compactMap { $0 }.joined(separator: ". "))
        .accessibilityLabel("\(name), \(count) open\(waitingText.map { ", " + $0 } ?? "")")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
    private var waitingText: String? {
        waiting == 0 ? nil : waiting == 1 ? "1 session is waiting for your reply" : "\(waiting) sessions are waiting for your reply"
    }
}
