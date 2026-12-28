import AppKit
import SwiftUI

/// Three springs, so every surface moves like the same object.
enum BistMotion {
    /// Presses, hovers and checks.
    static func quick(_ reduced: Bool) -> Animation? { reduced ? nil : .spring(response: 0.24, dampingFraction: 0.82) }
    /// Selection sliding between neighbors.
    static func slide(_ reduced: Bool) -> Animation? { reduced ? nil : .spring(response: 0.34, dampingFraction: 0.84) }
    /// Rings filling and pages arriving.
    static func settle(_ reduced: Bool) -> Animation? { reduced ? nil : .spring(response: 0.55, dampingFraction: 0.88) }
}

enum BistType {
    /// Page names. The one place type is allowed to be large.
    static let hero = Font.system(size: 28, weight: .bold)
    static let display = Font.system(size: 22, weight: .semibold)
    static let title = Font.system(size: 15, weight: .semibold)
    static let body = Font.system(size: 13)
    static let label = Font.system(size: 12, weight: .medium)
    static let small = Font.system(size: 11)
}

/// Quiet raised surface. One hairline, no drop shadow, so stacks stay calm.
struct KitCard: ViewModifier {
    var padding: CGFloat = 14
    var hovered = false
    func body(content: Content) -> some View {
        content.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(surfaceHighlight.opacity(hovered ? 0.72 : 0.48), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(ink.opacity(hovered ? 0.13 : 0.075), lineWidth: 0.75))
    }
}
extension View {
    func kitCard(padding: CGFloat = 14, hovered: Bool = false) -> some View { modifier(KitCard(padding: padding, hovered: hovered)) }
}

struct KitHeading: View {
    let title: String
    var count: Int? = nil
    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundColor(ink)
            if let count { Text("\(count)").font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundColor(muted) }
        }.accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}

/// Icon button with a hover plate. The hit area is always 28 points or more.
struct KitIconButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 12
    var tint: Color = muted
    var active = false
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.bistReduced) private var reduced
    var body: some View {
        BistButton(focusRadius: 8, action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .medium)).frame(width: 28, height: 28)
                .foregroundColor(active ? accent : hovered ? ink : tint)
                .background(ink.opacity(active ? 0.08 : hovered ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
        }.buttonStyle(KitPress()).onHover { hovered = $0 }
            .animation(BistMotion.quick(reduced), value: hovered)
            .accessibilityLabel(label).help(label)
    }
}

/// Press feedback without a surface of its own.
struct KitPress: ButtonStyle {
    var scale: CGFloat = 0.94
    @Environment(\.bistReduced) private var reduced
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduced ? scale : 1)
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
            .animation(BistMotion.quick(reduced), value: configuration.isPressed)
    }
}

/// Selection is one object that slides, never two that blink.
struct KitTabs<Value: Hashable>: View {
    struct Item: Identifiable {
        let id: Value
        let title: String
        var count = 0
        var help = ""
    }
    let items: [Item]
    let selection: Value
    var fontSize: CGFloat = 13
    var fill = false
    var spacing: CGFloat = 10
    let select: (Value) -> Void
    @Namespace private var space
    @State private var hovered: Value?
    @Environment(\.bistReduced) private var reduced
    var body: some View {
        HStack(spacing: 2) {
            ForEach(items) { item in
                let current = item.id == selection
                BistButton(focusRadius: 8) { select(item.id) } label: {
                    HStack(spacing: 5) {
                        Text(item.title).font(.system(size: fontSize, weight: current ? .semibold : .medium)).lineLimit(1)
                        if item.count > 0 {
                            Text("\(item.count)").font(.system(size: fontSize - 2, weight: .medium)).monospacedDigit().foregroundColor(muted)
                                .contentTransition(.numericText())
                        }
                    }
                    .foregroundColor(current || hovered == item.id ? ink : muted)
                    .padding(.horizontal, fill ? 6 : spacing).frame(maxWidth: fill ? .infinity : nil).frame(height: 28)
                    .background {
                        if current {
                            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(surfaceHighlight.opacity(0.9))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ink.opacity(0.07), lineWidth: 0.75))
                                .shadow(color: .black.opacity(0.07), radius: 2, y: 1)
                                .matchedGeometryEffect(id: "selection", in: space)
                        }
                    }
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .onHover { hovered = $0 ? item.id : hovered == item.id ? nil : hovered }
                    .accessibilityLabel(item.title)
                    .accessibilityAddTraits(current ? .isSelected : []).help(item.help.isEmpty ? item.title : item.help)
            }
        }
        .animation(BistMotion.slide(reduced), value: selection)
    }
}

