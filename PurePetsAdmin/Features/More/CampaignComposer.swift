// Campaign Studio • write, preview and save a marketplace banner for review
import SwiftUI
import PhotosUI

private enum ComposerPanel: String, Hashable {
    case preview, destination, schedule, audience, order
    var title: String { bc(self == .order ? "placement" : rawValue) }
}

// ImageIO work runs on this actor, outside the main actor, in the picker's cancellable task.
private actor ComposerImageProcessor {
    func prepare(_ bytes: Data) throws -> PreparedCampaignImage {
        try Task.checkCancellation()
        return try CampaignImage.prepare(bytes)
    }
}

struct CampaignComposer: View {
    private static let processor = ComposerImageProcessor()
    @ObservedObject var store: CampaignStore
    let initial: BannerCampaign
    var afterSave: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draft: BannerCampaign
    @State private var arabic: Bool
    @State private var panel: ComposerPanel?
    @State private var previousActions: [BannerDestination: BannerAction] = [:]
    @State private var previousAlternatives: [BannerDestination: BannerAction] = [:]
    @State private var pausedAlternative: BannerAction?
    @State private var picking = false
    @State private var selection: PhotosPickerItem?
    @State private var photo: Data?
    @State private var crop: PreparedCampaignImage?
    @State private var photoSize = ""
    @State private var conflict = false
    private let resumedID: String?
    @State private var saveTask: Task<Void, Never>?
    @State private var refreshing = false
    @State private var returnToIssue = false
    @State private var requestedField: BannerCopy.Field?
    @State private var failure: String?
    @State private var discard = false
    @FocusState private var focus: BannerCopy.Field?
    @AccessibilityFocusState private var spokenField: BannerCopy.Field?

    init(store: CampaignStore, initial: BannerCampaign, work: CampaignWork? = nil, afterSave: (() -> Void)? = nil) {
        self.store = store
        self.initial = initial
        self.afterSave = afterSave
        resumedID = work?.draft.id
        _photo = State(initialValue: work?.photo)
        _draft = State(initialValue: work?.draft ?? initial)
        _arabic = State(initialValue: work?.arabic ?? (initial.arabic && (Language.isRTL() || !initial.english)))
    }

