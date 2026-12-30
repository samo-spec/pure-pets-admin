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
    func makeUIViewController(context: Context) -> UINavigationController {
        UINavigationController(rootViewController: PPBannersListVC())
    }
    func updateUIViewController(_ controller: UINavigationController, context: Context) {}
}

private enum CampaignSheet: Identifiable {
    case create(BannerCampaign), settings(BannerSettings), order([BannerCampaign]), imports
    var id: Int {
        switch self {
        case .create: 0
        case .settings: 1
        case .order: 2
        case .imports: 3
        }
    }
}

struct AdminBannersView: View {
    var onDismiss: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @StateObject private var store = CampaignStore()
    @State private var query = ""
    @State private var filter: BannerPhase?
    @State private var sheet: CampaignSheet?
    @State private var groups = false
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
                                }.disabled(store.partial || orderable.count < 2)
                            }
                            if store.access.groups && store.access.edit {
                                Button(bc("import"), systemImage: "square.and.arrow.down") { sheet = .imports }
                            }
                            Button(bc("refresh"), systemImage: "arrow.clockwise") { Task { await store.refresh() } }
                        } label: { Label(bc("options"), systemImage: "ellipsis.circle") }
                        .disabled(store.loading || store.saving)
                        if store.access.edit {
                            Button {
                                var card = BannerCampaign()
                                card.position = orderable.count + 1
                                sheet = .create(card)
                            } label: { Label(bc("new"), systemImage: "plus") }
                            .disabled(store.failure != nil || store.loading || store.saving)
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
                case .order(let items): CampaignOrder(store: store, initial: items)
                case .settings(let config): CampaignPreferences(store: store, initial: config)
                case .imports: CampaignImport(store: store)
                }
            }
            .interactiveDismissDisabled(store.saving)
        }
        .fullScreenCover(isPresented: $groups) { ExistingBannerGroups().ignoresSafeArea() }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .onAppear { store.start() }
        .onDisappear { if !groups { store.stop() } }
        .onChange(of: store.access) { old, rights in
            guard old.uid != "" && old != rights else { return }
            path.removeAll()
            sheet = nil
            if !rights.groups { groups = false }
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

    @ViewBuilder
    private func library(_ now: Date) -> some View {
        let rows = store.cards.filter { card in
            (filter == nil || filter == card.phase(at: now)) && (query.bcTrim.isEmpty ||
                [card.ar.title, card.en.title, card.id, card.action.summary].contains {
                    $0.localizedCaseInsensitiveContains(query.bcTrim)
                })
        }
        List {
            if let error = store.failure {
                Section {
                    Text(error)
                    Button(bc("retry")) { Task { await store.refresh() } }
                }
            }
            if store.loading && store.cards.isEmpty {
                ProgressView(bc("loading")).frame(maxWidth: .infinity).listRowBackground(Color.clear)
            }
            if store.access.view {
                Section {
                    if let config = store.settings {
                        if !config.enabled { Label(bc("disabled"), systemImage: "eye.slash").font(.subheadline) }
                    } else if !store.loading {
                        Text(bc("settingsMissing")).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Picker(bc("filter"), selection: $filter) {
                        Text(bc("all")).tag(BannerPhase?.none)
                        ForEach(BannerPhase.allCases) { phase in
                            Text(phase.title).tag(Optional(phase))
                        }
                    }
                    .accessibilityIdentifier("campaign.filter")
                    if rows.isEmpty && !store.loading && store.failure == nil {
                        ContentUnavailableView(store.cards.isEmpty ? bc("empty") : bc("noResults"),
                            systemImage: "photo.on.rectangle", description: Text(store.cards.isEmpty && store.access.edit
                                ? bc("startHint") : bc("searchHint")))
                    }
                    ForEach(rows) { card in
                        NavigationLink(value: card.id) { CampaignRow(card: card, now: now) }
                            .accessibilityIdentifier("campaign.row." + card.id)
                    }
                } header: { Text(bc("marketplace")) } footer: {
                    if store.partial { Text(bc("limited")) }
                }
            }
            if store.access.groups {
                Section {
                    Button { groups = true } label: {
                        Label(bc("groups"), systemImage: "rectangle.stack")
                    }.accessibilityIdentifier("campaign.groups")
                } footer: { Text(bc("groupsHint")) }
            }
        }
        .searchable(text: $query, prompt: bc("search"))
        .refreshable { await store.refresh() }
    }
}

struct CampaignRow: View {
    let card: BannerCampaign
    let now: Date
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        HStack(spacing: 14) {
            if !size.isAccessibilitySize {
                CampaignArtwork(url: card.imageURL, data: nil)
                    .frame(width: 88).clipShape(RoundedRectangle(cornerRadius: 9))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(card.title).font(.headline).lineLimit(size.isAccessibilitySize ? nil : 2)
                let phase = card.phase(at: now)
                Label(phase.title, systemImage: phase.symbol)
                    .font(.subheadline)
                    .foregroundStyle(phase == .live ? AdminSurface.primary : Color.secondary)
                if phase == .scheduled, let start = card.starts {
                    Text(start, format: .dateTime.day().month().hour().minute()).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(card.action.kind.title).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }
}

struct CampaignArtwork: View {
    let url: URL?
    let data: Data?

    var body: some View {
        Color(uiColor: .tertiarySystemFill).aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                if let data, let image = UIImage(data: data) {
                    Image(uiImage: image).resizable().scaledToFit()
                } else if let url {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image): image.resizable().scaledToFit()
                        case .failure: Image(systemName: "photo.badge.exclamationmark").accessibilityLabel(bc("imageMissing"))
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
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let copy = arabic ? card.ar : card.en
        Picker(bc("language"), selection: $arabic) {
            Text("العربية").tag(true)
            Text("English").tag(false)
        }.pickerStyle(.segmented)
        let horizontal = widthClass == .regular && !size.isAccessibilitySize
        let layout = horizontal
            ? AnyLayout(HStackLayout(spacing: 0))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
        layout {
            CampaignArtwork(url: card.imageURL, data: data)
                .accessibilityLabel(copy.alt.isEmpty ? bc("artwork") : copy.alt)
            VStack(alignment: .leading, spacing: 6) {
                if !copy.eyebrow.isEmpty { Text(copy.eyebrow).font(.footnote).foregroundStyle(.secondary) }
                Text(copy.title.isEmpty ? bc("title") : copy.title).font(.title2.bold())
                if !copy.subtitle.isEmpty { Text(copy.subtitle).font(.callout).foregroundStyle(.secondary) }
                HStack(spacing: 6) {
                    Text(copy.cta.isEmpty ? bc("cta") : copy.cta)
                    Image(systemName: [.web, .whatsapp, .appLink].contains(card.action.kind) ? "arrow.up.forward" : "chevron.forward")
                        .font(.footnote.weight(.semibold))
                }
                    .font(.headline).foregroundStyle(AdminSurface.primary).padding(.top, 6)
                    .accessibilityLabel(copy.accessibility.isEmpty ? copy.cta : copy.accessibility)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight)
        .listRowInsets(EdgeInsets())
    }
}