/// A tab strip in its own well, for choices inside a page.
struct KitSegmented<Value: Hashable>: View {
    let items: [KitTabs<Value>.Item]
    let selection: Value
    let select: (Value) -> Void
    var body: some View {
        KitTabs(items: items, selection: selection, fontSize: 12, fill: true, select: select)
            .padding(2).background(ink.opacity(0.055), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct KitSwitch: View {
    let title: String
    var detail: String? = nil
    @Binding var isOn: Bool
    @Environment(\.bistReduced) private var reduced
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        BistButton(focusRadius: 9) { isOn.toggle() } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(BistType.body).foregroundColor(ink)
                    if let detail { Text(detail).font(BistType.small).foregroundColor(muted).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 0)
                Capsule().fill(isOn ? accent : ink.opacity(0.16)).frame(width: 34, height: 20)
                    .overlay(alignment: isOn ? .trailing : .leading) {
                        Circle().fill(.white).shadow(color: .black.opacity(0.22), radius: 1.5, y: 0.75).padding(2)
                    }
            }.padding(.vertical, 5).contentShape(Rectangle())
        }.buttonStyle(.plain).opacity(enabled ? 1 : 0.45)
            .animation(BistMotion.quick(reduced), value: isOn)
            .accessibilityLabel(title).accessibilityValue(isOn ? "On" : "Off").accessibilityHint(detail ?? "")
            .accessibilityAddTraits(.isToggle)
    }
}

/// The thumb grows as you take hold of it, and arrow keys move it by 5%.
struct KitSlider: View {
    let label: String
    @Binding var value: Double
    @State private var dragging = false
    @State private var hovered = false
    @FocusState private var focused: Bool
    @EnvironmentObject private var focusContext: BistFocusContext
    @Environment(\.bistReduced) private var reduced
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        GeometryReader { proxy in
            let knob: CGFloat = 16
            let travel = max(1, proxy.size.width - knob)
            ZStack(alignment: .leading) {
                Capsule().fill(ink.opacity(0.10)).frame(height: 5)
                Capsule().fill(accent.opacity(0.9)).frame(width: knob / 2 + travel * value, height: 5)
                Circle().fill(.white).overlay(Circle().strokeBorder(.black.opacity(0.08), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
                    .frame(width: knob, height: knob).scaleEffect(dragging && !reduced ? 1.18 : hovered && !reduced ? 1.06 : 1)
                    .overlay { if focused && focusContext.keyboardNavigation { Circle().strokeBorder(accent, lineWidth: 1.5).padding(-3) } }
                    .offset(x: travel * value)
            }.frame(maxHeight: .infinity).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    dragging = true
                    value = min(1, max(0, (drag.location.x - knob / 2) / travel))
                }.onEnded { _ in dragging = false })
        }.frame(height: 24).opacity(enabled ? 1 : 0.4)
            .focusable(enabled).focused($focused).focusEffectDisabled()
            .onKeyPress(.leftArrow) { step(-0.05) }.onKeyPress(.rightArrow) { step(0.05) }
            .onHover { hovered = $0 }.bistPointingHand()
            .animation(BistMotion.quick(reduced), value: dragging).animation(BistMotion.quick(reduced), value: hovered)
            .accessibilityElement().accessibilityLabel(label).accessibilityValue("\(Int((value * 100).rounded())) percent")
            .accessibilityAdjustableAction { _ = step($0 == .increment ? 0.05 : -0.05) }
    }
    private func step(_ amount: Double) -> KeyPress.Result {
        value = min(1, max(0, value + amount))
        return .handled
    }
}

