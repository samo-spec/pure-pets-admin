// Campaign Studio • draft editor and safe destination checks
import SwiftUI
import PhotosUI

struct CampaignComposer: View {
    @ObservedObject var store: CampaignStore
    let initial: BannerCampaign
    var afterSave: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var draft: BannerCampaign
    @State private var arabic: Bool
    @State private var selection: PhotosPickerItem?
    @State private var photo: Data?
    @State private var preparing = false
    @State private var failure: String?
    @State private var discard = false

    init(store: CampaignStore, initial: BannerCampaign, afterSave: (() -> Void)? = nil) {
        self.store = store
        self.initial = initial
        self.afterSave = afterSave
        _draft = State(initialValue: initial)
        _arabic = State(initialValue: initial.arabic && (Language.isRTL() || !initial.english))
    }

    private var changed: Bool { initial != draft || photo != nil }
    private var issue: String? { draft.issue(hasPhoto: photo != nil) }

    var body: some View {
        let isPreparing = preparing
        Form {
            if draft.status == .scheduled || draft.status == .paused {
                Text(bc("backToDraft")).font(.subheadline).foregroundStyle(.secondary)
            }
            Section {
                CampaignPreview(card: draft, data: photo, arabic: $arabic)
                PhotosPicker(selection: $selection, matching: .images) {
                    if isPreparing { ProgressView(bc("preparing")) }
                    else { Label(bc("choose"), systemImage: "photo") }
                }.disabled(preparing).accessibilityIdentifier("campaign.photo")
                if photo != nil {
                    Button(bc("resetPhoto"), role: .destructive) { photo = nil; selection = nil }
                }
            } header: { Text(bc("preview")) } footer: { Text(bc("artHint")) }
            copySection
            CampaignDestinationFields(store: store, action: $draft.action, label: bc("destination"))
            Section {
                Toggle(bc("fallback"), isOn: Binding(get: { draft.fallback != nil },
                    set: { draft.fallback = $0 ? BannerAction() : nil }))
            } footer: { Text(bc("fallbackHint")) }
            if draft.fallback != nil {
                CampaignDestinationFields(store: store, action: Binding(get: { draft.fallback ?? BannerAction() },
                    set: { draft.fallback = $0 }), label: bc("fallback"))
            }
            scheduleSection
            audienceSection
            Section {
                Stepper(bc("position") + "  \(draft.position)", value: $draft.position, in: 1...10000)
                Stepper(bc("priority") + "  \(draft.priority)", value: $draft.priority, in: -10000...10000)
            } footer: { Text(bc("orderHint")) }
            Section {
                if let issue { Label(issue, systemImage: "info.circle").font(.subheadline) }
                Text(bc("approval")).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(bc(initial.revision > 0 ? "edit" : "new"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(bc("cancel")) { if changed { discard = true } else { dismiss() } }
            }
            ToolbarItem(placement: .confirmationAction) {
                if store.saving { ProgressView() }
                else {
                    Button(bc("save")) {
                        Task {
                            do {
                                try await store.perform(.save(draft, photo))
                                if let afterSave { afterSave() } else { dismiss() }
                            } catch { failure = CampaignProblem.message(error) }
                        }
                    }
                    .disabled(preparing || issue != nil || !store.access.edit || store.loading)
                    .accessibilityIdentifier("campaign.save")
                }
            }
        }
        .disabled(store.saving)
        .interactiveDismissDisabled(changed || preparing || store.saving)
        .confirmationDialog(bc("discardPrompt"), isPresented: $discard, titleVisibility: .visible) {
            Button(bc("discard"), role: .destructive) { dismiss() }
            Button(bc("cancel"), role: .cancel) {}
        }
        .campaignFailure($failure)
        .task(id: selection) {
            guard let selection else { return }
            preparing = true
            defer { preparing = false }
            do {
                guard let bytes = try await selection.loadTransferable(type: Data.self) else { throw CampaignProblem.photo }
                let jpeg = try await Task.detached(priority: .userInitiated) { try CampaignImage.jpeg(bytes) }.value
                try Task.checkCancellation()
                photo = jpeg
            } catch {
                if !Task.isCancelled { self.selection = nil; failure = bc("badImage") }
            }
        }
    }

    private var copySection: some View {
        let copy = arabic ? $draft.ar : $draft.en
        return Section {
            TextField(bc("eyebrow"), text: copy.eyebrow)
            TextField(bc("title"), text: copy.title, axis: .vertical)
            TextField(bc("subtitle"), text: copy.subtitle, axis: .vertical)
            TextField(bc("cta"), text: copy.cta)
            TextField(bc("accessibility"), text: copy.accessibility, axis: .vertical)
            TextField(bc("alt"), text: copy.alt, axis: .vertical)
        } header: {
            Text(arabic ? "العربية" : "English")
        } footer: {
            Text(bc("copyLimits"))
        }
        .environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight)
    }

    private var scheduleSection: some View {
        Section {
            Toggle(bc("chooseStart"), isOn: Binding(get: { draft.starts != nil },
                set: { draft.starts = $0 ? Date().addingTimeInterval(3600) : nil }))
            if draft.starts != nil {
                DatePicker(bc("start"), selection: Binding(get: { draft.starts ?? Date() }, set: { draft.starts = $0 }))
            }
            Toggle(bc("chooseEnd"), isOn: Binding(get: { draft.ends != nil },
                set: { draft.ends = $0 ? (draft.starts ?? Date()).addingTimeInterval(86400 * 7) : nil }))
            if draft.ends != nil {
                DatePicker(bc("end"), selection: Binding(get: { draft.ends ?? Date() }, set: { draft.ends = $0 }))
            }
        } header: { Text(bc("schedule")) } footer: { Text(bc("zone") + " " + TimeZone.current.identifier) }
    }

    private var audienceSection: some View {
        Section {
            Toggle("العربية", isOn: $draft.arabic)
            Toggle("English", isOn: $draft.english)
            Toggle(bc("newOnly"), isOn: $draft.newOnly)
            TextField(bc("pets"), text: $draft.pets, axis: .vertical)
            TextField(bc("cities"), text: $draft.cities, axis: .vertical)
            TextField(bc("segments"), text: $draft.segments, axis: .vertical)
            TextField(bc("minVersion"), text: $draft.minVersion)
            TextField(bc("maxVersion"), text: $draft.maxVersion)
        } header: { Text(bc("audience")) } footer: { Text(bc("audienceHint")) }
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
    }
}

private struct CampaignDestinationFields: View {
    @ObservedObject var store: CampaignStore
    @Binding var action: BannerAction
    let label: String
    @State private var testing = false
    @State private var result: String?

