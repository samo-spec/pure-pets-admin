// Campaign Studio • entry points and campaign library
import SwiftUI

@objc public final class PPAdminCampaignHostingController: UIViewController {
    public override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: AdminBannersView { [weak self] in
            guard let self else { return }
            PPAdminNavigationFallback.popOrDismiss(from: self)
        })
        addChild(host)
        view.addSubview(host.view)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.didMove(toParent: self)
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
    }
}

private struct ExistingBannerGroups: UIViewControllerRepresentable {
    let requestDraft: ((String, String) -> Void)?

    func makeUIViewController(context: Context) -> UINavigationController {
        UINavigationController(rootViewController: PPBannersListVC())
    }
    func updateUIViewController(_ controller: UINavigationController, context: Context) {
        (controller.viewControllers.first as? PPBannersListVC)?.onHomeDraftRequested = requestDraft
    }
}

private enum CampaignSheet: Identifiable {
    case create(BannerCampaign), settings(BannerSettings), order([BannerCampaign]), imports(CampaignImportSource?), sources, resume(CampaignWork)
    var id: Int {
        switch self {
        case .create: 0
        case .settings: 1
        case .order: 2
        case .resume: 5
        case .imports: 3
        case .sources: 4
        }
    }
}

struct AdminBannersView: View {
    var onDismiss: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @StateObject private var store = CampaignStore()
    @State private var query = ""
    @State private var filter: BannerPhase?
    @State private var sheet: CampaignSheet?
    @State private var groups = false
    @State private var pendingImport: CampaignImportSource?
    @State private var path: [String] = []