struct KitTick: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.52))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.38, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return path
    }
}

/// Fills, then draws its tick. The tint is the project's when there is one.
struct KitCheck: View {
    let done: Bool
    var tint: Color = accent
    var size: CGFloat = 16
    var hovered = false
    @Environment(\.bistReduced) private var reduced
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.32, style: .continuous)
                .strokeBorder(hovered || done ? tint : muted.opacity(0.55), lineWidth: 1.2)
            RoundedRectangle(cornerRadius: size * 0.32, style: .continuous).fill(tint)
                .scaleEffect(done ? 1 : 0.3).opacity(done ? 1 : 0)
            KitTick().trim(from: 0, to: done ? 1 : 0)
                .stroke(actionInk, style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
                .padding(size * 0.28)
        }.frame(width: size, height: size)
            .animation(BistMotion.quick(reduced), value: done)
            .animation(BistMotion.quick(reduced), value: hovered)
    }
}

// MARK: Projects

/// An SF Symbol, or one letter for a project nobody picked a symbol for.
struct ProjectSymbol: View {
    let symbol: String
    let size: CGFloat
    var weight: Font.Weight = .semibold
    var body: some View {
        if symbol.hasPrefix("letter.") { Text(symbol.dropFirst(7)).font(.system(size: size * 1.12, weight: .bold, design: .rounded)) }
        else { Image(systemName: symbol).font(.system(size: size, weight: weight)) }
    }
}

struct ProjectGlyph: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 24
    var progress: Double? = nil
    @Environment(\.bistReduced) private var reduced
    var body: some View {
        ZStack {
            Circle().fill(tint.opacity(0.14))
            ProjectSymbol(symbol: symbol, size: size * 0.42).foregroundColor(tint)
            if let progress { ProgressRing(progress: progress, tint: tint, width: max(1.6, size * 0.075)) }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// Arrives from empty the first time it is seen, then follows the number.
struct ProgressRing: View {
    let progress: Double
    let tint: Color
    var width: CGFloat = 2
    @State private var shown = 0.0
    @Environment(\.bistReduced) private var reduced
    var body: some View {
        ZStack {
            Circle().inset(by: width / 2).stroke(tint.opacity(0.18), lineWidth: width)
            Circle().inset(by: width / 2).trim(from: 0, to: max(0, min(1, shown)))
                .stroke(tint, style: StrokeStyle(lineWidth: width, lineCap: .round)).rotationEffect(.degrees(-90))
        }
        .onAppear { withAnimation(BistMotion.settle(reduced)) { shown = progress } }
        .onChange(of: progress) { withAnimation(BistMotion.settle(reduced)) { shown = progress } }
    }
}

/// Completions per day. Bars, because a day with none should read as none.
/// Run the pointer along them to read a day.
struct RhythmBars: View {
    let values: [Int]
    let tint: Color
    var height: CGFloat = 22
    @State private var day: Int?
    @Environment(\.bistReduced) private var reduced
    private let bar: CGFloat = 5, gap: CGFloat = 3
    var body: some View {
        let peak = max(values.max() ?? 0, 3)
        HStack(alignment: .bottom, spacing: 10) {
            HStack(alignment: .bottom, spacing: gap) {
                ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                    Capsule().fill(value == 0 ? ink.opacity(day == index ? 0.35 : 0.13) : tint.opacity(day == nil || day == index ? 1 : 0.45))
                        .frame(width: bar, height: (value == 0 ? 4 : max(7, height * CGFloat(value) / CGFloat(peak))) + (day == index ? 3 : 0))
                }
            }.frame(height: height + 3, alignment: .bottom).contentShape(Rectangle())
                .onContinuousHover { phase in
                    if case .active(let point) = phase { set(min(values.count - 1, max(0, Int(point.x / (bar + gap))))) } else { set(nil) }
                }
            Text(caption).font(BistType.small).monospacedDigit().foregroundColor(muted).lineLimit(1).fixedSize()
        }
        .animation(BistMotion.quick(reduced), value: day)
        .accessibilityElement().accessibilityLabel("\(values.reduce(0, +)) finished in the last 14 days")
    }
    private func set(_ index: Int?) { if day != index { day = index } }
    private var caption: String {
        guard let day, values.indices.contains(day) else { return "\(values.reduce(0, +)) done in 14 days" }
        let ago = values.count - 1 - day
        let name = ago == 0 ? "Today" : ago == 1 ? "Yesterday"
            : (Calendar.current.date(byAdding: .day, value: -ago, to: Date()) ?? Date()).formatted(.dateTime.weekday(.abbreviated).day())
        return "\(name), \(values[day]) done"
    }
}

extension ProjectHealth {
    var title: String {
        switch self {
        case .moving: return "Moving"
        case .needsYou: return "Needs you"
        case .blocked: return "Blocked"
        case .quiet: return "Quiet"
        }
    }
    var tint: Color {
        switch self {
        case .moving: return TaskLabelColor.green.tint
        case .needsYou: return accent
        case .blocked: return BistPalette.color((0.72, 0.16, 0.14), (1, 0.50, 0.46))
        case .quiet: return muted
        }
    }
    var symbol: String {
        switch self {
        case .moving: return "arrow.up.right"
        case .needsYou: return "bell.fill"
        case .blocked: return "exclamationmark"
        case .quiet: return "moon.fill"
        }
    }
}

struct HealthPill: View {
    let health: ProjectHealth
    var compact = false
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: health.symbol).font(.system(size: 8, weight: .bold))
            if !compact { Text(health.title).font(.system(size: 11, weight: .medium)) }
        }.foregroundColor(health.tint).padding(.horizontal, 8).frame(height: 20)
            .background(health.tint.opacity(0.12), in: Capsule())
            .fixedSize().accessibilityElement(children: .ignore).accessibilityLabel("Status: \(health.title)")
    }
}