    var body: some View {
        Section {
            Picker(bc("type"), selection: Binding(get: { action.kind }, set: { kind in
                guard kind != action.kind else { return }
                var new = BannerAction()
                new.kind = kind
                action = new
            })) {
                ForEach(BannerDestination.allCases) { kind in Text(kind.title).tag(kind) }
            }
            fields
            Button {
                let submitted = action
                testing = true
                result = nil
                Task {
                    defer { testing = false }
                    do {
                        let eligible = try await store.test(submitted)
                        if action == submitted { result = bc(eligible ? "passes" : "fails") }
                    } catch {
                        if action == submitted { result = CampaignProblem.message(error) }
                    }
                }
            } label: {
                if testing { ProgressView() } else { Label(bc("test"), systemImage: "checkmark.circle") }
            }.disabled(testing || !action.isValid)
            if let result { Text(result).font(.subheadline) }
        } header: { Text(label) } footer: {
            if [.web, .appLink].contains(action.kind) {
                Text(bc("domainsHint") + " " + (store.settings?.domains ?? ""))
            } else if action.kind == .whatsapp {
                Text(bc("phoneHint"))
            } else if action.kind != .screen {
                Text(bc("targetHint"))
            }
        }
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .onChange(of: action) { _, _ in result = nil }
    }

    @ViewBuilder private var fields: some View {
        switch action.kind {
        case .screen:
            Picker(bc("screen"), selection: $action.screen) {
                if !BannerDestination.screens.contains(action.screen) { Text(bc("chooseScreen")).tag(action.screen) }
                ForEach(BannerDestination.screens, id: \.self) { Text(bc($0)).tag($0) }
            }
        case .web, .appLink:
            TextField(bc(action.kind == .web ? "web" : "appLink"), text: $action.url, axis: .vertical)
                .keyboardType(.URL).environment(\.layoutDirection, .leftToRight)
            if action.kind == .appLink {
                TextField(bc("backupURL"), text: $action.backupURL, axis: .vertical)
                    .keyboardType(.URL).environment(\.layoutDirection, .leftToRight)
            }
        case .whatsapp:
            TextField(bc("phone"), text: $action.phone).keyboardType(.phonePad).environment(\.layoutDirection, .leftToRight)
            let choices = store.settings?.templates ?? []
            Picker(bc("template"), selection: $action.template) {
                Text(bc("chooseTemplate")).tag("")
                if !action.template.isEmpty, !choices.contains(where: { $0.key == action.template }) {
                    Text(action.template + " · " + bc("unavailableShort")).tag(action.template)
                }
                ForEach(choices) { item in Text(item.key).tag(item.key) }
            }
            if let item = choices.first(where: { $0.key == action.template }) {
                Text(item.text).font(.subheadline).foregroundStyle(.secondary)
            }
        default:
            TextField(bc("target"), text: $action.target)
        }
    }
}

extension View {
    func campaignFailure(_ failure: Binding<String?>) -> some View {
        alert(bc("problem"), isPresented: Binding(get: { failure.wrappedValue != nil },
                                                set: { if !$0 { failure.wrappedValue = nil } })) {
            Button(bc("ok")) { failure.wrappedValue = nil }
        } message: { Text(failure.wrappedValue ?? "") }
    }
}