    var body: some View {
        NavigationStack(path: $path) {
            TimelineView(.periodic(from: Date(), by: 30)) { time in
                library(time.date)
            }
            .navigationTitle(bc("banners"))
            .navigationDestination(for: String.self) { id in
                CampaignReview(store: store, id: id)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(bc("close")) { if let onDismiss { onDismiss() } else { dismiss() } }
                }
                if store.access.view {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Menu {
                            if store.access.settings, let config = store.settings {
                                Button(bc("settings"), systemImage: "slider.horizontal.3") { sheet = .settings(config) }
                            }
                            if store.access.publish {
                                Button(bc("order"), systemImage: "arrow.up.arrow.down") {
                                    sheet = .order(orderable)
                                }.disabled(store.partial || !(2...450).contains(orderable.count))
                            }
                            Button(bc("refresh"), systemImage: "arrow.clockwise") { Task { await store.refresh() } }
                        } label: { Label(bc("options"), systemImage: "ellipsis.circle") }
                        .disabled(store.loading || store.saving)
                        if store.access.edit && (!store.cards.isEmpty || store.partial) {
                            Button {
                                if store.access.groups { sheet = .sources }
                                else { newDraft() }
                            } label: {
                                Label(bc(store.access.groups ? "startDraft" : "new"), systemImage: "plus")
                            }
                            .disabled(!canStartDraft)
                            .accessibilityIdentifier("campaign.new")
                        }
                    }
                }
            }
        }
        .tint(AdminSurface.primary)
        .sheet(item: $sheet) { item in
            NavigationStack {
                switch item {
                case .create(let card): CampaignComposer(store: store, initial: card)
                case .resume(let work): CampaignComposer(store: store, initial: work.initial, work: work)
                case .order(let items): CampaignOrder(store: store, initial: items)
                case .settings(let config): CampaignPreferences(store: store, initial: config)
                case .imports(let source): CampaignImport(store: store, source: source)
                case .sources: sourcePicker
                }
            }
            .interactiveDismissDisabled(store.saving)
        }
        .fullScreenCover(isPresented: $groups, onDismiss: {
            defer { pendingImport = nil }
            guard let source = pendingImport, source.owner == store.access.uid,
                  store.access.groups, canStartDraft else { return }
            sheet = .imports(source)
        }) {
            ExistingBannerGroups(requestDraft: store.access.groups && canStartDraft ? requestDraft : nil)
                .ignoresSafeArea()
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .onAppear { store.start() }
        .onDisappear { if !groups { store.stop() } }
        .onChange(of: store.access) { old, rights in
            guard old.uid != "" && old != rights else { return }
            if old.uid != rights.uid || !rights.view {
                clearFilters()
                path.removeAll()
                sheet = nil
            } else {
                // Keep work in progress when only unrelated grants change.
                switch sheet {
                case .create, .resume: if !rights.edit { sheet = nil }
                case .imports, .sources: if !rights.edit || !rights.groups { sheet = nil }
                case .order: if !rights.publish { sheet = nil }
                case .settings: if !rights.settings { sheet = nil }
                case nil: break
                }
            }
            if old.uid != rights.uid || !rights.groups { pendingImport = nil; groups = false }
        }
        .onChange(of: store.cards.isEmpty) { _, empty in
            if empty { clearFilters() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            if !store.loading && !store.saving { Task { await store.refresh() } }
        }
        .alert(bc("banners"), isPresented: Binding(get: { store.notice != nil && !store.saving },
                                                 set: { if !$0 { store.notice = nil } })) {
            Button(bc("ok")) { store.notice = nil }
        } message: { Text(store.notice ?? "") }
    }

    private var orderable: [BannerCampaign] { store.cards.filter { $0.status != .archived } }

    private var canStartDraft: Bool {
        store.access.edit && !store.loading && !store.saving && store.failure == nil
    }

    private func requestDraft(group: String, banner: String) {
        guard groups, store.access.groups, canStartDraft else { return }
        pendingImport = CampaignImportSource(owner: store.access.uid, group: group, banner: banner)
        groups = false
    }

    private func newDraft() {
        guard canStartDraft else { return }
        var card = BannerCampaign()
        card.position = store.nextPosition
        sheet = .create(card)
    }

    private func clearFilters() {
        query = ""
        filter = nil
    }

    private var sourcePicker: some View {
        List { draftActions(illustrated: false) }
            .listStyle(.plain)
            .tint(Color(uiColor: .ppAccentText))
            .navigationTitle(bc("startDraft"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(bc("close")) { sheet = nil }
                }
            }
            .presentationDetents(typeSize >= .xxLarge ? [.large] : [.height(280), .large])
            .presentationDragIndicator(.visible)
    }

    @ViewBuilder
    private func draftActions(illustrated: Bool) -> some View {
        Button(action: newDraft) {
            CampaignActionLabel(title: bc("new"), detail: bc("newHint"),
                                symbol: "plus", artwork: illustrated ? "CampaignNewDraft" : nil)
        }
        .disabled(!canStartDraft)
        .accessibilityIdentifier(illustrated ? "campaign.new" : "campaign.blank")

        if store.access.edit && store.access.groups {
            Button { sheet = .imports(nil) } label: {
                CampaignActionLabel(title: bc("import"), detail: bc("copyHint"),
                                    symbol: "doc.on.doc", artwork: illustrated ? "CampaignCopyDraft" : nil)
            }
            .disabled(!canStartDraft)
            .accessibilityIdentifier("campaign.import")
        }
    }

    private func library(_ now: Date) -> some View {
        let search = query.bcTrim
        let rows = store.cards.filter { card in
            (filter == nil || filter == card.phase(at: now)) && (search.isEmpty ||
                [card.ar.title, card.en.title, card.id, card.action.summary].contains {
                    $0.localizedCaseInsensitiveContains(search)
                })
        }
        return List {
            if let error = store.failure {
                recovery(error)
            } else if store.loading && store.cards.isEmpty {
                ProgressView(bc("loading"))
                    .frame(maxWidth: .infinity, minHeight: 72)
                    .listRowBackground(Color.clear)
            }

            if store.access.view {
                if !store.loading && store.failure == nil {
                    libraryNotices
                }
                // A filter can hide every row. Keep the controls until the actual library is empty.
                if !store.cards.isEmpty {
                    populatedLibrary(rows, now: now)
                } else if !store.loading && store.failure == nil && !store.partial {
                    emptyLibrary
                }
            }

            // Legacy groups have their own permission, independent of Marketplace access.
            if store.access.groups && (!store.access.view || store.cards.isEmpty) {
                Section {
                    Button { groups = true } label: {
                        CampaignActionLabel(title: bc("groups"), detail: bc("groupsHint"),
                                            symbol: "rectangle.stack", artwork: nil)
                    }
                    .accessibilityIdentifier("campaign.groups")
                } header: {
                    if !store.access.view {
                        Text(bc("groupsOnly")).font(.subheadline).textCase(nil)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .tint(Color(uiColor: .ppAccentText))
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await store.refresh() }
    }

    @ViewBuilder
    private var libraryNotices: some View {
        if let work = store.unfinished, store.access.edit, work.owner == store.access.uid {
            Section {
                Button { sheet = .resume(work) } label: {
                    Label(bc("resumeDraft"), systemImage: "pencil.line")
                }
            } footer: { Text(bc("privateHint")) }
        }
        if let settings = store.settings, !settings.enabled {
            Section {
                Label(bc("disabled"), systemImage: "eye.slash")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if store.access.settings {
                    Button(bc("settings"), systemImage: "slider.horizontal.3") { sheet = .settings(settings) }
                        .disabled(store.saving)
                }
            }
        }
        if store.access.publish && !store.partial && orderable.count > 450 {
            Section { Text(bc("orderLimit")).font(.subheadline) }
        }
        if store.partial || store.settings == nil {
            Section {
                if store.partial { Text(bc("limited")) }
                if store.settings == nil { Text(bc("settingsMissing")) }
                retryButton
            }
            .font(.subheadline)
        }
    }

    private var retryButton: some View {
        Button(bc("retry"), systemImage: "arrow.clockwise") { Task { await store.refresh() } }
            .disabled(store.loading || store.saving)
            .accessibilityIdentifier("campaign.retry")
    }

    private func recovery(_ error: String) -> some View {
        Section {
            Label(error, systemImage: "exclamationmark.circle").font(.subheadline)
            retryButton
        } footer: {
            if !store.access.view && !store.access.groups {
                Text(bc("accessHelp"))
            }
        }
    }

    @ViewBuilder
    private var emptyLibrary: some View {
        Section {
            HStack(spacing: 16) {
                if !typeSize.isAccessibilitySize {
                    Image(systemName: "photo").font(.title2).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(bc("empty")).font(.headline)
                    Text(bc(store.access.edit ? "startHint" : "readOnlyHint"))
                        .font(.body).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 9)
            .accessibilityElement(children: .combine)
        } header: {
            sectionTitle(bc("marketplace"))
        }
        if store.access.edit {
            Section {
                draftActions(illustrated: true)
            } header: {
                sectionTitle(bc("startDraft"))
            }
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.title3.bold())
            .foregroundStyle(AdminSurface.primaryText)
            .textCase(nil)
            .listRowInsets(EdgeInsets())
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func populatedLibrary(_ rows: [BannerCampaign], now: Date) -> some View {
        Section {
            CampaignLibraryControls(query: $query, filter: $filter, canManageGroups: store.access.groups) {
                groups = true
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
        .listSectionSpacing(12)

        Section {
            if rows.isEmpty {
                ContentUnavailableView {
                    Label(bc("noResults"), systemImage: "magnifyingglass")
                } description: {
                    Text(bc("searchHint"))
                } actions: {
                    Button(bc("clearFilters"), action: clearFilters)
                        .accessibilityIdentifier("campaign.clearFilters")
                }
            }
            ForEach(rows) { card in
                NavigationLink(value: card.id) { CampaignRow(card: card, now: now, inLibrary: true) }
                    .accessibilityIdentifier("campaign.row." + card.id)
            }
        }
    }
}

private struct CampaignActionLabel: View {
    let title: String
    let detail: String
    let symbol: String
    let artwork: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 14) {
            if !typeSize.isAccessibilitySize {
                icon.accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline).foregroundStyle(AdminSurface.primaryText)
                Text(detail).font(.subheadline).foregroundStyle(AdminSurface.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var icon: some View {
        if let artwork {
            Image(artwork)
                .resizable().scaledToFit()
                .frame(width: 62, height: 62, alignment: .bottom)
                .background((symbol == "plus" ? Color.orange : AdminSurface.primary).opacity(0.16))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 21, height: 21)
                        .background(AdminSurface.primary, in: Circle())
                        .overlay(Circle().strokeBorder(Color(uiColor: .secondarySystemGroupedBackground), lineWidth: 1.5))
                }
        } else {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Color(uiColor: .ppAccentText))
                .frame(width: 44, height: 44)
                .background(AdminSurface.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 13))
        }
    }
}

private struct CampaignLibraryControls: View {
    @Binding var query: String
    @Binding var filter: BannerPhase?
    let canManageGroups: Bool
    let openGroups: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var inlineWidth: CGFloat = 344
    @State private var availableWidth: CGFloat = .infinity
    @FocusState private var searching: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let header = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                : AnyLayout(HStackLayout(spacing: 10))
            header {
                Text(bc("marketplace"))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if canManageGroups {
                    Button(action: openGroups) {
                        Label(bc("groups"), systemImage: "rectangle.stack")
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                    }
                    .accessibilityHint(bc("groupsHint"))
                    .accessibilityIdentifier("campaign.groups")
                }
            }
            // Keep one field alive across width changes, regardless of the query's length.
            let controls = typeSize.isAccessibilitySize || availableWidth < inlineWidth
                ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 10))
            controls {
                searchField
                statusMenu.layoutPriority(1)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { availableWidth = $0 }
        .buttonStyle(.borderless)
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(bc("search"), text: $query, prompt: Text(bc("search")).foregroundStyle(AdminSurface.secondaryText))
                .textFieldStyle(.plain)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($searching)
                .onSubmit { searching = false }
                .frame(maxWidth: .infinity, minHeight: 46)
                .accessibilityLabel(bc("search"))
                .accessibilityIdentifier("campaign.search")
            if !query.isEmpty {
                Button {
                    query = ""
                    searching = true
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(bc("clearSearch"))
            }
        }
        .font(.callout)
        .padding(.leading, 12)
        .padding(.trailing, query.isEmpty ? 12 : 0)
        .frame(minHeight: 46)
        .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 14))
        .contentShape(Rectangle())
        .onTapGesture { searching = true }
    }

    private var statusMenu: some View {
        Menu {
            Picker(bc("filter"), selection: $filter) {
                Text(bc("all")).tag(BannerPhase?.none)
                ForEach(BannerPhase.allCases) { phase in
                    Text(phase.title).tag(Optional(phase))
                }
            }
            .pickerStyle(.inline)
        } label: {
            Label(filter?.title ?? bc("filter"), systemImage: "line.3.horizontal.decrease")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 12)
                .frame(minHeight: 46)
                .background(AdminSurface.primarySoft, in: RoundedRectangle(cornerRadius: 14))
        }
        .accessibilityLabel(bc("filter"))
        .accessibilityValue(filter?.title ?? bc("all"))
        .accessibilityIdentifier("campaign.filter")
    }
}