/// Shown wherever a task or session says which project it belongs to.
struct ProjectChip: View {
    let label: TaskLabel
    let symbol: String
    var extra = 0
    var automatic = false
    var body: some View {
        HStack(spacing: 4) {
            ProjectSymbol(symbol: symbol, size: 8).foregroundColor(label.color.tint)
            Text(label.name).font(.system(size: 10, weight: .medium)).lineLimit(1).foregroundColor(ink.opacity(0.85))
            if extra > 0 { Text("+\(extra)").font(.system(size: 9)).foregroundColor(muted) }
            if automatic { Image(systemName: "sparkle").font(.system(size: 7)).foregroundColor(muted) }
        }.padding(.horizontal, 7).frame(height: 19).background(label.color.tint.opacity(0.12), in: Capsule())
    }
}

// MARK: Choosing

struct KitOption<Value: Hashable>: Identifiable {
    let id: Value
    let title: String
    var symbol: String? = nil
    var tint: Color? = nil
}

/// A labelled property that opens a short searchable list.
struct KitPicker<Value: Hashable, Trigger: View>: View {
    @EnvironmentObject private var focusContext: BistFocusContext
    @State private var presentationID = UUID()
    let title: String
    let selection: Value
    let options: [KitOption<Value>]
    let select: (Value) -> Void
    @ViewBuilder let trigger: (Bool) -> Trigger
    @State private var presented = false
    @State private var hovered = false
    @State private var query = ""
    private var visible: [KitOption<Value>] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? options : options.filter { $0.title.localizedCaseInsensitiveContains(text) }
    }
    var body: some View {
        BistButton(focusRadius: 8) {
            focusContext.setPickerPresented(id: presentationID, presented: true)
            query = ""
            presented = true
        } label: { trigger(hovered || presented) }
            .buttonStyle(KitPress(scale: 0.985)).onHover { hovered = $0 }
            .accessibilityLabel(title).accessibilityValue(options.first { $0.id == selection }?.title ?? "Not set")
            .popover(isPresented: $presented, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    if options.count > 8 {
                        TextField("Find", text: $query).textFieldStyle(.plain).font(BistType.body).bistTextEntry()
                            .padding(.horizontal, 9).frame(height: 28).background(ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
                            .onSubmit { if let first = visible.first { choose(first.id) } }
                            .accessibilityLabel("Find \(title.lowercased())")
                    }
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(visible) { option in KitOptionRow(option: option, selected: option.id == selection) { choose(option.id) } }
                            if visible.isEmpty { Text("No matches").font(BistType.small).foregroundColor(muted).padding(10) }
                        }.background(OverlayScrollStyle())
                    }.frame(height: min(264, CGFloat(max(1, visible.count)) * 31))
                }.padding(7).frame(width: 236).foregroundColor(ink).onExitCommand { presented = false }
            }
            .onChange(of: presented) { focusContext.setPickerPresented(id: presentationID, presented: presented) }
            .onDisappear { focusContext.setPickerPresented(id: presentationID, presented: false) }
    }
    private func choose(_ value: Value) { select(value); presented = false }
}