    private var changed: Bool { initial != draft || photo != nil }
    private var busy: Bool { saveTask != nil || store.saving }
    private var readingPhoto: Bool { selection != nil }
    private var issue: CampaignDraftIssue? {
        if let issue = draft.firstIssue(hasPhoto: photo != nil, prefersArabic: arabic) { return issue }
        if !draft.editable { return .dates }
        if store.missingTemplate(for: draft.action) { return .destination }
        if let fallback = draft.fallback, store.missingTemplate(for: fallback) { return .fallback }
        return nil
    }
    private var accent: Color { Color(uiColor: .ppAccentText) }
    private var screenTitle: String { bc(draft.revision > 0 ? "edit" : "new") }
    private var selectedCopy: Binding<BannerCopy> { arabic ? $draft.ar : $draft.en }
    private var included: Bool { arabic ? draft.arabic : draft.english }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if typeSize.isAccessibilitySize {
                        Text(screenTitle).font(AdminType.title).accessibilityAddTraits(.isHeader)
                    }
                    if draft.status == .scheduled || draft.status == .paused {
                        Label(bc("backToDraft"), systemImage: "calendar.badge.exclamationmark")
                            .font(AdminType.callout).fixedSize(horizontal: false, vertical: true)
                    }
                    artwork
                    textEditor
                    delivery.disabled(readingPhoto)
                    Label(bc("approval"), systemImage: "person.2")
                        .font(AdminType.callout)
                        .foregroundStyle(AdminSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(AdminSurface.primaryText)
                .frame(maxWidth: 640)
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(AdminSurface.background)
            .safeAreaInset(edge: .bottom, spacing: 0) { actionBar }
            .onChange(of: focus) { _, field in
                if let field { reveal(field, in: proxy) }
            }
        }
        .tint(accent)
        .navigationTitle(typeSize.isAccessibilitySize ? "" : screenTitle)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            if !typeSize.isAccessibilitySize {
                ToolbarItem(placement: .principal) {
                    Text(verbatim: screenTitle).font(AdminType.headline).accessibilityAddTraits(.isHeader)
                }
            }
            ToolbarItem(placement: .cancellationAction) {
                Button {
                    focus = nil
                    if changed || readingPhoto { discard = true } else { dismiss() }
                } label: {
                    Text(bc("cancel")).font(AdminType.body).frame(minHeight: 44)
                }
                .disabled(busy)
            }
            ToolbarItem(placement: .primaryAction) {
                Button { open(.preview) } label: {
                    if typeSize.isAccessibilitySize {
                        Image(systemName: "eye")
                    } else {
                        Text(bc("previewAction")).font(AdminType.headline).frame(minHeight: 44)
                    }
                }
                .accessibilityLabel(bc("preview"))
                .accessibilityIdentifier("campaign.preview")
                .disabled(busy || readingPhoto)
            }
        }
        .onAppear {
            guard returnToIssue else { return }
            returnToIssue = false
            if let issue { resolve(issue) }
        }
        .disabled(busy)
        .interactiveDismissDisabled(changed || readingPhoto || busy)
        .navigationDestination(item: $panel) { route in
            settings(route)
                .navigationTitle(route.title)
                .navigationBarTitleDisplayMode(.inline)
                .interactiveDismissDisabled(changed || readingPhoto || busy)
                .tint(accent)
        }
        .confirmationDialog(bc("discardPrompt"), isPresented: $discard, titleVisibility: .visible) {
            if store.access.edit && !readingPhoto && (store.unfinished == nil || store.unfinished?.draft.id == resumedID) {
                Button(bc("keepPrivate")) {
                    store.unfinished = CampaignWork(owner: store.access.uid, initial: initial,
                                                    draft: draft, photo: photo, arabic: arabic)
                    dismiss()
                }
            }
            Button(bc("discard"), role: .destructive) {
                if let resumedID, store.unfinished?.draft.id == resumedID { store.unfinished = nil }
                dismiss()
            }
            Button(bc("cancel"), role: .cancel) {}
        } message: {
            Text(bc(store.unfinished != nil && resumedID == nil ? "privateFull" : "privateHint"))
        }
        .alert(bc("conflict"), isPresented: $conflict) {
            Button(bc("duplicate")) { draft = draft.duplicate(position: store.nextPosition) }
            Button(bc("cancel"), role: .cancel) {}
        } message: { Text(conflictSummary) }
        .sheet(isPresented: Binding(get: { crop != nil }, set: { if !$0 { crop = nil } })) {
            if let crop {
                NavigationStack {
                    VStack(spacing: 20) {
                        CampaignArtwork(url: nil, data: crop.jpeg)
                        Text(bc("cropHint"))
                        Text("\(crop.width) × \(crop.height) px").foregroundStyle(.secondary)
                        Button(bc("acceptCrop")) { applyPhoto(crop); self.crop = nil }
                            .buttonStyle(.borderedProminent)
                    }
                    .padding()
                    .navigationTitle(bc("cropTitle"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button { self.crop = nil } label: { Text(bc("cancel")).font(AdminType.body) }
                        }
                    }
                }
            }
        }
        .campaignFailure($failure)
        .photosPicker(isPresented: $picking, selection: $selection, matching: .images)
        .onDisappear { saveTask?.cancel() }
        .task(id: selection) { await prepareImage() }
        .task(id: refreshing) {
            guard refreshing else { return }
            await store.refresh()
            refreshing = false
        }
        .task(id: requestedField) {
            guard let field = requestedField else { return }
            // Wait until the chosen language's controls are mounted.
            await Task.yield()
            guard !Task.isCancelled else { return }
            focus = field
            spokenField = field
            requestedField = nil
        }
    }

    private func open(_ route: ComposerPanel) {
        guard !readingPhoto, !busy, !refreshing else { return }
        focus = nil
        panel = route
    }

    private func chooseImage() {
        guard !busy, !readingPhoto else { return }
        focus = nil
        picking = true
    }

    private func prepareImage() async {
        guard let item = selection else { return }
        defer { if selection == item { selection = nil } }
        do {
            guard let bytes = try await item.loadTransferable(type: Data.self) else {
                throw CampaignProblem.photo
            }
            let prepared = try await Self.processor.prepare(bytes)
            try Task.checkCancellation()
            guard selection == item else { return }
            if prepared.cropped { crop = prepared } else { applyPhoto(prepared) }
        } catch {
            if !Task.isCancelled && selection == item { failure = bc("badImage") }
        }
    }

    private func applyPhoto(_ image: PreparedCampaignImage) {
        photo = image.jpeg
        photoSize = "\(image.width) × \(image.height) px"
    }

    private var conflictSummary: String {
        guard let latest = store.cards.first(where: { $0.id == draft.id }) else { return bc("keepCopy") }
        return [bc("yourChanges") + " · \(draft.revision) · " + draft.title + " · " + draft.action.summary,
                bc("latest") + " · \(latest.revision) · " + latest.title + " · " + latest.action.summary,
                bc("keepCopy")].joined(separator: "\n\n")
    }

    // The artwork is shared across both languages. Keep its full ratio in the user preview.
    private var artwork: some View {
        let present = photo != nil || !draft.assetID.isEmpty
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 16))
        return VStack(alignment: .leading, spacing: 6) {
            Button(action: chooseImage) {
                layout {
                    if present {
                        CampaignArtwork(url: draft.imageURL, data: photo)
                            .frame(width: typeSize.isAccessibilitySize ? 144 : 112)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .accessibilityHidden(true)
                    } else {
                        Image(systemName: "photo.badge.plus")
                            .font(.system(size: 34, weight: .medium))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(accent)
                            .frame(width: 66, height: 60)
                            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 15))
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        if readingPhoto {
                            ProgressView(bc("preparing")).font(AdminType.headline)
                        } else {
                            Text(bc(present ? "changeArt" : "choose"))
                                .font(AdminType.title3).foregroundStyle(accent)
                        }
                        Text(bc("artSize"))
                            .font(AdminType.callout)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .multilineTextAlignment(.leading)
                .padding(16)
                .background(present ? AdminSurface.surface : AdminSurface.primarySoft,
                            in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(readingPhoto)
            .accessibilityIdentifier("campaign.photo")
            if let photo {
                Text([photoSize, ByteCountFormatter.string(fromByteCount: Int64(photo.count), countStyle: .file)]
                    .filter { !$0.isEmpty }.joined(separator: " · ")).font(.footnote)
                Button { self.photo = nil; photoSize = "" } label: {
                    Label(bc("resetPhoto"), systemImage: "arrow.uturn.backward")
                        .font(AdminType.calloutBold).frame(minHeight: 44)
                }
                .disabled(readingPhoto)
            }
        }
    }

    private var textEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(bc("copyHeading")).font(AdminType.title2).accessibilityAddTraits(.isHeader)
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
            layout {
                languageChoice(true)
                languageChoice(false)
            }
            .padding(4)
            .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 16))
            if included {
                Text(bc("copyGuide")).font(AdminType.callout).foregroundStyle(AdminSurface.secondaryText)
            } else {
                Button { open(.audience) } label: {
                    Label(bc("notTargeted"), systemImage: "person.crop.circle.badge.minus")
                        .font(AdminType.calloutBold).multilineTextAlignment(.leading)
                        .frame(minHeight: 44)
                }.disabled(readingPhoto)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(BannerCopy.Field.allCases, id: \.self) { field in
                    if field != .title { Divider() }
                    copyField(field).id(field)
                }
            }
            .padding(.horizontal, 16)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 20))
        }
    }

    private func languageChoice(_ isArabic: Bool) -> some View {
        let active = isArabic == arabic
        let targeted = isArabic ? draft.arabic : draft.english
        let copy = isArabic ? draft.ar : draft.en
        let complete = copy.valid(required: targeted)
        let state = !targeted ? "omitted" : (complete ? "complete" : "incomplete")
        return Button {
            guard !active else { return }
            focus = nil
            arabic = isArabic
        } label: {
            HStack(spacing: 6) {
                Text(isArabic ? "العربية" : "English")
                    .font(active ? AdminType.headline : AdminType.body)
                if !targeted || complete {
                    Image(systemName: targeted ? "checkmark.circle.fill" : "eye.slash")
                        .font(.footnote)
                        .foregroundStyle(targeted ? AdminSurface.emerald : AdminSurface.secondaryText)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(active ? AdminSurface.surface : Color.clear, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(bc(state))
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier(isArabic ? "campaign.language.ar" : "campaign.language.en")
    }

    private func copyField(_ field: BannerCopy.Field) -> some View {
        let copy = selectedCopy
        let input = copy[dynamicMember: field.path]
        let value = input.wrappedValue
        let length = value.bcNormalized.utf16.count
        let invalid = !value.bcText(field.limit)
        let label = bc(field.rawValue) + (included && field.isRequired ? " *" : "")
        let focused = focus == field
        return VStack(alignment: .leading, spacing: 5) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text(label).fixedSize(horizontal: true, vertical: false)
                    Spacer()
                    counter(length, field.limit)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(label)
                    counter(length, field.limit)
                }
            }
            .font(AdminType.footnoteBold)
            .foregroundStyle(focused ? accent : AdminSurface.secondaryText)
            .accessibilityHidden(true)
            TextField(label, text: input, prompt: Text(fieldPrompt(field)), axis: .vertical)
                .font(field == .title ? AdminType.title2 : AdminType.body)
                .multilineTextAlignment(.leading)
                .environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight)
                .environment(\.locale, Locale(identifier: arabic ? "ar" : "en"))
                .frame(minHeight: 44)
                .focused($focus, equals: field)
                .accessibilityFocused($spokenField, equals: field)
                .accessibilityLabel(bc(field.rawValue))
                .accessibilityHint(bc(included && field.isRequired ? "required" : "optional") + " · \(length) / \(field.limit)")
                .accessibilityIdentifier("campaign.copy." + (arabic ? "ar." : "en.") + field.rawValue)
                .id((arabic ? "ar." : "en.") + field.rawValue)
            if invalid {
                Label(bc(length > field.limit ? "tooLong" : "invalidText"), systemImage: "exclamationmark.circle")
                    .foregroundStyle(AdminSurface.danger).font(AdminType.callout)
            }
        }
        .padding(.vertical, 8)
    }

    // Keep the example in the content language, including when the staff interface uses the other one.
    private static let arabicResources = Bundle.main.path(forResource: "ar", ofType: "lproj").flatMap { Bundle(path: $0) }
    private static let englishResources = Bundle.main.path(forResource: "en", ofType: "lproj").flatMap { Bundle(path: $0) }

    private func fieldPrompt(_ field: BannerCopy.Field) -> String {
        let key = "prompt_" + field.rawValue
        let bundle = arabic ? Self.arabicResources : Self.englishResources
        return bundle?.localizedString(forKey: "CampaignStudio_" + key, value: nil, table: nil) ?? bc(key)
    }

    private func counter(_ used: Int, _ max: Int) -> some View {
        Text(verbatim: "\(used) / \(max)")
            .font(.footnote.monospacedDigit())
            .environment(\.layoutDirection, .leftToRight)
    }

    private var delivery: some View {
        let summary = [draft.arabic ? "العربية" : nil, draft.english ? "English" : nil]
            .compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 10) {
            Text(bc("deliveryHeading")).font(AdminType.title2).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                panelRow(.destination, symbol: "arrow.up.forward.app",
                         value: draft.action.isValid ? draft.action.summary : bc("checkDestination"))
                Divider()
                panelRow(.audience, symbol: "person.2", value: summary.isEmpty ? bc("languageRequired") : summary)
                Divider()
                panelRow(.schedule, symbol: "calendar", value: scheduleSummary)
                Divider()
                panelRow(.order, symbol: "arrow.up.arrow.down",
                         value: bc("position") + " \(draft.position)  ·  " + bc("priority") + " \(draft.priority)")
            }
            .padding(.horizontal, 16)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 20))
        }
    }

    private var scheduleSummary: String {
        let times = [draft.starts, draft.ends].compactMap { $0?.formatted(date: .abbreviated, time: .shortened) }
        if times.isEmpty { return bc("afterApproval") }
        if draft.starts == nil { return bc("end") + " · " + times.joined() }
        return times.joined(separator: " – ")
    }

    private func panelRow(_ route: ComposerPanel, symbol: String, value: String) -> some View {
        Button { open(route) } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).frame(width: 24).foregroundStyle(accent).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(route.title).font(AdminType.headline)
                    Text(value).font(AdminType.callout).foregroundStyle(AdminSurface.secondaryText)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
                    .foregroundStyle(AdminSurface.secondaryText).accessibilityHidden(true)
            }
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("campaign." + route.rawValue)
    }

    private var destinationPanel: some View {
        let button = (arabic ? draft.ar : draft.en).cta.bcTrim
        return ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(bc("buttonText")).font(AdminType.callout).foregroundStyle(AdminSurface.secondaryText)
                        Text(verbatim: button.isEmpty ? bc("destinationQuestion") : button)
                            .font(AdminType.title2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityAddTraits(.isHeader)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        routeHeading(bc("opens"))
                        CampaignDestinationFields(store: store, action: $draft.action,
                                                  previous: $previousActions, alternative: false)
                            .padding(.bottom, 24)
                        routeHeading(bc("ifUnavailable"))
                        VStack(alignment: .leading, spacing: 10) {
                            Toggle(bc("useBackup"), isOn: Binding(get: { draft.fallback != nil },
                                set: { enabled in
                                    if enabled {
                                        draft.fallback = pausedAlternative ?? BannerAction()
                                    } else {
                                        pausedAlternative = draft.fallback
                                        draft.fallback = nil
                                    }
                                }))
                                .font(AdminType.headline)
                                .frame(minHeight: 48)
                                .padding(.horizontal, 16).padding(.vertical, 4)
                                .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18))
                                .accessibilityIdentifier("campaign.backup.enabled")
                            if draft.fallback != nil {
                                CampaignDestinationFields(store: store, action: Binding(
                                    get: { draft.fallback ?? BannerAction() },
                                    set: { if draft.fallback != nil { draft.fallback = $0 } }),
                                    previous: $previousAlternatives, alternative: true)
                            }
                        }
                        .id(ComposerPanel.destination)
                    }
                    .padding(.leading, typeSize.isAccessibilitySize ? 0 : 24)
                    .background(alignment: .leading) {
                        if !typeSize.isAccessibilitySize {
                            Rectangle().fill(accent.opacity(0.17)).frame(width: 1.5)
                                .padding(.leading, 5).padding(.vertical, 12).accessibilityHidden(true)
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(AdminSurface.background)
            .onAppear {
                if issue == .fallback { scroll.scrollTo(ComposerPanel.destination, anchor: .center) }
            }
            .onChange(of: draft.fallback != nil) { _, enabled in
                guard enabled else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                    scroll.scrollTo(ComposerPanel.destination, anchor: .center)
                }
            }
        }
    }

    private func routeHeading(_ title: String) -> some View {
        Text(verbatim: title)
            .font(AdminType.title3)
            .accessibilityAddTraits(.isHeader)
            .overlay(alignment: .leading) {
                if !typeSize.isAccessibilitySize {
                    Circle().fill(accent).frame(width: 10, height: 10)
                        .background(Circle().fill(AdminSurface.background).padding(-4))
                        .padding(.leading, -23)
                        .accessibilityHidden(true)
                }
            }
            .padding(.bottom, 10)
    }

    private var previewPanel: some View {
        List {
            Section {
                CampaignPreview(card: draft, data: photo, arabic: $arabic)
            }
            Section {
                NavigationLink {
                    destinationPanel.navigationTitle(bc("destination")).navigationBarTitleDisplayMode(.inline)
                } label: {
                    VStack(alignment: .leading, spacing: 12) {
                        routeSummary(bc("opens"), draft.action)
                        if let backup = draft.fallback {
                            routeSummary(bc("ifUnavailable"), backup)
                        }
                    }
                }
                NavigationLink {
                    schedulePanel.navigationTitle(bc("schedule")).navigationBarTitleDisplayMode(.inline)
                } label: {
                    previewLine(symbol: "calendar", title: bc("schedule"), value: scheduleSummary)
                }
            }
            if let issue {
                Section {
                    Button {
                        returnToIssue = true
                        panel = nil
                    } label: {
                        Label(nextAction(issue), systemImage: "exclamationmark.circle")
                            .font(AdminType.headline).frame(minHeight: 44)
                    }
                } header: { Text(bc("beforeSave")).font(AdminType.footnoteBold) }
            }
        }
        .listSectionSpacing(14)
        .scrollContentBackground(.hidden)
        .background(AdminSurface.background)
    }

    private func routeSummary(_ title: String, _ action: BannerAction) -> some View {
        let target = action.isValid && !store.missingTemplate(for: action) ? action.summary : bc("checkDestination")
        return previewLine(symbol: action.kind.symbol, title: title, value: target)
    }

    private func previewLine(symbol: String, title: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(accent).frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(AdminType.callout).foregroundStyle(AdminSurface.secondaryText)
                Text(verbatim: value).font(AdminType.headline).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(minHeight: 48)
        .accessibilityElement(children: .combine)
    }

    private var schedulePanel: some View {
        Form {
            if !draft.editable {
                Label(bc("futureStart"), systemImage: "calendar.badge.exclamationmark")
            } else if issue == .dates {
                Label(bc("checkDates"), systemImage: "info.circle")
            }
            scheduleSection
        }
    }

    @ViewBuilder private func settings(_ route: ComposerPanel) -> some View {
        switch route {
        case .preview: previewPanel
        case .destination: destinationPanel
        case .schedule: schedulePanel
        case .audience:
            Form {
                if let issue, [.languages, .versions, .audience].contains(issue) {
                    Label(issue.message, systemImage: "info.circle")
                }
                audienceSection
            }
            .scrollDismissesKeyboard(.interactively)
        case .order:
            Form {
                Section {
                    Stepper(bc("position") + "  \(draft.position)", value: $draft.position, in: 1...10000)
                    Stepper(bc("priority") + "  \(draft.priority)", value: $draft.priority, in: -10000...10000)
                } footer: { Text(bc("orderHint")) }
            }
        }
    }

    private var actionBar: some View {
        VStack(spacing: 8) {
            if busy || readingPhoto || refreshing || store.loading {
                ProgressView(bc(busy ? "savingDraft" : (readingPhoto ? "preparing" : "loading")))
                    .frame(minHeight: 52)
            } else if !store.access.edit || !store.access.view {
                Button { refreshing = true } label: {
                    Label(bc("refreshEditor"), systemImage: "lock").font(AdminType.headline).frame(minHeight: 44)
                }
            } else if store.failure != nil {
                Button { refreshing = true } label: {
                    Label(bc("refreshFirst"), systemImage: "arrow.clockwise")
                        .frame(minHeight: 44)
                }
            } else if !draft.editable {
                Label(bc("pauseFirst"), systemImage: "pause.circle")
            } else if focus != nil {
                let buttons = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 12))
                buttons {
                    Button(bc("doneEditing")) { focus = nil }.frame(minHeight: 44)
                    if !typeSize.isAccessibilitySize { Spacer() }
                    Button {
                        if let field = focus, let i = BannerCopy.Field.allCases.firstIndex(of: field),
                           i + 1 < BannerCopy.Field.allCases.count {
                            focus = BannerCopy.Field.allCases[i + 1]
                        } else { focus = nil }
                    } label: {
                        Label(bc("nextField"), systemImage: "chevron.down")
                    }
                    .frame(minHeight: 44)
                    .disabled(focus == .subtitle)
                }
                .font(AdminType.headline)
            } else if let issue {
                Text(bc("beforeSave")).font(AdminType.footnoteBold).foregroundStyle(AdminSurface.secondaryText)
                actionButton(nextAction(issue), symbol: issue == .artwork ? "photo.badge.plus" : "arrow.forward") {
                    resolve(issue)
                }
                .accessibilityIdentifier("campaign.resolve")
            } else {
                actionButton(bc("save"), symbol: "checkmark") { save() }
                    .accessibilityHint(bc("approval"))
                    .accessibilityIdentifier("campaign.save")
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 640)
        .padding(.horizontal, 18)
        .padding(.vertical, focus == nil ? 10 : 2)
        .frame(maxWidth: .infinity)
        .background(AdminSurface.surface)
        .overlay(alignment: .top) { Divider() }
    }

    private func actionButton(_ title: String, symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 8) {
                Text(title).fixedSize(horizontal: false, vertical: true)
                Image(systemName: symbol).font(.body.weight(.semibold)).accessibilityHidden(true)
            }
            .font(AdminType.headline)
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(AdminSurface.primary, in: RoundedRectangle(cornerRadius: 16))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func nextAction(_ issue: CampaignDraftIssue) -> String {
        switch issue {
        case .artwork: bc("choose")
        case .copy(let isArabic, let field): (isArabic ? "العربية" : "English") + " · " + bc(field.rawValue)
        case .destination: bc("fixDestination")
        case .fallback: bc("fixBackup")
        case .dates: draft.editable ? issue.message : bc("futureStart")
        case .languages, .versions, .audience: issue.message
        }
    }

    private func resolve(_ issue: CampaignDraftIssue) {
        switch issue {
        case .artwork: chooseImage()
        case .copy(let isArabic, let field):
            arabic = isArabic
            requestedField = field
        case .destination, .fallback: open(.destination)
        case .dates: open(.schedule)
        case .versions, .audience, .languages: open(.audience)
        }
    }

    private func reveal(_ field: BannerCopy.Field, in proxy: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            proxy.scrollTo(field, anchor: .center)
        }
    }

    private func save() {
        guard !busy, !readingPhoto, draft.editable, issue == nil, store.access.edit, !store.loading else { return }
        let command = CampaignCommand.save(draft, photo)
        let owner = store.access.uid
        saveTask = Task { @MainActor in
            defer { saveTask = nil }
            guard !Task.isCancelled, store.access.uid == owner else { return }
            do {
                try await store.perform(command)
                guard !Task.isCancelled, store.access.uid == owner else { return }
                if let resumedID, store.unfinished?.draft.id == resumedID { store.unfinished = nil }
                if let afterSave { afterSave() } else { dismiss() }
            } catch {
                if !Task.isCancelled, store.access.uid == owner {
                    if CampaignProblem.isConflict(error) {
                        await store.refresh()
                        if !Task.isCancelled && store.access.uid == owner { conflict = true }
                    } else { failure = CampaignProblem.message(error) }
                }
            }
        }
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
                .environment(\.layoutDirection, .leftToRight)
            TextField(bc("maxVersion"), text: $draft.maxVersion)
                .environment(\.layoutDirection, .leftToRight)
        } header: { Text(bc("audience")) } footer: { Text(bc("audienceHint")) }
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
    }
}

