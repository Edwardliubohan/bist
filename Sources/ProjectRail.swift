import AppKit
import SwiftUI

/// Every project, on every screen. Choosing one scopes the whole panel.
struct ProjectRail: View {
    @ObservedObject var store: AppStore
    @ObservedObject var projects: ProjectStore
    @ObservedObject var state: PanelState
    let compact: Bool
    @Namespace private var selection
    @Environment(\.bistReduced) private var reduced

    static let wideWidth: CGFloat = 172
    static let compactWidth: CGFloat = 50
    static func isCompact(panelWidth: CGFloat) -> Bool { panelWidth < 560 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 48).contentShape(Rectangle())
                .bistInteractionRegion(.drag).accessibilityHidden(true)
            row(id: nil, name: "Everything", count: projects.overall.open, attention: projects.overall.waiting > 0) {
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
                VStack(spacing: 2) {
                    ForEach(store.labels) { label in
                        let stats = projects.stats[label.id] ?? ProjectStats()
                        row(id: label.id, name: label.name, count: stats.open,
                            attention: stats.health == .needsYou || stats.health == .blocked) {
                            ProjectGlyph(symbol: projects.symbol(label), tint: label.color.tint, size: 24, progress: stats.progress)
                        }
                        .contextMenu {
                            Button("Edit project…") { state.projectForm = .edit(label.id) }
                            Button("Refresh brief") { Task { await projects.refreshBrief(label.id) } }
                                .disabled(!projects.settings.onboarded)
                        }
                    }
                    newProject
                }.padding(.bottom, 8).background(OverlayScrollStyle())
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

    private func row<Glyph: View>(id: UUID?, name: String, count: Int, attention: Bool, @ViewBuilder glyph: () -> Glyph) -> some View {
        RailRow(name: name, count: count, attention: attention, selected: state.selectedProject == id, compact: compact,
                space: selection, glyph: glyph(),
                select: { state.selectProject(id) },
                drop: { taskID in projects.setTask(taskID, project: id) },
                tint: projects.label(id)?.color.wash ?? accent)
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

private struct RailRow<Glyph: View>: View {
    let name: String
    let count: Int
    let attention: Bool
    let selected: Bool
    let compact: Bool
    let space: Namespace.ID
    let glyph: Glyph
    let select: () -> Void
    let drop: (UUID) -> Bool
    let tint: Color
    @State private var hovered = false
    @State private var targeted = false
    @Environment(\.bistReduced) private var reduced

    var body: some View {
        BistButton(focusRadius: 9, action: select) {
            HStack(spacing: 9) {
                glyph.overlay(alignment: .topTrailing) {
                    if attention {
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
            .padding(.horizontal, compact ? 5 : 8).frame(height: 36)
            .frame(maxWidth: .infinity, alignment: compact ? .center : .leading)
            .background {
                if targeted {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(accent.opacity(0.16))
                } else if selected {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(surfaceHighlight.opacity(0.85))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.opacity(0.13)))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(tint.opacity(0.18), lineWidth: 0.75))
                        .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
                        .matchedGeometryEffect(id: "rail", in: space)
                } else if hovered {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.opacity(0.10))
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
        .help(compact ? name : "")
        .accessibilityLabel("\(name), \(count) open\(attention ? ", needs you" : "")")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