private struct KitOptionRow<Value: Hashable>: View {
    let option: KitOption<Value>
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false
    var body: some View {
        BistButton(focusRadius: 7, action: action) {
            HStack(spacing: 8) {
                if let symbol = option.symbol {
                    ProjectSymbol(symbol: symbol, size: 11, weight: .medium).foregroundColor(option.tint ?? muted).frame(width: 16)
                }
                Text(option.title).font(BistType.body).lineLimit(1)
                Spacer(minLength: 4)
                if selected { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundColor(accent) }
            }.padding(.horizontal, 8).frame(height: 30).contentShape(Rectangle())
                .background(ink.opacity(hovered ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }.buttonStyle(.plain).onHover { hovered = $0 }.accessibilityValue(selected ? "Selected" : "Not selected")
    }
}

/// One line of a property list. The whole line is the target.
struct KitPropertyLabel: View {
    let title: String
    let value: String
    var symbol: String? = nil
    var tint: Color = muted
    var hovered = false
    var placeholder = false
    var body: some View {
        HStack(spacing: 10) {
            Text(title).font(BistType.label).foregroundColor(muted).frame(width: 68, alignment: .leading)
            if let symbol { ProjectSymbol(symbol: symbol, size: 11).foregroundColor(tint).frame(width: 14) }
            Text(value).font(BistType.body).foregroundColor(placeholder ? muted : ink).lineLimit(1)
            Spacer(minLength: 4)
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold)).foregroundColor(muted).opacity(hovered ? 1 : 0)
        }.padding(.horizontal, 9).frame(height: 32).contentShape(Rectangle())
            .background(ink.opacity(hovered ? 0.05 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// Text button that reads as a button: tinted, with real padding.
struct KitAction: View {
    let title: String
    var symbol: String? = nil
    var prominent = false
    var busy = false
    let action: () -> Void
    init(_ title: String, symbol: String? = nil, prominent: Bool = false, busy: Bool = false, action: @escaping () -> Void) {
        self.title = title; self.symbol = symbol; self.prominent = prominent; self.busy = busy; self.action = action
    }
    @State private var hovered = false
    var body: some View {
        BistButton(focusRadius: 9, action: action) {
            HStack(spacing: 6) {
                if busy { ProgressView().controlSize(.mini) }
                else if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)) }
                Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            }.foregroundColor(prominent ? actionInk : ink).padding(.horizontal, 12).frame(height: 30)
                .background(prominent ? accent.opacity(hovered ? 0.9 : 1) : ink.opacity(hovered ? 0.10 : 0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .contentShape(Rectangle())
        }.buttonStyle(KitPress(scale: 0.97)).onHover { hovered = $0 }.fixedSize().accessibilityLabel(title)
    }
}

/// A section that folds, with the same chevron everywhere.
struct KitDisclosure<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    @State private var open = false
    @Environment(\.bistReduced) private var reduced
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            BistButton(focusRadius: 8) { withAnimation(BistMotion.slide(reduced)) { open.toggle() } } label: {
                HStack {
                    KitHeading(title: title)
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundColor(muted).rotationEffect(.degrees(open ? 90 : 0))
                }.frame(height: 30).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(open ? "Expanded" : "Collapsed")
            if open { content().transition(.opacity) }
        }
    }
}
