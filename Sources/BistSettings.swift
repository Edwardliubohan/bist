import AppKit
import SwiftUI

struct BistSettingsView: View {
    @ObservedObject var store: AppStore
    @ObservedObject var state: PanelState
    var sync: BistSyncCoordinator? = nil
    var projects: ProjectStore? = nil
    var learn: () -> Void = {}
    let close: () -> Void
    let reviewUpdates: () -> Void
    let reviewResults: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var systemOpaque
    @Environment(\.accessibilityReduceMotion) private var systemReduced

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelNavigationButton(title: "Back", symbol: "chevron.left", action: close).padding(.bottom, 16)
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    Text("Settings").font(BistType.display).accessibilityAddTraits(.isHeader)
                    if let projects { ProjectSettingsSection(projects: projects, learn: learn) }
                    if let sync { BistSyncSettingsView(sync: sync) }
                    VStack(alignment: .leading, spacing: 10) {
                        KitHeading(title: "Appearance")
                        KitSegmented(items: BistAppearance.allCases.map { .init(id: $0, title: $0.title) }, selection: state.appearanceMode) { state.appearanceMode = $0 }
                            .accessibilityLabel("Color theme")
                        HStack {
                            Text("Transparency")
                            Spacer()
                            Text("\(Int((state.transparency * 100).rounded()))%").monospacedDigit().foregroundColor(muted)
                        }.padding(.top, 4)
                        KitSlider(label: "Panel transparency", value: $state.transparency).disabled(state.opaque || systemOpaque)
                        KitSwitch(title: "Solid background", detail: systemOpaque ? "macOS Reduce Transparency is on." : nil, isOn: $state.opaque)
                        KitSwitch(title: "Reduce motion", detail: systemReduced ? "macOS Reduce Motion is on." : nil, isOn: $state.reduced)
                        KitAction("Reset appearance") { state.resetAppearance() }
                    }
                    KitDisclosure(title: "Keyboard shortcuts") {
                        VStack(alignment: .leading, spacing: 9) {
                            shortcut("New task", "⌘N")
                            shortcut("Overview", "⌘0")
                            shortcut("Tasks, Sessions, Note", "⌘1  ⌘2  ⌘3")
                            shortcut("Previous, next project", "⌃⌘↑  ⌃⌘↓")
                            shortcut("Move through sessions", "↑  ↓")
                            shortcut("Open session, mark read", "Return  E")
                            shortcut("Snooze until morning, or wake", "S")
                            shortcut("Previous, next session", "⌥⌘↑  ⌥⌘↓")
                            shortcut("Settings", "⌘,")
                            shortcut("Undo task change", "⌘Z")
                            shortcut("Go back, collapse", "Esc")
                        }
                    }
                    KitDisclosure(title: "Local data") {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(store.directory.path).font(BistType.small).foregroundColor(muted)
                                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            settingsAction("Show data folder", symbol: "folder") {
                                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: store.directory.path)
                            }
                            settingsAction("Reload saved data", symbol: "arrow.clockwise") { _ = store.reload() }
                            settingsAction("Review local updates", symbol: "tray", action: reviewUpdates)
                            settingsAction("Review agent results", symbol: "checkmark.seal", action: reviewResults)
                            settingsAction(store.tasks.contains(where: \.isSample) ? "Remove sample tasks" : "Load sample tasks", symbol: "square.stack") {
                                if store.tasks.contains(where: \.isSample) { _ = store.clearSamples() }
                                else { _ = store.loadSamples() }
                            }
                        }
                    }
                    if let error = store.storeError { Text(error).foregroundColor(danger).font(.system(size: 10)).fixedSize(horizontal: false, vertical: true) }
                    settingsAction("Quit bist", symbol: "power") { NSApp.terminate(nil) }
                }.padding(.bottom, 16)
            }.scrollContentBackground(.hidden)
        }.font(BistType.body).foregroundColor(ink).padding(.horizontal, 20).padding(.bottom, 12)
    }
    private func shortcut(_ title: String, _ keys: String) -> some View {
        HStack { Text(title); Spacer(); Text(keys).foregroundColor(muted) }
    }
    private func settingsAction(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        BistButton(action: action) { Label(title, systemImage: symbol).frame(maxWidth: .infinity, alignment: .leading).frame(minHeight: 30).contentShape(Rectangle()) }
            .buttonStyle(.plain)
    }
}