struct CampaignRow: View {
    let card: BannerCampaign
    let now: Date
    var inLibrary = false
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    private func phaseColor(_ phase: BannerPhase) -> Color {
        if contrast == .increased { return .primary }
        // The success and warning fills need deeper shades for small text on white.
        switch phase {
        case .live:
            return scheme == .dark ? AdminSurface.emerald : Color(red: 0.01, green: 0.39, blue: 0.27)
        case .scheduled:
            return scheme == .dark
                ? Color(red: 0.65, green: 0.75, blue: 1)
                : Color(red: 0.15, green: 0.31, blue: 0.58)
        case .draft: return Color(uiColor: .ppAccentText)
        case .paused:
            return scheme == .dark ? AdminSurface.amber : Color(red: 0.53, green: 0.29, blue: 0.03)
        case .expired, .archived: return AdminSurface.secondaryText
        }
    }

    var body: some View {
        let phase = card.phase(at: now)
        HStack(spacing: 14) {
            if !size.isAccessibilitySize {
                CampaignArtwork(url: card.imageURL, data: nil)
                    .frame(width: inLibrary ? 94 : 88).clipShape(RoundedRectangle(cornerRadius: 9))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 5) {
                if inLibrary {
                    Label(phase.title, systemImage: phase.symbol)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(phaseColor(phase))
                }
                Text(card.title).font(.headline).lineLimit(size.isAccessibilitySize ? nil : 2)
                if !inLibrary {
                    Label(phase.title, systemImage: phase.symbol)
                        .font(.subheadline)
                        .foregroundStyle(phase == .live ? AdminSurface.primary : Color.secondary)
                }
                Group {
                    if phase == .scheduled, let start = card.starts {
                        Text(start, format: .dateTime.day().month().hour().minute())
                    } else {
                        Text(card.action.kind.title)
                    }
                }
                .font(inLibrary ? .footnote : .caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, inLibrary ? 7 : 5)
        .accessibilityElement(children: .combine)
    }
}

struct CampaignArtwork: View {
    let url: URL?
    let data: Data?
    var failed: ((URL) -> Void)? = nil

    var body: some View {
        Color(uiColor: .tertiarySystemFill).aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                if let data, let image = UIImage(data: data) {
                    Image(uiImage: image).resizable().scaledToFit()
                } else if let url {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image): image.resizable().scaledToFit()
                        case .failure:
                            Image(systemName: "photo.badge.exclamationmark").accessibilityLabel(bc("imageMissing"))
                                .onAppear { failed?(url) }
                        default: ProgressView()
                        }
                    }.id(url)
                } else {
                    Image(systemName: "photo").foregroundStyle(.secondary).accessibilityLabel(bc("imageMissing"))
                }
            }.clipped()
    }
}