private extension CampaignStore {
    func missingTemplate(for action: BannerAction) -> Bool {
        guard action.kind == .whatsapp, let settings else { return false }
        return !settings.templates.contains { $0.key == action.template }
    }
}

private extension BannerDestination {
    var symbol: String {
        switch self {
        case .ad: "megaphone"
        case .product: "shippingbox"
        case .accessory: "bag"
        case .category: "square.grid.2x2"
        case .collection: "square.stack"
        case .service: "pawprint"
        case .screen: "iphone"
        case .whatsapp: "message"
        case .web: "globe"
        case .appLink: "link"
        }
    }
}

private struct CampaignDestinationFields: View {
    @ObservedObject var store: CampaignStore
    @Binding var action: BannerAction
    @Binding var previous: [BannerDestination: BannerAction]
    let alternative: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var checkTask: Task<Void, Never>?
    @State private var result: String?
    @State private var passed = false
    @AccessibilityFocusState private var readingResult: Bool
    @FocusState private var typing: String?

    private var canCheck: Bool {
        action.isValid && !store.missingTemplate(for: action) && store.access.view && store.access.edit &&
            !store.loading && !store.saving && store.failure == nil
    }
    private var prefix: String { alternative ? "campaign.backup" : "campaign.primary" }
    private var label: String { bc(alternative ? "fallback" : "destination") }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Menu {
                    Section(bc("inApp")) {
                        choice(.screen)
                        choice(.service)
                        choice(.ad)
                    }
                    Section(bc("marketplace")) {
                        choice(.product)
                        choice(.accessory)
                        choice(.category)
                        choice(.collection)
                    }
                    Section(bc("external")) {
                        choice(.web)
                        choice(.appLink)
                        choice(.whatsapp)
                    }
                } label: {
                    selector(title: bc("type"), value: action.kind.title, symbol: action.kind.symbol)
                }
                .accessibilityLabel(label + ", " + bc("type"))
                .accessibilityValue(action.kind.title)
                .accessibilityIdentifier(prefix + ".type")
                Divider()
                fields
                check
            }
            .padding(.horizontal, 16)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            if let hint {
                Text(verbatim: hint)
                    .font(AdminType.footnote).foregroundStyle(AdminSurface.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .toolbar {
            if typing != nil {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button { typing = nil } label: { Text(bc("doneEditing")).font(AdminType.headline) }
                }
            }
        }
        .onChange(of: action) { _, _ in cancelCheck() }
        .onChange(of: store.access) { _, _ in cancelCheck() }
        .onChange(of: store.refreshID) { _, _ in cancelCheck() }
        .onDisappear { cancelCheck() }
    }

    private var hint: String? {
        switch action.kind {
        case .screen: return action.screen == "offers" ? bc("offersCondition") : nil
        case .web, .appLink:
            return [bc("domainsHint"), store.settings?.domains ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        case .whatsapp: return bc("phoneHint")
        default: return bc("targetHint")
        }
    }

    private func choice(_ kind: BannerDestination) -> some View {
        Button {
            guard action.kind != kind else { return }
            typing = nil
            previous[action.kind] = action
            var next = previous[kind] ?? BannerAction()
            next.kind = kind
            action = next
        } label: {
            Label(kind.title, systemImage: action.kind == kind ? "checkmark" : kind.symbol)
        }
    }

    private func selector(title: String, value: String, symbol: String? = nil) -> some View {
        HStack(spacing: 10) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Text(verbatim: title).font(AdminType.headline).foregroundStyle(AdminSurface.primaryText)
                    .layoutPriority(1)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                HStack(spacing: 6) {
                    if let symbol { Image(systemName: symbol).accessibilityHidden(true) }
                    Text(verbatim: value).font(AdminType.body)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).accessibilityHidden(true)
        }
        .foregroundStyle(Color(uiColor: .ppAccentText))
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: 54)
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }

    private var check: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                typing = nil
                let submitted = action
                result = nil
                checkTask = Task { @MainActor in
                    defer { if !Task.isCancelled { checkTask = nil } }
                    do {
                        let response = try await store.test(submitted)
                        guard !Task.isCancelled, action == submitted else { return }
                        passed = response.eligible
                        result = response.message
                    } catch {
                        guard !Task.isCancelled, action == submitted else { return }
                        passed = false
                        result = CampaignProblem.message(error)
                    }
                    readingResult = true
                }
            } label: {
                HStack {
                    if checkTask != nil {
                        ProgressView().controlSize(.small)
                        Text(bc("checking"))
                    } else {
                        Label(bc(result == nil ? "test" : "checkAgain"),
                              systemImage: result == nil ? "scope" : "arrow.clockwise")
                    }
                }
                .font(AdminType.headline)
                .foregroundStyle(canCheck ? Color(uiColor: .ppAccentText) : AdminSurface.secondaryText)
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.vertical, 3)
                .background(Color(uiColor: .ppAccentText).opacity(canCheck ? 0.09 : 0.035),
                            in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(prefix + ".check")
            .disabled(checkTask != nil || !canCheck)
            if let result {
                Label(result, systemImage: passed ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .font(AdminType.calloutBold).foregroundStyle(passed ? AdminSurface.primaryText : AdminSurface.danger)
                    .accessibilityFocused($readingResult)
            }
        }
        .padding(.top, 10).padding(.bottom, 16)
    }

    private func cancelCheck() {
        checkTask?.cancel()
        checkTask = nil
        result = nil
        readingResult = false
    }

    private func input(_ key: String, value: Binding<String>, keyboard: UIKeyboardType) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(bc(key)).font(AdminType.footnoteBold).foregroundStyle(AdminSurface.secondaryText)
            TextField(bc(key), text: value, axis: .vertical)
                .font(AdminType.body).keyboardType(keyboard).environment(\.layoutDirection, .leftToRight)
                .focused($typing, equals: key)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.horizontal, 12).padding(.vertical, 4)
                .background(AdminSurface.background, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel(label + ", " + bc(key))
                .accessibilityIdentifier(prefix + "." + key)
        }
        .padding(.top, 12)
    }

    @ViewBuilder private var fields: some View {
        switch action.kind {
        case .screen:
            Menu {
                ForEach(BannerDestination.screens, id: \.self) { screen in
                    Button { action.screen = screen } label: {
                        if screen == action.screen { Label(bc(screen), systemImage: "checkmark") }
                        else { Text(bc(screen)) }
                    }
                }
            } label: {
                selector(title: bc("screenName"), value: BannerDestination.screens.contains(action.screen)
                         ? bc(action.screen) : bc("chooseScreen"))
            }
            .accessibilityIdentifier(prefix + ".screen")
        case .web, .appLink:
            input(action.kind == .web ? "web" : "appLink", value: $action.url, keyboard: .URL)
            if action.kind == .appLink { input("backupURL", value: $action.backupURL, keyboard: .URL) }
        case .whatsapp:
            input("phone", value: $action.phone, keyboard: .phonePad)
            let choices = store.settings?.templates ?? []
            Menu {
                Button(bc("chooseTemplate")) { action.template = "" }
                ForEach(choices) { item in
                    Button { action.template = item.key } label: {
                        if action.template == item.key { Label(item.key, systemImage: "checkmark") }
                        else { Text(verbatim: item.key) }
                    }
                }
            } label: {
                selector(title: bc("template"), value: action.template.isEmpty ? bc("chooseTemplate") : action.template)
            }
            if store.missingTemplate(for: action) {
                Label(bc("templateUnavailable"), systemImage: "exclamationmark.circle")
                    .font(AdminType.callout).foregroundStyle(AdminSurface.danger)
            }
            if let item = choices.first(where: { $0.key == action.template }) {
                Text(verbatim: item.text).font(AdminType.body).foregroundStyle(AdminSurface.secondaryText)
            }
        default:
            input("target", value: $action.target, keyboard: .asciiCapable)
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