/// Who sorts and writes, and what they may read.
private struct ProjectSettingsSection: View {
    @ObservedObject var projects: ProjectStore
    let learn: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            KitHeading(title: "Projects")
            ConnectionSettings(projects: projects)
            KitSwitch(title: "File tasks and sessions for me", detail: "Obvious matches stay on this Mac. The rest go to \(projects.settings.engine.title).",
                      isOn: Binding(get: { projects.settings.autoFile }, set: { on in projects.updateSettings { $0.autoFile = on } }))
            KitSwitch(title: "Keep briefs up to date", detail: "Once a day per project, when you open bist.",
                      isOn: Binding(get: { projects.settings.autoBrief }, set: { on in projects.updateSettings { $0.autoBrief = on } }))
            KitAction(projects.settings.onboarded ? "Look for projects again" : "Learn my projects", symbol: "sparkles", action: learn)
            if !projects.archived.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    KitHeading(title: "Archived projects", count: projects.archived.count)
                    ForEach(projects.archived) { label in
                        HStack(spacing: 10) {
                            ProjectGlyph(symbol: projects.symbol(label), tint: label.color.tint, size: 24)
                            Text(label.name).font(BistType.body).lineLimit(1)
                            Spacer(minLength: 8)
                            KitAction("Restore", symbol: "arrow.uturn.backward") { projects.setArchived(label.id, false) }
                        }.frame(height: 36)
                    }
                }.padding(.top, 4)
            }
        }
    }
}

struct BistSyncSettingsView: View {
    @ObservedObject var sync: BistSyncCoordinator
    @State private var restoredVersion: String?
    @State private var confirmCloudRecovery = false
    @State private var confirmAccountMerge = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            KitHeading(title: "Sync")
            KitSegmented(items: BistSyncBackend.allCases.map { .init(id: $0, title: $0.title) }, selection: sync.backend, select: sync.setBackend)
                .accessibilityLabel("Sync service")
            if sync.backend == .supabase { SupabaseConnectionFields(account: sync.supabaseAccount) }
            KitSwitch(title: sync.backend == .supabase ? "Sync with Supabase" : "Sync with iCloud", isOn: Binding(get: { sync.enabled }, set: {
                if $0 && sync.accountMergeRequired { confirmAccountMerge = true }
                else { sync.setEnabled($0) }
            }))
                .disabled(!sync.enabled && !sync.canEnable)
            Text(sync.status).foregroundColor(muted).fixedSize(horizontal: false, vertical: true)
            if sync.backend == .supabase {
                Text("Changes save on this Mac first. Use the same project and email on your iPhone. Sync checks while bist is open.")
                    .foregroundColor(muted).fixedSize(horizontal: false, vertical: true)
            } else if !sync.isAvailable {
                Text("This build saves on this Mac. An iCloud-enabled build can sync with your iPhone.")
                    .foregroundColor(muted).fixedSize(horizontal: false, vertical: true)
            }
            if sync.enabled {
                if sync.pendingCount > 0 { Text("\(sync.pendingCount) changes waiting").foregroundColor(muted) }
                if let date = sync.lastSyncedAt {
                    Text("Last synced \(date.formatted(date: .abbreviated, time: .shortened))").foregroundColor(muted)
                }
                if sync.recoveryRequired {
                    Button(sync.backend == .supabase ? "Restore local data to project" : "Restore local data to iCloud") { confirmCloudRecovery = true }
                        .buttonStyle(.plain).foregroundColor(accent).frame(minHeight: 30)
                }
                Button("Sync now") { Task { await sync.syncNow() } }
                    .buttonStyle(.plain).foregroundColor(accent).frame(minHeight: 30)
            }
            if let error = sync.error {
                Text(error).foregroundColor(danger).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if !sync.noteVersions.isEmpty {
                KitDisclosure(title: "Saved note versions") {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(sync.noteVersions.enumerated()), id: \.offset) { _, text in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(text.isEmpty ? "Empty note" : text).lineLimit(4)
                                    .foregroundColor(muted).textSelection(.enabled)
                                Button("Restore this version") { restoredVersion = text }
                                    .buttonStyle(.plain).foregroundColor(accent).frame(minHeight: 30)
                            }
                        }
                    }
                }
            }
        }
        .confirmationDialog(sync.backend == .supabase ? "Restore local data to this project?" : "Restore local data to iCloud?", isPresented: $confirmCloudRecovery, titleVisibility: .visible) {
            Button("Restore local data") { Task { await sync.recoverCloudData() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A backup is saved on this Mac, then your current local tasks and note are uploaded to the selected sync account.")
        }
        .confirmationDialog("Combine this device with another sync account?", isPresented: $confirmAccountMerge, titleVisibility: .visible) {
            Button("Back up and combine") { sync.authorizeSupabaseAccountChange() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Tasks and notes already on this Mac will be combined with the account you just signed in to. A local backup is saved first.")
        }
        .confirmationDialog("Restore this note version?", isPresented: Binding(get: { restoredVersion != nil }, set: { if !$0 { restoredVersion = nil } })) {
            Button("Restore note") {
                if let text = restoredVersion { sync.restoreNoteVersion(text) }
                restoredVersion = nil
            }
            Button("Cancel", role: .cancel) { restoredVersion = nil }
        } message: {
            Text("Your saved current note remains in saved versions.")
        }
    }
}
