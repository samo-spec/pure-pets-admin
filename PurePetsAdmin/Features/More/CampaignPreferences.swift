// Campaign Studio • surface controls, arrangement and existing group copy
import SwiftUI

struct CampaignPreferences: View {
    @ObservedObject var store: CampaignStore
    let initial: BannerSettings
    @State private var settings: BannerSettings
    @Environment(\.dismiss) private var dismiss
    @State private var confirmation = false
    @State private var failure: String?

    init(store: CampaignStore, initial: BannerSettings) {
        self.store = store
        self.initial = initial
        _settings = State(initialValue: initial)
    }

    var body: some View {
        Form {
            Section {
                Toggle(bc("showRail"), isOn: $settings.enabled)
                Stepper(bc("limit") + "  \(settings.limit)", value: $settings.limit, in: 1...10)
                Stepper(bc("interval") + "  \(settings.interval)", value: $settings.interval, in: 3...20)
                Toggle(bc("loop"), isOn: $settings.loops)
            } footer: { Text(bc("settingsHint")) }
            Section(bc("language")) {
                Toggle("العربية", isOn: $settings.arabic)
                Toggle("English", isOn: $settings.english)
            }
            Section {
                TextField("example.com", text: $settings.domains, axis: .vertical)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .environment(\.layoutDirection, .leftToRight)
            } header: { Text(bc("domains")) } footer: { Text(bc("domainsHelp")) }
            Section {
                ForEach($settings.templates) { $item in
                    VStack(alignment: .leading, spacing: 8) {
                        TextField(bc("templateKey"), text: $item.key)
                            .autocorrectionDisabled().textInputAutocapitalization(.never)
                        TextField(bc("message"), text: $item.text, axis: .vertical)
                    }
                }.onDelete { settings.templates.remove(atOffsets: $0) }
                Button(bc("addTemplate")) { settings.templates.append(CampaignTemplate()) }
            } header: { Text(bc("templates")) } footer: { Text(bc("templateHelp")) }
            if !settings.valid { Text(bc("checkSettings")).font(.subheadline) }
        }
        .navigationTitle(bc("settings"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button(bc("cancel")) { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                if store.saving { ProgressView() }
                else {
                    Button(bc("saveSettings")) { confirmation = true }
                        .disabled(!settings.valid || settings == initial || !store.access.settings)
                }
            }
        }
        .disabled(store.saving)
        .interactiveDismissDisabled(settings != initial || store.saving)
        .confirmationDialog(bc("settingsConfirm"), isPresented: $confirmation, titleVisibility: .visible) {
            Button(bc("saveSettings"), role: settings.enabled ? nil : .destructive) {
                Task {
                    do { try await store.perform(.settings(settings)); dismiss() }
                    catch { failure = CampaignProblem.message(error) }
                }
            }
            Button(bc("cancel"), role: .cancel) {}
        }
        .campaignFailure($failure)
    }
}

struct CampaignOrder: View {
    @ObservedObject var store: CampaignStore
    let initial: [BannerCampaign]
    @State private var ordered: [BannerCampaign]
    @State private var reason = ""
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    init(store: CampaignStore, initial: [BannerCampaign]) {
        self.store = store
        self.initial = initial
        _ordered = State(initialValue: initial)
    }

    var body: some View {
        List {
            Section {
                TextField(bc("reason"), text: $reason, axis: .vertical)
            } footer: { Text(bc("reasonHint")) }
            Section {
                ForEach(ordered) { card in CampaignRow(card: card, now: Date()) }
                    .onMove { ordered.move(fromOffsets: $0, toOffset: $1) }
            } header: { Text(bc("drag")) }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle(bc("order"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button(bc("cancel")) { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                if store.saving { ProgressView() }
                else {
                    Button(bc("apply")) {
                        Task {
                            do { try await store.perform(.reorder(ordered), reason: reason); dismiss() }
                            catch { failure = CampaignProblem.message(error) }
                        }
                    }.disabled(!reason.bcReason || ordered == initial)
                }
            }
        }
        .disabled(store.saving)
        .interactiveDismissDisabled(ordered != initial || store.saving)
        .campaignFailure($failure)
    }
}

struct CampaignImport: View {
    @ObservedObject var store: CampaignStore
    @Environment(\.dismiss) private var dismiss
    @State private var items: [BannerCampaign]?
    @State private var failure: String?
    @State private var editor: BannerCampaign?

    var body: some View {
        List {
            Text(bc("importHint")).font(.subheadline).foregroundStyle(.secondary)
            if let items {
                if items.isEmpty { Text(bc("noResults")) }
                ForEach(items) { card in
                    Button { editor = card } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(card.title).font(.headline)
                            Text(card.action.screen.isEmpty && card.action.kind == .screen
                                 ? bc("chooseScreen") : card.action.kind.title).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
            } else if let failure {
                Text(failure)
                Button(bc("retry")) { Task { await read() } }
            } else { ProgressView(bc("loading")) }
        }
        .navigationTitle(bc("import"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button(bc("close")) { dismiss() } } }
        .task { await read() }
        .navigationDestination(isPresented: Binding(get: { editor != nil }, set: { if !$0 { editor = nil } })) {
            if let editor { CampaignComposer(store: store, initial: editor) { dismiss() } }
        }
    }

    private func read() async {
        failure = nil
        do { items = try await store.imports() }
        catch { failure = CampaignProblem.message(error) }
    }
}