struct CampaignPreview: View {
    let card: BannerCampaign
    let data: Data?
    @Binding var arabic: Bool
    var delivery: CampaignDelivery? = nil
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.colorScheme) private var scheme
    @State private var failedURL: URL?
    @State private var showTranscript = false

    private var copy: BannerCopy { arabic ? card.ar : card.en }
    private var action: BannerAction {
        delivery?.usedFallback == true ? (card.fallback ?? card.action) : card.action
    }
    private var hasArtwork: Bool {
        data != nil || (card.imageURL != nil && card.imageURL != failedURL && delivery?.mediaReady != false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            let languages = size.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
            languages {
                language(true)
                language(false)
            }
            .padding(3)
            .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 16))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(bc("language"))
            if !(delivery?.locales ?? card.locales).contains(arabic ? "ar" : "en") {
                Label(bc("omitted"), systemImage: "eye.slash")
                    .font(AdminType.calloutBold).foregroundStyle(AdminSurface.secondaryText)
            }
            postcard
            if let failedURL, failedURL == card.imageURL, data == nil, delivery?.mediaReady != false {
                Button { self.failedURL = nil } label: {
                    Label(bc("retryImage"), systemImage: "arrow.clockwise")
                        .font(AdminType.headline).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("campaign.preview.retryArtwork")
            }
            if !copy.spokenSummary.isEmpty {
                DisclosureGroup(isExpanded: $showTranscript) {
                    Text(verbatim: copy.spokenSummary)
                        .font(AdminType.body)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight)
                        .padding(.bottom, 14)
                        .textSelection(.enabled)
                } label: {
                    Label(bc("spokenPreview"), systemImage: "speaker.wave.2")
                        .font(AdminType.headline).frame(minHeight: 48)
                }
                .padding(.horizontal, 16)
                .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private func language(_ isArabic: Bool) -> some View {
        let selected = arabic == isArabic
        return Button {
            arabic = isArabic
        } label: {
            HStack(spacing: 6) {
                if selected { Image(systemName: "checkmark").font(.footnote.bold()).accessibilityHidden(true) }
                Text(bc(isArabic ? "nameArabic" : "nameEnglish"))
                    .font(selected ? AdminType.headline : AdminType.body)
            }
            .foregroundStyle(selected ? AdminSurface.primaryText : AdminSurface.secondaryText)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(selected ? AdminSurface.surface : Color.clear, in: RoundedRectangle(cornerRadius: 13))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(isArabic ? "campaign.preview.ar" : "campaign.preview.en")
    }

    private var previewLabel: String {
        var parts = [copy.spokenSummary.isEmpty ? bc("preview") : copy.spokenSummary]
        if !hasArtwork { parts.append(bc("imageMissing")) }
        if copy.title.bcTrim.isEmpty || copy.cta.bcTrim.isEmpty { parts.append(bc("incompletePreview")) }
        return parts.joined(separator: ". ")
    }

    // Keep navigation passive. Only the customer app can authorize a live tap.
    private var postcard: some View {
        let horizontal = hasArtwork && widthClass == .regular && !size.isAccessibilitySize
        let layout = horizontal ? AnyLayout(HStackLayout(spacing: 0))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
        return layout {
            if hasArtwork {
                CampaignArtwork(url: card.imageURL, data: data, failed: { failedURL = $0 })
                    .frame(minWidth: 0, maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            caption
        }
        .padding(horizontal ? 8 : 0)
        .background {
            ZStack {
                AdminSurface.surface
                AdminSurface.primary.opacity(scheme == .dark ? 0.06 : 0.025)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: previewLabel))
        .accessibilityIdentifier("campaign.preview.card")
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !hasArtwork {
                Label(bc("imageMissing"), systemImage: "photo")
                    .font(AdminType.footnote).foregroundStyle(AdminSurface.secondaryText).padding(.bottom, 8)
            }
            if !copy.eyebrow.bcTrim.isEmpty {
                Text(verbatim: copy.eyebrow.bcTrim).font(AdminType.subheadlineBold)
                    .foregroundStyle(Color(uiColor: .ppAccentText))
            }
            if !copy.title.bcTrim.isEmpty {
                Text(verbatim: copy.title.bcTrim).font(.custom("Beiruti-Bold", size: 28, relativeTo: .title))
                    .foregroundStyle(AdminSurface.primaryText)
            }
            if !copy.subtitle.bcTrim.isEmpty {
                Text(verbatim: copy.subtitle.bcTrim).font(AdminType.body).foregroundStyle(AdminSurface.secondaryText)
            }
            if !copy.cta.bcTrim.isEmpty {
                HStack(spacing: 8) {
                    Text(verbatim: copy.cta.bcTrim)
                    Image(systemName: [.web, .whatsapp, .appLink].contains(action.kind) ? "arrow.up.forward" : "arrow.forward")
                        .font(.body.weight(.semibold))
                }
                .font(.custom("Beiruti-Bold", size: 18, relativeTo: .headline))
                .foregroundStyle(.white)
                .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 44)
                .background(AdminSurface.primary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.top, 8)
            }
            if copy.title.bcTrim.isEmpty || copy.cta.bcTrim.isEmpty {
                Label(bc("incompletePreview"), systemImage: "pencil")
                    .font(AdminType.callout).foregroundStyle(AdminSurface.secondaryText)
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 12)
    }
}
