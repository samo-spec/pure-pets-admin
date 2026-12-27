import SwiftUI
import UIKit
import FirebaseFirestore
import FirebaseAuth

// The existing UIKit route and PPServiceManager retain navigation/data authority.
extension PPServiceModel: @retroactive Identifiable, @unchecked Sendable {
    public var id: String { serviceID }
}

func PPServiceText(_ key: String) -> String { Language.get(key, alter: nil) }

private extension PPServiceCatalogScope {
    var title: String {
        switch self {
        case .official: return PPServiceText("Service_Catalog_Official")
        case .partners: return PPServiceText("Service_Catalog_Partners")
        default: return PPServiceText("Service_Catalog_Unassigned")
        }
    }
}

private extension PPServiceModel {
    var catalogScope: PPServiceCatalogScope {
        let owner = serviceOwnerID
        if owner == PPServiceOfficialOwnerID { return .official }
        guard !owner.isEmpty, owner.utf16.count <= 200,
              owner == owner.trimmingCharacters(in: .whitespacesAndNewlines),
              !owner.contains("/"), owner != ".", owner != "..",
              !(owner.hasPrefix("__") && owner.hasSuffix("__")) else { return .unassigned }
        return .partners
    }
}

// A screen's visible offers can share a provider. Resolve each business once
// per session, including denials, and never persist the name on an offer.
@MainActor
final class PPServiceBusinessDirectory: ObservableObject {
    @Published private(set) var names: [String: String] = [:]
    private var requested = Set<String>()
    let id = UUID()

    func resolve(_ owner: String) {
        guard requested.insert(owner).inserted else { return }
        PPServiceManager.shared().fetchServiceBusinessName(ownerID: owner) { [weak self] name in
            guard let name else { return }
            Task { @MainActor [weak self] in self?.names[owner] = name }
        }
    }
}

struct PPServiceOwnerLabel: View {
    let service: PPServiceModel
    @ObservedObject var directory: PPServiceBusinessDirectory

    var body: some View {
        Group {
            switch service.catalogScope {
            case .official:
                Label(PPServiceText("Service_Owner_Official"), systemImage: "pawprint.fill")
            case .partners:
                let owner = service.serviceOwnerID
                let name = directory.names[owner] ?? "…\(owner.suffix(6))"
                Label(String(format: PPServiceText("Service_Owner_Partner_Format"), "\u{2068}\(name)\u{2069}"),
                      systemImage: "storefront")
                    .task(id: owner) { directory.resolve(owner) }
                    .id(directory.id)
            default:
                Label(PPServiceText("Service_Owner_Unassigned"), systemImage: "questionmark.diamond")
            }
        }
        .font(AdminType.footnoteBold)
        .foregroundStyle(AdminSurface.secondaryText)
        .fixedSize(horizontal: false, vertical: true)
    }
}

func PPServiceNeedsReview(_ service: PPServiceModel) -> Bool {
    !service.isDeleted && (service.isBlocked || service.isDisabled ||
        service.verificationStatus.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != "verified")
}

func PPServicePrice(_ price: Double) -> String {
    let formatter = NumberFormatter()
    formatter.locale = Locale(identifier: Language.isRTL() ? "ar_QA" : "en_QA")
    formatter.numberStyle = .decimal
    formatter.minimumFractionDigits = 2
    formatter.maximumFractionDigits = 2
    return String(format: PPServiceText("Service_Workspace_Price_Format"),
                  formatter.string(from: NSNumber(value: price)) ?? "—")
}

func PPServiceStatusColor(_ service: PPServiceModel) -> Color {
    if service.isDeleted { return AdminSurface.secondaryText }
    if service.isBlocked { return AdminSurface.danger }
    if service.isDisabled { return AdminSurface.amber }
    return AdminSurface.emerald
}

enum AdminServicePrimaryFilter: Int, CaseIterable, Identifiable {
    case all, live, review, archived
    var id: Int { rawValue }
    var title: String {
        PPServiceText(["Service_Filter_All", "Service_Filter_Live", "Service_Filter_NeedsReview",
                       "Service_Filter_Archived"][rawValue])
    }
}

enum AdminServiceSecondaryFilter: Int, CaseIterable, Identifiable {
    case any, needsReview, verified, pending, blocked, disabled
    var id: Int { rawValue }
    var title: String {
        PPServiceText(["Service_Filter_Any", "Service_Filter_NeedsReview", "Service_Filter_Verified",
                       "Service_Filter_Pending", "Service_Filter_Blocked", "Service_Filter_Disabled"][rawValue])
    }
}

enum AdminServiceSortOption: Int, CaseIterable, Identifiable {
    case updatedDesc, titleAsc, priceHigh, priceLow, availableSoonest
    var id: Int { rawValue }
    var title: String {
        PPServiceText(["Service_Sort_Updated", "Service_Sort_Title", "Service_Sort_PriceHigh",
                       "Service_Sort_PriceLow", "Service_Sort_Available"][rawValue])
    }
}

enum AdminServiceActiveSheet: Identifiable {
    case add, edit(PPServiceModel), moderate(PPServiceModel)
    var id: String {
        switch self {
        case .add: return "add"
        case .edit(let service): return "edit_\(service.serviceID)"
        case .moderate(let service): return "moderate_\(service.serviceID)"
        }
    }
}

// Access stays on MainActor; this lifetime object also removes the listener if
// SwiftUI releases a host without delivering its normal disappearance callback.
private final class PPServiceListenerLifetime: @unchecked Sendable {
    var registration: (any ListenerRegistration)?
    deinit { registration?.remove() }
}

@MainActor
final class AdminServicesViewModel: ObservableObject {
    @Published private(set) var scope: PPServiceCatalogScope = .official
    @Published private(set) var directory = PPServiceBusinessDirectory()
    @Published private(set) var allServices: [PPServiceModel] = []
    @Published private(set) var filteredServices: [PPServiceModel] = []
    @Published var searchQuery = "" { didSet { applyFilters() } }
    @Published var primaryFilter: AdminServicePrimaryFilter = .all { didSet { applyFilters() } }
    @Published var secondaryFilter: AdminServiceSecondaryFilter = .any { didSet { applyFilters() } }
    @Published var sortOption: AdminServiceSortOption = .updatedDesc { didSet { applyFilters() } }
    @Published var category = "" { didSet { applyFilters() } }
    @Published var selectedServiceID: String?
    @Published var activeSheet: AdminServiceActiveSheet?
    @Published private(set) var isLoading = false
    @Published private(set) var isLoadingMore = false
    @Published private(set) var canRead = false
    @Published private(set) var canManage = false
    @Published private(set) var hasMore = false
    @Published private(set) var hasAdditionalPages = false
    @Published private(set) var hasLoaded = false
    @Published private(set) var mutationID: String?
    @Published var errorMessage: String?
    @Published var successMessage: String?
    @Published private(set) var lastReceivedAt: Date?
    let openDetail: (PPServiceModel) -> Void
    var onAddService: (() -> Void)?
    var onEditService: ((PPServiceModel) -> Void)?
    var onModerateService: ((PPServiceModel) -> Void)?

    private let lifetime = PPServiceListenerLifetime()
    private let pageSize = 100
    private var firstPage: [PPServiceModel] = []
    private var additional: [String: PPServiceModel] = [:]
    private var cursor: DocumentSnapshot?
    private var generation = 0
    private var active = false
    private var catalogActor: String?
    private var cachedDataNoticeTask: Task<Void, Never>?

    init(
        openDetail: @escaping (PPServiceModel) -> Void,
        onAddService: (() -> Void)? = nil,
        onEditService: ((PPServiceModel) -> Void)? = nil,
        onModerateService: ((PPServiceModel) -> Void)? = nil
    ) {
        self.openDetail = openDetail
        self.onAddService = onAddService
        self.onEditService = onEditService
        self.onModerateService = onModerateService
    }

    var selectedService: PPServiceModel? { allServices.first { $0.serviceID == selectedServiceID } }
    var totalCount: Int { allServices.count }
    var liveCount: Int { allServices.filter { $0.isLive() }.count }
    var reviewCount: Int { allServices.filter(PPServiceNeedsReview).count }
    var archivedCount: Int { allServices.filter { $0.isDeleted }.count }
    var categories: [String] { Array(Set(allServices.map(\.category).filter { !$0.isEmpty })).sorted() }
    var isRefined: Bool { secondaryFilter != .any || sortOption != .updatedDesc || !category.isEmpty }
    var isFiltered: Bool { isRefined || primaryFilter != .all || !searchQuery.isEmpty }

    func count(for filter: AdminServicePrimaryFilter) -> Int {
        switch filter {
        case .all: return totalCount
        case .live: return liveCount
        case .review: return reviewCount
        case .archived: return archivedCount
        }
    }

    func startListening() {
        guard !active else { return }
        active = true
        authorizeAndListen()
    }

    func selectScope(_ next: PPServiceCatalogScope) {
        guard active, canRead, mutationID == nil, scope != next else { return }
        invalidateListener()
        clearCatalog()
        scope = next
        resetFilters()
        authorizeAndListen()
    }

    private func clearCatalog() {
        allServices = []
        filteredServices = []
        selectedServiceID = nil
        activeSheet = nil
        successMessage = nil
        hasLoaded = false
        lastReceivedAt = nil
        resetPages()
    }

    private func resetPages() {
        firstPage = []
        additional = [:]
        cursor = nil
        hasMore = false
        hasAdditionalPages = false
        isLoadingMore = false
    }

    private func revokeAccess(message: String?) {
        invalidateListener()
        canManage = false
        canRead = false
        clearCatalog()
        scope = .official
        resetFilters()
        catalogActor = nil
        directory = PPServiceBusinessDirectory()
        errorMessage = message
    }

    func stopListening() {
        active = false
        invalidateListener()
    }

    private func invalidateListener() {
        generation += 1
        cachedDataNoticeTask?.cancel()
        cachedDataNoticeTask = nil
        lifetime.registration?.remove()
        lifetime.registration = nil
        isLoading = false
        isLoadingMore = false
    }

    func refreshTriggered() {
        guard active, mutationID == nil else { return }
        invalidateListener()
        resetPages()
        authorizeAndListen()
    }

    private func authorizeAndListen() {
        let actorUID = Auth.auth().currentUser?.uid
        if let catalogActor, catalogActor != actorUID { revokeAccess(message: nil) }
        generation += 1
        let requestGeneration = generation
        isLoading = true
        errorMessage = nil
        PPStaffAuth.shared().refreshCurrentStaff { [weak self] staff, error in
            Task { @MainActor [weak self] in
                guard let self, self.active, self.generation == requestGeneration else { return }
                let uid = Auth.auth().currentUser?.uid
                guard let uid, uid == actorUID else {
                    self.revokeAccess(message: PPServiceText("Service_Workspace_AuthorizationError"))
                    return
                }
                self.canManage = error == nil && PPServiceManager.shared().currentAdminCanManageServices()
                self.canRead = self.canManage || (error == nil && staff?.uid == uid && staff?.isActive() == true &&
                    staff?.hasPermission("services.view") == true)
                guard self.canRead else {
                    self.revokeAccess(message: error.map { _ in PPServiceText("Service_Workspace_AuthorizationError") })
                    return
                }
                self.catalogActor = uid
                self.directory = PPServiceBusinessDirectory()
                self.lifetime.registration = PPServiceManager.shared().observeServicePage(scope: self.scope, limit: self.pageSize) { [weak self] services, cursor, error in
                    Task { @MainActor [weak self] in
                        guard let self, self.active, self.generation == requestGeneration else { return }
                        self.isLoading = false
                        if let nsError = error as NSError?, nsError.code != 299 {
                            self.cachedDataNoticeTask?.cancel()
                            self.cachedDataNoticeTask = nil
                            self.errorMessage = nsError.localizedDescription
                            if nsError.code == 403 {
                                self.revokeAccess(message: nsError.localizedDescription)
                            }
                            return
                        }
                        let items = services ?? []
                        self.firstPage = items.filter { $0.catalogScope == self.scope }
                        self.hasLoaded = true
                        self.lastReceivedAt = Date()
                        if let nsError = error as NSError?, nsError.code == 299 {
                            self.cachedDataNoticeTask?.cancel()
                            let message = nsError.localizedDescription
                            self.cachedDataNoticeTask = Task { @MainActor [weak self] in
                                try? await Task.sleep(nanoseconds: 2_500_000_000)
                                guard let self, !Task.isCancelled, self.active else { return }
                                self.errorMessage = message
                            }
                        } else {
                            self.cachedDataNoticeTask?.cancel()
                            self.cachedDataNoticeTask = nil
                            self.errorMessage = nil
                        }
                        if !self.hasAdditionalPages {
                            self.cursor = cursor
                            // Use the raw page size even if no legacy rows matched.
                            self.hasMore = items.count == self.pageSize
                        }
                        self.mergePages()
                    }
                }
            }
        }
    }

    func loadMore() {
        guard active, canRead, hasMore, !isLoadingMore, !isLoading, let cursor else { return }
        isLoadingMore = true
        let requestGeneration = generation
        PPServiceManager.shared().fetchServicePage(scope: scope, after: cursor, limit: pageSize) { [weak self] services, nextCursor, error in
            Task { @MainActor [weak self] in
                guard let self, self.active, self.generation == requestGeneration else { return }
                self.isLoadingMore = false
                if let error {
                    if (error as NSError).code == 403 { self.revokeAccess(message: error.localizedDescription) }
                    else { self.errorMessage = error.localizedDescription }
                    return
                }
                let items = services ?? []
                for item in items where item.catalogScope == self.scope { self.additional[item.serviceID] = item }
                self.cursor = nextCursor
                self.hasMore = items.count == self.pageSize
                self.hasAdditionalPages = self.hasAdditionalPages || !items.isEmpty
                self.mergePages()
            }
        }
    }

    private func mergePages() {
        var records = additional
        for item in firstPage { records[item.serviceID] = item }
        // Only scoped rows can contribute to counts, categories, reviewNext,
        // search and the iPad inspector, including after mutation readback.
        allServices = records.values.filter { $0.catalogScope == scope }
        applyFilters()
    }

    func applyFilters() {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let pending = ["pending", "pending_review", "verification_pending"]
        filteredServices = allServices.filter { service in
            switch primaryFilter {
            case .all: break
            case .live: if !service.isLive() { return false }
            case .review: if !PPServiceNeedsReview(service) { return false }
            case .archived: if !service.isDeleted { return false }
            }
            let verification = service.verificationStatus.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            switch secondaryFilter {
            case .any: break
            case .needsReview: if !PPServiceNeedsReview(service) { return false }
            case .verified: if verification != "verified" { return false }
            case .pending: if !pending.contains(verification) { return false }
            case .blocked: if !service.isBlocked { return false }
            case .disabled: if !service.isDisabled { return false }
            }
            if !category.isEmpty && service.category != category { return false }
            guard !query.isEmpty else { return true }
            return [service.title, service.serviceDescriptionText, service.category, service.categoryID,
                    service.serviceOwnerID, service.serviceID, service.verificationStatus, service.subscriptionPlan]
                .contains { $0.localizedStandardContains(query) }
        }.sorted { left, right in
            switch sortOption {
            case .titleAsc:
                let order = left.title.localizedStandardCompare(right.title)
                if order != .orderedSame { return order == .orderedAscending }
            case .priceHigh: if left.price != right.price { return left.price > right.price }
            case .priceLow: if left.price != right.price { return left.price < right.price }
            case .availableSoonest:
                let a = left.availableDate ?? .distantFuture, b = right.availableDate ?? .distantFuture
                if a != b { return a < b }
            case .updatedDesc:
                let a = left.updatedAt ?? left.timestamp ?? left.createdAt ?? .distantPast
                let b = right.updatedAt ?? right.timestamp ?? right.createdAt ?? .distantPast
                if a != b { return a > b }
            }
            return left.serviceID < right.serviceID
        }
        if !filteredServices.contains(where: { $0.serviceID == selectedServiceID }) {
            selectedServiceID = filteredServices.first?.serviceID
        }
    }

    func resetFilters() {
        searchQuery = ""; primaryFilter = .all; secondaryFilter = .any; sortOption = .updatedDesc; category = ""
    }

    private var mayManageCatalog: Bool {
        active && canManage && mutationID == nil && catalogActor != nil && catalogActor == Auth.auth().currentUser?.uid
    }

    private func mayManage(_ service: PPServiceModel) -> Bool {
        mayManageCatalog && scope == service.catalogScope && allServices.contains {
            $0.serviceID == service.serviceID && $0.serviceOwnerID == service.serviceOwnerID
        }
    }

    func present(_ sheet: AdminServiceActiveSheet) {
        switch sheet {
        case .add:
            guard mayManageCatalog, scope == .official else { return }
            if let onAddService {
                onAddService()
                return
            }
            let controller = PPAddEditServiceViewController(service: nil)
            controller.hidesBottomBarWhenPushed = true
            PPAdminNavigationFallback.presentOrPush(controller)
        case .edit(let service):
            guard mayManage(service) else { return }
            if let onEditService {
                onEditService(service)
                return
            }
            let controller = PPAddEditServiceViewController(service: service)
            controller.hidesBottomBarWhenPushed = true
            PPAdminNavigationFallback.presentOrPush(controller)
        case .moderate(let service):
            guard mayManage(service) else { return }
            if let onModerateService {
                onModerateService(service)
                return
            }
            let controller = PPServiceModerationViewController(service: service)
            controller.hidesBottomBarWhenPushed = true
            PPAdminNavigationFallback.presentOrPush(controller)
        }
    }

    func reviewNext() {
        guard let service = filteredServices.first(where: PPServiceNeedsReview) ?? allServices.first(where: PPServiceNeedsReview) else { return }
        present(.moderate(service))
    }

    func toggleDisabled(service: PPServiceModel) {
        perform(service: service, expected: { $0.isDisabled == !service.isDisabled },
                message: PPServiceText(service.isDisabled ? "Service_Enabled_Success" : "Service_Disabled_Success")) { completion in
            PPServiceManager.shared().setDisabled(!service.isDisabled, forServiceID: service.serviceID, expectedService: service, auditNote: nil, completion: completion)
        }
    }

    func toggleBlocked(service: PPServiceModel) {
        perform(service: service, expected: { $0.isBlocked == !service.isBlocked },
                message: PPServiceText(service.isBlocked ? "Service_Unblocked_Success" : "Service_Blocked_Success")) { completion in
            PPServiceManager.shared().setBlocked(!service.isBlocked, forServiceID: service.serviceID, expectedService: service, auditNote: nil, completion: completion)
        }
    }

    func toggleArchived(service: PPServiceModel) {
        perform(service: service, expected: { $0.isDeleted == !service.isDeleted },
                message: PPServiceText(service.isDeleted ? "Service_Restored_Success" : "Service_Archived_Success")) { completion in
            if service.isDeleted {
                PPServiceManager.shared().restoreServiceID(service.serviceID, expectedService: service, auditNote: nil, completion: completion)
            } else {
                PPServiceManager.shared().archiveServiceID(service.serviceID, expectedService: service, auditNote: nil, completion: completion)
            }
        }
    }

    func deletePermanently(service: PPServiceModel) {
        guard mayManage(service) else { return }
        mutationID = service.serviceID
        errorMessage = nil; successMessage = nil
        PPServiceManager.shared().deleteServicePermanently(service.serviceID, expectedService: service, auditNote: nil) { [weak self] error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.mutationID = nil
                if let error { self.errorMessage = error.localizedDescription; return }
                self.additional.removeValue(forKey: service.serviceID)
                self.firstPage.removeAll { $0.serviceID == service.serviceID }
                self.mergePages()
                self.successMessage = PPServiceText("Service_Deleted_Success")
            }
        }
    }

    private func perform(service: PPServiceModel, expected: @escaping @Sendable (PPServiceModel) -> Bool,
                         message: String, operation: (@escaping PPServiceVoidBlock) -> Void) {
        guard mayManage(service) else { return }
        mutationID = service.serviceID
        errorMessage = nil; successMessage = nil
        operation { [weak self] error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let error { self.mutationID = nil; self.errorMessage = error.localizedDescription; return }
                PPServiceManager.shared().fetchService(byID: service.serviceID) { [weak self] observed, readError in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.mutationID = nil
                        guard readError == nil, let observed, expected(observed) else {
                            self.errorMessage = PPServiceText("Service_Workspace_AwaitingConfirmation")
                            return
                        }
                        if self.additional[observed.serviceID] != nil { self.additional[observed.serviceID] = observed }
                        if let index = self.firstPage.firstIndex(where: { $0.serviceID == observed.serviceID }) { self.firstPage[index] = observed }
                        self.mergePages()
                        self.successMessage = message
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    }
                }
            }
        }
    }
}

public struct AdminServicesView: View {
    public var onDismiss: (() -> Void)?
    private let onOpenRequests: (Bool) -> Void
    public var onAddService: (() -> Void)?
    public var onEditService: ((PPServiceModel) -> Void)?
    public var onModerateService: ((PPServiceModel) -> Void)?
    @StateObject private var model: AdminServicesViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var language = Language.currentLanguageCode()
    @State private var showsRefinement = false
    @State private var confirmation: PPServiceListConfirmation?

    public init(
        onDismiss: (() -> Void)? = nil,
        onOpenRequests: @escaping (Bool) -> Void,
        onOpenService: @escaping (PPServiceModel) -> Void,
        onAddService: (() -> Void)? = nil,
        onEditService: ((PPServiceModel) -> Void)? = nil,
        onModerateService: ((PPServiceModel) -> Void)? = nil
    ) {
        self.onDismiss = onDismiss
        self.onOpenRequests = onOpenRequests
        self.onAddService = onAddService
        self.onEditService = onEditService
        self.onModerateService = onModerateService
        _model = StateObject(wrappedValue: AdminServicesViewModel(
            openDetail: onOpenService,
            onAddService: onAddService,
            onEditService: onEditService,
            onModerateService: onModerateService
        ))
    }

    public var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= 860 && !typeSize.isAccessibilitySize
            let topInset = max(geometry.safeAreaInsets.top, PPStatusBarHelper.statusBarHeight)
            VStack(spacing: 0) {
                Color.clear.frame(height: topInset)
                header
                if wide {
                    HStack(alignment: .top, spacing: 28) {
                        collection(inspector: true).padding(.trailing, 4)
                        if let selected = model.selectedService {
                            PPServiceInspector(service: selected, directory: model.directory, canManage: model.canManage && model.mutationID == nil,
                                view: { model.openDetail(selected) }, edit: { model.present(.edit(selected)) },
                                moderate: { model.present(.moderate(selected)) })
                                .frame(width: min(380, geometry.size.width * 0.38))
                        }
                    }
                    .padding(.horizontal, 28)
                } else {
                    collection(inspector: false).padding(.horizontal, 20)
                }
            }
            .frame(maxWidth: 1240).frame(maxWidth: .infinity)
            .background(AdminSurface.background.ignoresSafeArea())
        }
        .foregroundStyle(AdminSurface.primaryText)
        .accessibilityIdentifier("admin.services.workspace")
        .environment(\.layoutDirection, language.hasPrefix("ar") ? .rightToLeft : .leftToRight)
        .environment(\.locale, Locale(identifier: language.hasPrefix("ar") ? "ar_QA" : "en_QA"))
        .onAppear { model.startListening() }
        .onDisappear { model.stopListening() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.refreshTriggered() }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("LanguageDidChangeNotification"))) { _ in
            language = Language.currentLanguageCode()
        }
        .sheet(isPresented: $showsRefinement) {
            PPServiceRefinementSheet(model: model)
                .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        }
        .confirmationDialog(confirmation?.title ?? "", isPresented: Binding(
            get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }), titleVisibility: .visible) {
            if let action = confirmation {
                Button(action.title, role: action.isDestructive ? .destructive : nil) { action.execute(model); confirmation = nil }
                Button(PPServiceText("Cancel"), role: .cancel) { confirmation = nil }
            }
        } message: {
            Text(confirmation?.message ?? "")
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Button { if let onDismiss { onDismiss() } else { dismiss() } } label: {
                Image(systemName: "arrow.backward").font(.system(size: 18, weight: .semibold))
                    .frame(width: 44, height: 44).background(AdminSurface.card, in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(PPServicePressStyle()).accessibilityLabel(PPServiceText("Back"))
            VStack(alignment: .leading, spacing: 2) {
                Text(PPServiceText("Services")).font(AdminType.title)
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text(model.scope.title).font(AdminType.footnote)
                    .foregroundStyle(AdminSurface.secondaryText)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button { onOpenRequests(model.canManage) } label: {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(AdminSurface.card, in: Circle())
            }
            .buttonStyle(PPServicePressStyle())
            .disabled(!model.canRead)
            .opacity(model.canRead ? 1 : 0.45)
            .accessibilityLabel(PPServiceText("svc_requests"))
            Menu {
                Button(PPServiceText("svc_requests"), systemImage: "doc.text.magnifyingglass") {
                    onOpenRequests(model.canManage)
                }
                .disabled(!model.canRead)
                Button(PPServiceText("Refresh"), systemImage: "arrow.clockwise") { model.refreshTriggered() }
                if model.scope == .official {
                    Button(PPServiceText("Service_Workspace_Add"), systemImage: "plus") { model.present(.add) }
                        .disabled(!model.canManage || model.mutationID != nil)
                }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 19, weight: .semibold)).frame(width: 44, height: 44)
                    .background(AdminSurface.card, in: Circle())
            }.accessibilityLabel(PPServiceText("Service_Workspace_Actions"))
        }
        .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 2)
    }

    private func collection(inspector: Bool) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 14) {
                if model.canRead {
                    catalogPicker
                    if !model.allServices.isEmpty { reviewFocus }
                    search
                    if model.hasLoaded { filters }
                    if let error = model.errorMessage {
                        PPServiceNotice(
                            text: error,
                            isError: true,
                            actionTitle: PPServiceText("Retry"),
                            action: { model.refreshTriggered() },
                            onDismiss: { model.errorMessage = nil }
                        )
                    }
                    if let message = model.successMessage {
                        PPServiceNotice(text: message, isError: false, actionTitle: PPServiceText("Dismiss")) { model.successMessage = nil }
                    }
                    if model.isLoading && !model.hasLoaded {
                        loading
                    } else if model.filteredServices.isEmpty && model.hasLoaded {
                        empty
                    } else if model.hasLoaded {
                        resultHeading
                        ForEach(model.filteredServices) { service in
                            PPServiceCollectionRecord(service: service, directory: model.directory, canManage: model.canManage,
                                busy: model.mutationID != nil, selectsInPlace: inspector, selected: model.selectedServiceID == service.serviceID,
                                view: { model.selectedServiceID = service.serviceID; model.openDetail(service) },
                                select: { model.selectedServiceID = service.serviceID },
                                edit: { model.present(.edit(service)) }, moderate: { model.present(.moderate(service)) },
                                request: { confirmation = $0 })
                        }
                    }
                    if model.hasMore {
                        Button { model.loadMore() } label: {
                            HStack {
                                if model.isLoadingMore { ProgressView() }
                                Text(PPServiceText("Service_Workspace_LoadMore")).font(AdminType.headline)
                                Image(systemName: "arrow.down")
                            }.frame(maxWidth: .infinity).frame(minHeight: 52)
                        }.buttonStyle(PPServicePressStyle()).disabled(model.isLoadingMore || model.isLoading)
                    }
                    if model.hasAdditionalPages {
                        Text(PPServiceText("Service_Workspace_AdditionalPageNote")).font(AdminType.footnote)
                            .foregroundStyle(AdminSurface.secondaryText)
                    }
                } else if model.isLoading {
                    loading
                } else {
                    PPServiceBlankState(symbol: "lock.shield", title: PPServiceText("Service_Workspace_NoAccess"),
                        message: model.errorMessage ?? PPServiceText("Service_Error_NoPermission"),
                        actionTitle: PPServiceText("Retry"), action: model.refreshTriggered)
                }
            }
            .padding(.top, 2).padding(.bottom, 36)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { model.refreshTriggered() }
    }

    private var catalogPicker: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            ForEach([PPServiceCatalogScope.official, .partners, .unassigned], id: \.rawValue) { scope in
                let selected = model.scope == scope
                Button {
                    confirmation = nil
                    model.selectScope(scope)
                } label: {
                    Text(scope.title)
                        .font(AdminType.footnoteBold)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.horizontal, 4)
                        .foregroundStyle(selected ? AdminSurface.primaryText : AdminSurface.secondaryText)
                        .background(selected ? AdminSurface.card : Color.clear, in: RoundedRectangle(cornerRadius: 13))
                        .contentShape(Rectangle())
                }
                .buttonStyle(PPServicePressStyle())
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 17))
        .disabled(model.mutationID != nil)
        .accessibilityIdentifier("admin.services.ownership")
    }

    private var reviewFocus: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                if model.reviewCount > 0 {
                    Text(model.reviewCount, format: .number)
                        .font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(AdminSurface.primary)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(PPServiceText(model.reviewCount > 0 ? "Service_Workspace_ReviewFocus" : "Service_Workspace_AllClear"))
                        .font(AdminType.title3).bold().fixedSize(horizontal: false, vertical: true)
                    Text(PPServiceText(model.reviewCount > 0 ? "Service_Workspace_ReviewFocusDetail" : "Service_Workspace_AllClearDetail"))
                        .font(AdminType.subheadline).foregroundStyle(AdminSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(String(format: PPServiceText("Service_Workspace_ReviewCount_Format"), model.reviewCount))
            if model.reviewCount > 0 && model.canManage {
                Button { model.reviewNext() } label: {
                    HStack(spacing: 8) {
                        Text(PPServiceText("Service_Workspace_ReviewNext")).font(AdminType.footnoteBold)
                        Image(systemName: "arrow.forward").font(.system(size: 11, weight: .bold))
                    }.frame(minHeight: 44).padding(.horizontal, 16)
                }
                .buttonStyle(PPServicePressStyle()).foregroundStyle(.white)
                .background(AdminSurface.primary, in: Capsule()).disabled(model.mutationID != nil)
            }
        }
    }

    private var search: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(AdminSurface.secondaryText).accessibilityHidden(true)
            TextField(PPServiceText("Service_Workspace_Search"), text: $model.searchQuery)
                .font(AdminType.body).submitLabel(.search)
                .multilineTextAlignment(.leading)
                .accessibilityLabel(PPServiceText("Service_Workspace_Search"))
            if !model.searchQuery.isEmpty {
                Button { model.searchQuery = "" } label: { Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44) }
                    .accessibilityLabel(PPServiceText("Service_Workspace_ClearSearch"))
            }
        }
        .padding(.horizontal, 16).frame(minHeight: 56)
        .background(AdminSurface.card, in: RoundedRectangle(cornerRadius: 20))
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) { filterItems }
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) { filterItems }
            }
            HStack(alignment: .center, spacing: 12) {
                Text(PPServiceText(model.hasMore || model.hasAdditionalPages ? "Service_Workspace_LoadedCollection" : "Service_Workspace_EntireCollection"))
                    .font(AdminType.caption).foregroundStyle(AdminSurface.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button { showsRefinement = true } label: {
                    Label(PPServiceText("Service_Workspace_Refine"), systemImage: model.isRefined ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
                        .font(AdminType.footnoteBold).frame(minHeight: 44)
                }.buttonStyle(.plain).foregroundStyle(model.isRefined ? AdminSurface.primary : AdminSurface.primaryText)
            }
        }
    }

    @ViewBuilder private var filterItems: some View {
        ForEach(AdminServicePrimaryFilter.allCases) { filter in
            Button { model.primaryFilter = filter } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.count(for: filter), format: .number).font(AdminType.title2).monospacedDigit()
                    Text(filter.title).font(AdminType.footnoteBold).fixedSize(horizontal: false, vertical: true)
                    Capsule().fill(model.primaryFilter == filter ? AdminSurface.primary : AdminSurface.hairline).frame(height: 3)
                }
                .foregroundStyle(model.primaryFilter == filter ? AdminSurface.primary : AdminSurface.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8).padding(.trailing, 12)
            }
            .buttonStyle(PPServicePressStyle()).accessibilityElement(children: .ignore)
            .accessibilityLabel(filter.title).accessibilityValue(model.count(for: filter).formatted())
            .accessibilityAddTraits(model.primaryFilter == filter ? .isSelected : [])
        }
    }

    private var resultHeading: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(model.primaryFilter == .review ? PPServiceText("Service_Workspace_ReviewQueue") : model.scope.title)
                .font(AdminType.headline).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if model.isLoading { ProgressView().accessibilityLabel(PPServiceText("Service_Workspace_Refreshing")) }
            else { Text(model.filteredServices.count, format: .number).font(AdminType.footnote).foregroundStyle(AdminSurface.secondaryText) }
        }
    }

    private var loading: some View {
        VStack(alignment: .leading, spacing: 20) {
            ProgressView(PPServiceText("Service_Workspace_Loading")).font(AdminType.callout)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 24)
            ForEach(0..<2, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 24).fill(AdminSurface.card).frame(height: 148).accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder private var empty: some View {
        if model.isFiltered {
            PPServiceBlankState(symbol: "magnifyingglass", title: PPServiceText("Service_Workspace_NoMatches"),
                message: PPServiceText("Service_Workspace_NoMatchesDetail"),
                actionTitle: PPServiceText("Service_Workspace_Reset"), action: model.resetFilters)
        } else if model.hasMore {
            PPServiceBlankState(symbol: "doc.text.magnifyingglass", title: model.scope.title,
                message: PPServiceText("Service_Catalog_NoLoadedMatches"))
        } else if model.scope == .official {
            PPServiceBlankState(symbol: "pawprint", title: model.scope.title,
                message: PPServiceText("Service_Catalog_NoOfficial"),
                actionTitle: model.canManage ? PPServiceText("Service_Workspace_Add") : nil, action: { model.present(.add) })
        } else {
            PPServiceBlankState(symbol: "tray", title: model.scope.title,
                message: PPServiceText(model.scope == .partners ? "Service_Catalog_NoPartners" : "Service_Catalog_NoUnassigned"))
        }
    }
}

private enum PPServiceListConfirmation {
    case disabled(PPServiceModel), blocked(PPServiceModel), archived(PPServiceModel), delete(PPServiceModel)
    var title: String {
        switch self {
        case .disabled(let service): return PPServiceText(service.isDisabled ? "Service_Action_Enable" : "Service_Action_Disable")
        case .blocked(let service): return PPServiceText(service.isBlocked ? "Service_Action_Unblock" : "Service_Action_Block")
        case .archived(let service): return PPServiceText(service.isDeleted ? "Service_Action_Restore" : "Service_Action_Archive")
        case .delete: return PPServiceText("Service_Confirm_Delete_Title")
        }
    }
    var isDestructive: Bool { if case .delete = self { return true }; return false }
    var message: String {
        switch self {
        case .delete: return PPServiceText("Service_Confirm_Delete_Subtitle")
        case .disabled: return PPServiceText("Service_Workspace_DisableEffect")
        case .blocked: return PPServiceText("Service_Workspace_BlockEffect")
        case .archived: return PPServiceText("Service_Workspace_ArchiveEffect")
        }
    }
    @MainActor func execute(_ model: AdminServicesViewModel) {
        switch self {
        case .disabled(let service): model.toggleDisabled(service: service)
        case .blocked(let service): model.toggleBlocked(service: service)
        case .archived(let service): model.toggleArchived(service: service)
        case .delete(let service): model.deletePermanently(service: service)
        }
    }
}

private struct PPServiceCollectionRecord: View {
    let service: PPServiceModel
    let directory: PPServiceBusinessDirectory
    let canManage: Bool
    let busy: Bool
    let selectsInPlace: Bool
    let selected: Bool
    let view: () -> Void
    let select: () -> Void
    let edit: () -> Void
    let moderate: () -> Void
    let request: (PPServiceListConfirmation) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: selectsInPlace ? select : view) {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top, spacing: 16) {
                        PPServiceArtwork(service: service, size: 64)
                        VStack(alignment: .leading, spacing: 8) {
                            Text(service.category.isEmpty ? service.localizedTypeName() : service.category)
                                .font(AdminType.captionBold).foregroundStyle(AdminSurface.primary)
                            Text(service.title).font(AdminType.title2).foregroundStyle(AdminSurface.primaryText)
                                .fixedSize(horizontal: false, vertical: true)
                            PPServiceOwnerLabel(service: service, directory: directory)
                            Text(PPServicePrice(service.price)).font(AdminType.headline)
                                .foregroundStyle(AdminSurface.primaryText).environment(\.layoutDirection, .leftToRight)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { statusLabels }
                        VStack(alignment: .leading, spacing: 8) { statusLabels }
                    }
                }.padding(20).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(PPServicePressStyle())
            .accessibilityElement(children: .combine).accessibilityHint(PPServiceText("Service_Workspace_OpenHint"))
            Rectangle().fill(AdminSurface.hairline).frame(height: 1).padding(.horizontal, 20)
            if canManage {
                if typeSize.isAccessibilitySize {
                    VStack(spacing: 4) { actions }.padding(12)
                } else {
                    HStack(spacing: 8) { actions }.padding(12)
                }
            } else {
                Button(action: view) {
                    Label(PPServiceText("Service_Action_View"), systemImage: "arrow.forward").font(AdminType.headline)
                        .frame(maxWidth: .infinity, alignment: .leading).frame(minHeight: 48).padding(.horizontal, 20)
                }.buttonStyle(.plain)
            }
        }
        .background(AdminSurface.card, in: RoundedRectangle(cornerRadius: 24))
        .overlay { RoundedRectangle(cornerRadius: 24).stroke(selectsInPlace && selected ? AdminSurface.primary.opacity(0.4) : .clear, lineWidth: 1) }
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2).fill(PPServiceNeedsReview(service) ? AdminSurface.primary : PPServiceStatusColor(service))
                .frame(width: 3, height: 32).padding(.leading, 1).allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    @ViewBuilder private var statusLabels: some View {
        Label {
            Text(service.localizedPrimaryStatusTitle()).foregroundStyle(AdminSurface.primaryText)
        } icon: {
            Image(systemName: service.isDeleted ? "archivebox" : (service.isLive() ? "circle.fill" : "pause.circle"))
                .foregroundStyle(PPServiceStatusColor(service))
        }.font(AdminType.footnoteBold)
        Label(service.localizedVerificationTitle(), systemImage: service.verificationStatus.lowercased() == "verified" ? "checkmark.seal" : "clock")
            .font(AdminType.footnote).foregroundStyle(AdminSurface.secondaryText)
    }

    @ViewBuilder private var actions: some View {
        Button(action: moderate) {
            Label(PPServiceText(PPServiceNeedsReview(service) ? "Service_Workspace_Review" : "Service_Action_Moderate"), systemImage: "slider.horizontal.3")
                .font(AdminType.headline).frame(maxWidth: .infinity).frame(minHeight: 48)
                .background(AdminSurface.primarySoft.opacity(0.5), in: RoundedRectangle(cornerRadius: 16))
        }.buttonStyle(PPServicePressStyle()).foregroundStyle(AdminSurface.primary).disabled(busy)
        Button(action: edit) {
            Label(PPServiceText("Service_Action_Edit"), systemImage: "pencil").font(AdminType.headline)
                .frame(maxWidth: .infinity).frame(minHeight: 48)
        }.buttonStyle(PPServicePressStyle()).disabled(busy)
        Menu {
            Button(PPServiceText("Service_Action_View"), systemImage: "eye", action: view)
            Button(PPServiceText(service.isDisabled ? "Service_Action_Enable" : "Service_Action_Disable"), systemImage: "pause.circle") { request(.disabled(service)) }
            Button(PPServiceText(service.isBlocked ? "Service_Action_Unblock" : "Service_Action_Block"), systemImage: "hand.raised") { request(.blocked(service)) }
            Button(PPServiceText(service.isDeleted ? "Service_Action_Restore" : "Service_Action_Archive"), systemImage: "archivebox") { request(.archived(service)) }
            Button(PPServiceText("Service_Workspace_Delete"), systemImage: "trash", role: .destructive) { request(.delete(service)) }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 17, weight: .semibold)).frame(minWidth: 48, minHeight: 48)
        }.disabled(busy).accessibilityLabel(PPServiceText("Service_Workspace_Actions"))
    }
}

struct PPServiceArtwork: View {
    let service: PPServiceModel
    var size: CGFloat = 64

    var body: some View {
        PPServiceThumbnail(imageURL: service.imageURL, size: size) {
            Image(systemName: service.type == .grooming ? "scissors" : "pawprint")
                .font(.system(size: size * 0.36, weight: .light)).foregroundStyle(AdminSurface.primary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct PPServiceThumbnail<Placeholder: View>: View {
    let imageURL: String
    let size: CGFloat
    @ViewBuilder let placeholder: () -> Placeholder

    var body: some View {
        Group {
            if let url = URL(string: imageURL), url.scheme == "https", url.host != nil {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image): image.resizable().scaledToFill()
                    case .empty: PPPeekabooMedia(kind: .photo)
                    default: placeholder()
                    }
                }
            } else { placeholder() }
        }
        .frame(width: size, height: size).clipped()
        .background(AdminSurface.primarySoft.opacity(0.3), in: RoundedRectangle(cornerRadius: size * 0.25))
        .clipShape(RoundedRectangle(cornerRadius: size * 0.25)).accessibilityHidden(true)
    }
}

private struct PPServiceInspector: View {
    let service: PPServiceModel
    let directory: PPServiceBusinessDirectory
    let canManage: Bool
    let view: () -> Void
    let edit: () -> Void
    let moderate: () -> Void
    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                Text(PPServiceText("Service_Workspace_SelectedRecord")).font(AdminType.captionBold).foregroundStyle(AdminSurface.secondaryText)
                PPServiceArtwork(service: service, size: 96)
                Text(service.title).font(AdminType.title).fixedSize(horizontal: false, vertical: true)
                PPServiceOwnerLabel(service: service, directory: directory)
                Text(service.serviceDescriptionText).font(AdminType.body).foregroundStyle(AdminSurface.secondaryText)
                Text(PPServicePrice(service.price)).font(AdminType.title2).environment(\.layoutDirection, .leftToRight)
                Divider()
                Label(service.localizedVerificationTitle(), systemImage: "checkmark.seal").font(AdminType.headline)
                Text(service.localizedSubscriptionSummary()).font(AdminType.callout).foregroundStyle(AdminSurface.secondaryText)
                if canManage {
                    Button(action: moderate) { Label(PPServiceText("Service_Action_Moderate"), systemImage: "slider.horizontal.3").frame(maxWidth: .infinity).frame(minHeight: 52) }
                        .buttonStyle(PPServicePressStyle()).foregroundStyle(.white).background(AdminSurface.primary, in: RoundedRectangle(cornerRadius: 18))
                    Button(action: edit) { Label(PPServiceText("Service_Action_Edit"), systemImage: "pencil").frame(maxWidth: .infinity).frame(minHeight: 48) }.buttonStyle(.plain)
                }
                Button(action: view) { Label(PPServiceText("Service_Workspace_FullRecord"), systemImage: "arrow.forward").frame(minHeight: 44) }.buttonStyle(.plain)
            }.padding(28).frame(maxWidth: .infinity, alignment: .leading)
        }.background(AdminSurface.card, in: RoundedRectangle(cornerRadius: 28))
    }
}

private struct PPServiceRefinementSheet: View {
    @ObservedObject var model: AdminServicesViewModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Picker(PPServiceText("Service_Workspace_Status"), selection: $model.secondaryFilter) {
                    ForEach(AdminServiceSecondaryFilter.allCases) { Text($0.title).tag($0) }
                }
                Picker(PPServiceText("Service_Workspace_Sort"), selection: $model.sortOption) {
                    ForEach(AdminServiceSortOption.allCases) { Text($0.title).tag($0) }
                }
                Picker(PPServiceText("Service_Field_Category"), selection: $model.category) {
                    Text(PPServiceText("Service_Workspace_AllCategories")).tag("")
                    ForEach(model.categories, id: \.self) { Text($0).tag($0) }
                }
                Button(PPServiceText("Service_Workspace_Reset")) { model.resetFilters() }
            }
            .font(AdminType.body).navigationTitle(PPServiceText("Service_Workspace_Refine"))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(PPServiceText("Done")) { dismiss() } } }
        }
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }
}

struct PPServiceNotice: View {
    let text: String
    var isError: Bool
    var actionTitle: String?
    var action: (() -> Void)?
    var onDismiss: (() -> Void)?

    init(
        text: String,
        isError: Bool = false,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil,
        onDismiss: (() -> Void)? = nil
    ) {
        self.text = text
        self.isError = isError
        self.actionTitle = actionTitle
        self.action = action
        self.onDismiss = onDismiss
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Label { Text(text).fixedSize(horizontal: false, vertical: true) } icon: {
                    Image(systemName: isError ? "exclamationmark.circle" : "checkmark.circle")
                        .foregroundStyle(isError ? AdminSurface.danger : AdminSurface.emerald)
                }.font(AdminType.callout).foregroundStyle(AdminSurface.primaryText)
                if let onDismiss {
                    Spacer(minLength: 4)
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(AdminSurface.secondaryText)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(PPServiceText("Dismiss"))
                }
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action).font(AdminType.headline).frame(minHeight: 44)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
            .background((isError ? AdminSurface.danger : AdminSurface.emerald).opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
            .accessibilityElement(children: .contain)
    }
}

struct PPServiceBlankState: View {
    let symbol: String
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: symbol).font(.system(size: 38, weight: .light)).foregroundStyle(AdminSurface.primary).accessibilityHidden(true)
            Text(title).font(AdminType.title2).accessibilityAddTraits(.isHeader)
            Text(message).font(AdminType.body).foregroundStyle(AdminSurface.secondaryText)
            if let actionTitle, let action { Button(actionTitle, action: action).font(AdminType.headline).frame(minHeight: 48) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 32)
    }
}

struct PPServicePressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.72 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

struct AdminServiceAddEditSheetRepresentable: UIViewControllerRepresentable {
    let service: PPServiceModel?
    func makeUIViewController(context: Context) -> UINavigationController {
        let navigation = UINavigationController(rootViewController: PPAddEditServiceViewController(service: service))
        navigation.navigationBar.isHidden = true
        return navigation
    }
    func updateUIViewController(_ uiViewController: UINavigationController, context: Context) {}
}

struct AdminServiceModerationSheetRepresentable: UIViewControllerRepresentable {
    let service: PPServiceModel
    func makeUIViewController(context: Context) -> UINavigationController {
        let navigation = UINavigationController(rootViewController: PPServiceModerationViewController(service: service))
        navigation.navigationBar.isHidden = true
        return navigation
    }
    func updateUIViewController(_ uiViewController: UINavigationController, context: Context) {}
}

private struct PPAdminServiceRequestItem: Identifiable {
    let id: String
    let serviceId: String
    let serviceTitle: String
    let category: String
    let imageURL: String
    let operatorUID: String
    let pet: String
    let notes: String
    let location: String
    let price: String
    let createdAt: Date?
    let preferred: Date?
    let customerName: String
    let customerUid: String
    let providerName: String
    let providerUid: String
    let status: String
    let revision: Int
    let statusReason: String
    let disputeReason: String
    let resolutionNote: String

    init?(dict: [String: Any]) {
        guard let id = dict["requestId"] as? String, !id.isEmpty else { return nil }
        self.id = id
        self.serviceId = (dict["serviceId"] as? String) ?? ""
        self.serviceTitle = (dict["serviceTitle"] as? String) ?? ""
        category = (dict["serviceCategory"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        imageURL = dict["serviceImageUrl"] as? String ?? ""
        operatorUID = dict["operatorUid"] as? String ?? ""
        pet = dict["petName"] as? String ?? ""
        location = dict["locationText"] as? String ?? ""
        notes = dict["notes"] as? String ?? ""
        createdAt = dict["createdAt"] as? Date
        preferred = (dict["preferredDateMs"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
        if let amount = (dict["quotedPrice"] as? NSNumber)?.doubleValue, amount.isFinite, amount > 0 {
            let currency = (dict["currency"] as? String ?? "QAR").uppercased()
            price = currency == "QAR" ? PPServicePrice(amount) :
                amount.formatted(.currency(code: currency).locale(Self.locale))
        } else {
            price = PPServiceText("svc_unknown")
        }
        self.customerName = (dict["customerName"] as? String) ?? ""
        self.customerUid = (dict["customerUid"] as? String) ?? ""
        self.providerName = (dict["providerName"] as? String) ?? ""
        self.providerUid = (dict["providerUid"] as? String) ?? ""
        self.status = dict["status"] as? String ?? ""
        self.revision = (dict["revision"] as? NSNumber)?.intValue ?? 1
        self.disputeReason = (dict["disputeReason"] as? String) ?? ""
        self.resolutionNote = (dict["resolutionNote"] as? String) ?? ""
        let reason = dict["statusReason"] as? String ?? ""
        statusReason = reason == disputeReason || reason == resolutionNote ? "" : reason
    }

    static var locale: Locale { Locale(identifier: Language.isRTL() ? "ar_QA" : "en_QA") }
    var reference: String { "#" + String(id.suffix(8)) }
    var title: String {
        if !serviceTitle.isEmpty { return serviceTitle }
        return serviceId.isEmpty ? PPServiceText("Service_Type_Service") : serviceId
    }
    var customer: String { customerName.isEmpty ? PPServiceText("ppsvc_unspecified") : customerName }
    var provider: String {
        if !providerName.isEmpty { return providerName }
        return PPServiceText(providerUid == PPServiceOfficialOwnerID ? "svc_first_party" : "ppsvc_unspecified")
    }
    var symbol: String {
        if category == PPServiceText("Service_Type_Grooming") { return "scissors" }
        if category == PPServiceText("Service_Type_Training") { return "graduationcap.fill" }
        return PPServiceSpecialtyPreset.curated.first { preset in
            [preset.id, preset.nameAr, preset.nameEn].contains { $0.caseInsensitiveCompare(category) == .orderedSame }
        }?.iconName ?? "pawprint"
    }
    var isTerminal: Bool {
        ["completed", "declined", "cancelled_by_customer", "cancelled_by_provider", "cancelled_by_admin"].contains(status)
    }
}

// MARK: - Service request queue

// Use darker text on the pale status fills and a lighter accent on dark cards.
private enum PPRequestInk {
    static func accent(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 1, green: 0.52, blue: 0.64) : AdminSurface.primaryPressed
    }

    static func destructive(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 1, green: 0.60, blue: 0.58) : Color(red: 0.69, green: 0.18, blue: 0.15)
    }
}

private struct PPRequestStatus: View {
    let status: String
    var badge = false
    @Environment(\.colorScheme) private var scheme

    private var label: String {
        switch status {
        case "requested", "accepted", "in_progress", "completed", "disputed", "declined",
             "cancelled_by_admin", "cancelled_by_customer", "cancelled_by_provider":
            return PPServiceText("svc_" + status)
        default:
            return PPServiceText("svc_status_unavailable")
        }
    }

    private var style: (symbol: String, ink: Color, fill: Color) {
        let dark = scheme == .dark
        switch status {
        case "requested":
            return ("clock", dark ? .yellow : Color(red: 0.61, green: 0.32, blue: 0), AdminSurface.amber)
        case "accepted", "in_progress":
            let ink = dark ? Color(red: 0.61, green: 0.77, blue: 1) : Color(red: 0.18, green: 0.34, blue: 0.70)
            return (status == "accepted" ? "calendar" : "play.circle", ink, .blue)
        case "completed":
            return ("checkmark.circle", dark ? .mint : Color(red: 0.04, green: 0.46, blue: 0.32), AdminSurface.emerald)
        case "disputed", "declined":
            return (status == "disputed" ? "exclamationmark.bubble" : "xmark.circle",
                    PPRequestInk.destructive(scheme), AdminSurface.danger)
        default:
            return ("minus.circle", AdminSurface.secondaryText, AdminSurface.secondaryText)
        }
    }

    var body: some View {
        let tone = style
        HStack(spacing: 5) {
            Image(systemName: tone.symbol).font(.caption).accessibilityHidden(true)
            Text(label)
                .font(badge ? AdminType.subheadlineBold : AdminType.footnoteBold)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(tone.ink)
        .padding(.horizontal, badge ? 10 : 0).padding(.vertical, badge ? 5 : 0)
        .background(tone.fill.opacity(badge ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 11))
    }
}

private struct PPRequestReference: View {
    let request: PPAdminServiceRequestItem

    var body: some View {
        Text(verbatim: "\u{2066}" + request.reference + "\u{2069}")
            .font(.caption.monospaced().weight(.semibold))
            .foregroundStyle(AdminSurface.secondaryText)
            .accessibilityLabel(PPServiceText("svc_request_number") + " " + request.reference)
    }
}

// Move the value below its label when a pair cannot fit at its natural width.
private struct PPRequestPair<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                leading().fixedSize()
                Spacer(minLength: 0)
                trailing().fixedSize()
            }
            VStack(alignment: .leading, spacing: 3) {
                leading()
                trailing()
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct PPRequestSummary: View {
    let request: PPAdminServiceRequestItem
    let isSelected: Bool
    @Environment(\.colorScheme) private var scheme

    private var appointment: String {
        let time = request.preferred?.formatted(.dateTime.day().month(.abbreviated).hour().minute()
            .locale(PPAdminServiceRequestItem.locale))
        return [request.pet, time ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                PPRequestPair {
                    Text(request.title).font(AdminType.title3)
                } trailing: {
                    PPRequestReference(request: request)
                }
                PPRequestPair {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(PPServiceText("svc_customer")).font(AdminType.captionBold)
                            .foregroundStyle(AdminSurface.secondaryText)
                        Text(request.customer).font(AdminType.subheadlineBold)
                    }
                } trailing: {
                    Text(request.price).font(AdminType.subheadlineBold)
                }
                PPRequestPair {
                    PPRequestStatus(status: request.status)
                } trailing: {
                    if !appointment.isEmpty {
                        Label(appointment, systemImage: request.pet.isEmpty ? "calendar" : "pawprint")
                            .font(AdminType.footnote).foregroundStyle(AdminSurface.secondaryText)
                    }
                }
            }
            Image(systemName: isSelected ? "checkmark.circle.fill" : "chevron.forward")
                .font(isSelected ? .body : .caption.weight(.semibold))
                .foregroundStyle(isSelected ? PPRequestInk.accent(scheme) : AdminSurface.secondaryText)
                .frame(width: 20).accessibilityHidden(true)
        }
        .foregroundStyle(AdminSurface.primaryText)
        .multilineTextAlignment(.leading)
        .padding(.vertical, 14).padding(.horizontal, 13)
        .background {
            RoundedRectangle(cornerRadius: 17, style: .continuous)
                .fill(AdminSurface.primarySoft.opacity(isSelected ? 0.55 : 0))
                .overlay {
                    RoundedRectangle(cornerRadius: 17, style: .continuous)
                        .strokeBorder(PPRequestInk.accent(scheme).opacity(isSelected ? 0.46 : 0), lineWidth: 1.25)
                }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct PPRequestCard<Actions: View>: View {
    let request: PPAdminServiceRequestItem
    let assignedElsewhere: Bool
    let history: (() -> Void)?
    var chat: (() -> Void)? = nil
    var openingChat = false
    var chatFailed = false
    var pinsActions = false
    @ViewBuilder let actions: () -> Actions
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if pinsActions {
                // Only long details need their own scroll area. The commands stay within reach.
                ViewThatFits(in: .vertical) {
                    details.fixedSize(horizontal: false, vertical: true)
                    ScrollView { details }
                        .scrollBounceBehavior(.basedOnSize)
                }
                actions().fixedSize(horizontal: false, vertical: true).layoutPriority(1)
            } else {
                details
                actions()
            }
        }
        .font(AdminType.body).foregroundStyle(AdminSurface.primaryText)
        .padding(17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AdminSurface.card, in: RoundedRectangle(cornerRadius: 23, style: .continuous))
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 7) {
                PPRequestPair {
                    PPRequestStatus(status: request.status, badge: true)
                } trailing: {
                    PPRequestReference(request: request).textSelection(.enabled)
                }
                service
            }
            people
            if chatFailed {
                Label(PPServiceText("svc_chat_failed"), systemImage: "exclamationmark.circle")
                    .font(AdminType.footnote).foregroundStyle(PPRequestInk.destructive(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if hasFacts {
                Divider()
                facts
            }
        }
    }

    private var service: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            if !typeSize.isAccessibilitySize {
                PPServiceThumbnail(imageURL: request.imageURL, size: 54) {
                    Image(systemName: request.symbol)
                        .font(.system(size: 25, weight: .medium))
                        .foregroundStyle(PPRequestInk.accent(scheme))
                        .frame(width: 54, height: 54)
                        .background(AdminSurface.primarySoft.opacity(0.7), in: RoundedRectangle(cornerRadius: 17))
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                if !request.category.isEmpty, request.category != request.title {
                    Text(request.category).font(AdminType.footnote)
                        .foregroundStyle(AdminSurface.secondaryText)
                }
                Text(request.title).font(AdminType.title2).accessibilityAddTraits(.isHeader)
                Text(request.price).font(AdminType.headline)
                    .accessibilityLabel(PPServiceText("svc_price") + " " + request.price)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let history {
                Button(action: history) {
                    HStack(spacing: 5) {
                        Image(systemName: "clock.arrow.circlepath").font(.footnote).accessibilityHidden(true)
                        Text(PPServiceText("svc_history")).font(AdminType.subheadlineBold)
                    }
                    .foregroundStyle(PPRequestInk.accent(scheme))
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(PPServicePressStyle()).layoutPriority(1)
            }
        }
    }

    private var people: some View {
        let stacked = typeSize >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                             : AnyLayout(HStackLayout(alignment: .top, spacing: 13))
        return layout {
            HStack(spacing: 6) {
                person("svc_customer", symbol: "person", name: request.customer)
                if let chat {
                    Button(action: chat) {
                        ZStack {
                            if openingChat {
                                ProgressView()
                            } else {
                                Image(systemName: "bubble.left.and.bubble.right.fill")
                                    .font(.body).foregroundStyle(PPRequestInk.accent(scheme))
                            }
                        }
                        .frame(width: 44, height: 44)
                        .background(AdminSurface.primarySoft.opacity(0.7), in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(PPServicePressStyle())
                    .accessibilityLabel(PPServiceText(openingChat ? "svc_chat_opening" : "svc_chat_customer"))
                    .accessibilityValue(request.customer)
                    .accessibilityIdentifier("admin.serviceRequests.customerChat")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !stacked { Divider() }
            person("svc_provider", symbol: "storefront", name: request.provider)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func person(_ key: String, symbol: String, name: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.footnote).accessibilityHidden(true)
                Text(PPServiceText(key)).font(AdminType.footnote)
            }.foregroundStyle(AdminSurface.secondaryText)
            Text(name).font(AdminType.headline)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var hasFacts: Bool {
        request.createdAt != nil || !request.statusReason.isEmpty ||
        !request.location.isEmpty || !request.pet.isEmpty || request.preferred != nil ||
        !request.notes.isEmpty || assignedElsewhere || !request.disputeReason.isEmpty || !request.resolutionNote.isEmpty
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 10) {
            fact("svc_location", "mappin.and.ellipse", request.location)
            fact("svc_pet", "pawprint", request.pet)
            if let date = request.preferred {
                fact("svc_time", "calendar", date.formatted(.dateTime.day().month().year().hour().minute()
                    .locale(PPAdminServiceRequestItem.locale)), showTitle: true)
            }
            fact("svc_notes", "note.text", request.notes)
            if let created = request.createdAt {
                fact("svc_request_created", "clock", created.formatted(.dateTime.day().month().year().hour().minute()
                    .locale(PPAdminServiceRequestItem.locale)), showTitle: true)
            }
            if assignedElsewhere {
                Label(PPServiceText("svc_assigned"), systemImage: "person.crop.circle")
                    .font(AdminType.footnote).foregroundStyle(AdminSurface.secondaryText)
            }
            fact("svc_status_reason", "info.circle", request.statusReason, showTitle: true)
            fact("svc_dispute_reason", "exclamationmark.bubble", request.disputeReason, showTitle: true)
                .foregroundStyle(PPRequestInk.destructive(scheme))
            fact("svc_decision", "checkmark.seal", request.resolutionNote, showTitle: true)
        }
    }

    @ViewBuilder private func fact(_ key: String, _ symbol: String, _ value: String, showTitle: Bool = false) -> some View {
        if !value.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: symbol).font(.subheadline).frame(width: 18)
                    .foregroundStyle(AdminSurface.secondaryText)
                Text(showTitle ? PPServiceText(key) + " · " + value : value)
                    .font(AdminType.callout).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(PPServiceText(key) + " " + value)
        }
    }
}

private struct PPAdminRequestHistory: View {
    let requestID: String
    private struct Change: Identifiable {
        let id: String
        let status: String
        let date: Date
    }
    @State private var changes: [Change]?
    @State private var errorText: String?
    @State private var generation = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let errorText {
                Text(errorText).font(AdminType.body).foregroundStyle(AdminSurface.primaryText)
                Button(PPServiceText("svc_retry")) { load() }.frame(minHeight: 44)
            } else if let changes {
                if changes.isEmpty {
                    Text(PPServiceText("svc_no_history")).font(AdminType.body)
                }
                ForEach(changes) { change in
                    if change.id != changes.first?.id { Divider() }
                    PPRequestPair {
                        PPRequestStatus(status: change.status)
                    } trailing: {
                        Text(change.date, format: .dateTime.day().month().year().hour().minute())
                            .font(AdminType.footnote).foregroundStyle(AdminSurface.secondaryText)
                    }
                    .accessibilityElement(children: .combine)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(17).background(AdminSurface.card, in: RoundedRectangle(cornerRadius: 23))
        .onAppear { load() }
        .onDisappear { generation = UUID() }
    }

    private func load() {
        let token = UUID()
        generation = token
        errorText = nil
        changes = nil
        PPServiceManager.shared().loadRequestHistory(requestID) { data, error in
            guard generation == token else { return }
            errorText = error?.localizedDescription
            changes = data.compactMap { row in
                guard let id = row["id"] as? String, let status = row["status"] as? String, let date = row["date"] as? Date else { return nil }
                return Change(id: id, status: status, date: date)
            }
        }
    }
}

struct PPAdminServiceRequestsView: View {
    private struct PanelTarget: Identifiable {
        let id: String
        let actorUID: String
        let panel: Panel
    }

    private enum Panel {
        case history, confirm(String, Int), resolve(Int)

        var title: String {
            switch self {
            case .history: return PPServiceText("svc_request_history")
            case .confirm(let operation, _): return PPServiceText("svc_" + operation)
            case .resolve: return PPServiceText("svc_admin_resolve")
            }
        }

        var dismissTitle: String {
            switch self {
            case .confirm, .resolve: return PPServiceText("Cancel")
            case .history: return PPServiceText("svc_done")
            }
        }
    }

    let canManage: Bool
    let notification: PPAdminNotificationContext?
    let onBack: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var heroFocus: String?
    @State private var requests: [PPAdminServiceRequestItem] = []
    @State private var registration: (any ListenerRegistration)? = nil
    @State private var errorMessage: String? = nil
    @State private var lane = "care"
    @State private var listeningUID: String?
    @State private var pageSize = 40
    @State private var loading = true
    @State private var generation = UUID()
    @State private var heroRequestID: String?
    @State private var panelTarget: PanelTarget?
    @State private var openingChat: UUID?
    @State private var chatFailed = false
    @State private var activeChat: AdminSupportChatLauncher.Presentation?
    @State private var resolutionStatus = ""
    @State private var resolutionNote = ""
    @State private var resolving = false
    @State private var operationError: String?

    init(canManage: Bool, notification: PPAdminNotificationContext? = nil, onBack: @escaping () -> Void) {
        self.canManage = canManage
        self.notification = notification
        self.onBack = onBack
        _lane = State(initialValue: notification == nil ? "care" : "detail")
    }

    private func load(keepingPage: Bool = false) {
        registration?.remove()
        let token = UUID()
        generation = token
        let uid = Auth.auth().currentUser?.uid
        if !keepingPage || listeningUID != uid {
            requests = []
            resetFocus()
        }
        listeningUID = uid
        loading = true
        errorMessage = nil
        operationError = nil
        let requestID = lane == "detail" ? notification?.requestID : nil
        registration = PPServiceManager.shared().observeRequestLane(lane, limit: pageSize, requestID: requestID) { items, error in
            guard generation == token else { return }
            loading = false
            guard let uid, uid == Auth.auth().currentUser?.uid, notification?.isCurrent != false else {
                requests = []
                resetFocus()
                errorMessage = PPServiceText("Service_Error_NoPermission")
                return
            }
            errorMessage = error?.localizedDescription
            requests = (items ?? []).compactMap(PPAdminServiceRequestItem.init(dict:))
            if let heroRequestID, !requests.contains(where: { $0.id == heroRequestID }) {
                resetFocus()
            }
            if let requestID, error == nil {
                if requests.first?.id == requestID {
                    notification?.acknowledgeIfCurrent()
                } else {
                    errorMessage = PPServiceText("svc_unavailable")
                }
            }
        }
    }

    private func isCare(_ req: PPAdminServiceRequestItem) -> Bool {
        lane == "care" || (lane == "detail" && req.providerUid == PPServiceOfficialOwnerID && req.status != "disputed")
    }

    private var managerUID: String? {
        guard canManage, notification?.isCurrent != false,
              let uid = listeningUID, !uid.isEmpty, uid == Auth.auth().currentUser?.uid,
              PPServiceManager.shared().currentAdminCanManageServices() else { return nil }
        return uid
    }

    private func actions(_ req: PPAdminServiceRequestItem) -> [String] {
        guard isCare(req), let uid = managerUID,
              req.customerUid != uid, req.providerUid == PPServiceOfficialOwnerID,
              req.operatorUID.isEmpty || req.operatorUID == uid else { return [] }
        switch req.status {
        case "requested": return ["accept", "decline", "cancel_by_provider"]
        case "accepted": return ["start", "complete", "cancel_by_provider"]
        case "in_progress": return ["complete", "cancel_by_provider"]
        default: return []
        }
    }

    private var accent: Color { PPRequestInk.accent(scheme) }
    private var destructive: Color { PPRequestInk.destructive(scheme) }
    private var lanes: [String] {
        notification == nil ? ["care", "review", "all"] : ["detail", "care", "review", "all"]
    }

    // A tap takes priority over automatic promotion. Always resolve the ID
    // against the current snapshot so status and permissions stay fresh.
    private var lead: PPAdminServiceRequestItem? {
        if let heroRequestID, let focused = requests.first(where: { $0.id == heroRequestID }) {
            return focused
        }
        if lane == "care", let waiting = requests.first(where: {
            $0.status == "requested" && actions($0).contains("accept")
        }) { return waiting }
        return requests.first
    }

    private func canResolve(_ req: PPAdminServiceRequestItem) -> Bool {
        guard !isCare(req), let uid = managerUID,
              ![req.operatorUID, req.providerUid, req.customerUid].contains(uid) else { return false }
        return ["requested", "accepted", "in_progress", "disputed"].contains(req.status)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            queue
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 17)
        .frame(maxWidth: 680).frame(maxWidth: .infinity)
        .background(AdminSurface.background.ignoresSafeArea())
        .foregroundStyle(AdminSurface.primaryText)
        .tint(accent)
        .sheet(item: $panelTarget) { requestPanel($0) }
        .fullScreenCover(item: $activeChat) { chat in
            SupportThreadView(thread: chat.thread, currentUID: chat.currentUID, canManage: chat.canManage)
                .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
                .navigationBarHidden(true)
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .environment(\.locale, PPAdminServiceRequestItem.locale)
        .onAppear { if registration == nil { load(keepingPage: true) } }
        .onChange(of: lane) { _, _ in pageSize = 40; load() }
        .onDisappear {
            openingChat = nil
            generation = UUID()
            registration?.remove()
            registration = nil
        }
    }

    private func resetFocus() {
        heroRequestID = nil
        heroFocus = nil
        openingChat = nil
        chatFailed = false
    }

    private func focus(_ id: String) {
        guard panelTarget == nil, requests.contains(where: { $0.id == id }) else { return }
        if heroRequestID != id {
            openingChat = nil
            chatFailed = false
        }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            heroRequestID = id
        }
        heroFocus = id
    }

    // Command Center hides the system bar. Equal side insets center the title in either direction.
    private var header: some View {
        filterTitle
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 52)
            .overlay(alignment: .leading) {
                AdminSquircleBackButton(action: onBack)
                    .accessibilityIdentifier("admin.serviceRequests.back")
                    .accessibilitySortPriority(1)
            }
            .padding(.top, 8)
            .padding(.bottom, 12)
    }

    private var filterTitle: some View {
        let title = PPServiceText("svc_requests")
        let selection = PPServiceText("svc_" + lane)
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let choices = lanes.map { value in
            PPMenuHelperItem(id: value, title: PPServiceText("svc_" + value), isSelected: value == lane)
        }
        return PPMenuHelper(
            title: title,
            items: choices,
            accessibilityLabel: title,
            accessibilityValue: selection,
            accessibilityIdentifier: "admin.serviceRequests.lane." + lane,
            accessibilityTraits: [.button, .header],
            onSelect: { item in
                guard !resolving, lane != item.id, lanes.contains(item.id) else { return }
                lane = item.id
            }
        ) {
            ViewThatFits(in: .horizontal) {
                filterLabel(title: title, selection: selection, compact: false)
                    .fixedSize()
                filterLabel(title: title, selection: selection, compact: true)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 5)
            .frame(minHeight: 44)
            .background(AdminSurface.card, in: shape)
            .overlay(shape.strokeBorder(AdminSurface.hairline, lineWidth: 0.8))
        }
        .disabled(resolving)
    }

    private func filterLabel(title: String, selection: String, compact: Bool) -> some View {
        let valueOnly = compact && typeSize.isAccessibilitySize
        let selectionFont = compact && !valueOnly
            ? AdminType.subheadlineBold
            : Font.custom("Beiruti-Bold", size: 18, relativeTo: .headline)
        return HStack(spacing: compact ? 6 : 10) {
            if !valueOnly {
                Text(title)
                    .font(compact ? AdminType.subheadlineBold : AdminType.headline)
                    .foregroundStyle(AdminSurface.primaryText)
                Rectangle().fill(AdminSurface.hairline)
                    .frame(width: 1, height: 20)
                    .accessibilityHidden(true)
            }
            HStack(spacing: compact ? 6 : 9) {
                Text(selection).font(selectionFont)
                Image(systemName: "chevron.down")
                    .font(.system(size: compact ? 11 : 13, weight: .semibold))
                    .fixedSize()
            }
            .foregroundStyle(accent)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, compact ? 8 : 14)
    }

    @ViewBuilder private var queue: some View {
        if loading && requests.isEmpty {
            ProgressView().frame(maxWidth: .infinity, minHeight: 120)
        } else if let errorMessage {
            ScrollView {
                VStack(spacing: 10) {
                    Label(errorMessage, systemImage: "exclamationmark.circle").font(AdminType.body)
                    Button(PPServiceText("svc_retry")) { load() }.font(AdminType.headline).frame(minHeight: 44)
                }
                .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.vertical, 32)
            }
            .scrollBounceBehavior(.basedOnSize)
        } else if let lead {
            GeometryReader { space in
                let hasList = requests.count > 1
                let limit = space.size.height * (hasList ? 0.61 : 1)
                VStack(alignment: .leading, spacing: 13) {
                    hero(lead, heightLimit: limit)
                        .frame(maxHeight: limit, alignment: .top)
                        .layoutPriority(1)
                    if hasList {
                        requestList(selectedID: lead.id)
                            .id(lane)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        } else {
            Label(PPServiceText("svc_empty"), systemImage: "tray")
                .font(AdminType.body).foregroundStyle(AdminSurface.secondaryText)
                .frame(maxWidth: .infinity, minHeight: 120)
        }
    }

    private func hero(_ request: PPAdminServiceRequestItem, heightLimit: CGFloat) -> some View {
        ZStack(alignment: .top) {
            Group {
                if typeSize.isAccessibilitySize || heightLimit < 240 {
                    // Leave the list usable even if the controls alone need most of the card.
                    ScrollView { card(request, pinsActions: false) }
                        .scrollBounceBehavior(.basedOnSize)
                } else {
                    card(request, pinsActions: true)
                }
            }
            .id(request.id)
            .transition(.opacity)
            .accessibilityElement(children: .contain)
            .accessibilityFocused($heroFocus, equals: request.id)
        }
    }

    private func requestList(selectedID: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(PPServiceText("svc_request_list")).font(AdminType.title3)
                    .padding(.horizontal, 3).accessibilityAddTraits(.isHeader)
                LazyVStack(spacing: 0) {
                    ForEach(requests) { req in
                        let active = req.id == selectedID
                        Button { focus(req.id) } label: {
                            PPRequestSummary(request: req, isSelected: active)
                        }
                        .buttonStyle(PPServicePressStyle())
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .accessibilityHint(PPServiceText("svc_select_request_hint"))
                        .overlay(alignment: .bottom) {
                            if req.id != requests.last?.id && !active { Divider().padding(.horizontal, 13) }
                        }
                    }
                }
                .padding(5)
                .background(AdminSurface.card, in: RoundedRectangle(cornerRadius: 23, style: .continuous))

                if loading {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 48)
                } else if requests.count >= pageSize {
                    Button {
                        pageSize += 40
                        load(keepingPage: true)
                    } label: {
                        Text(PPServiceText("svc_more")).font(AdminType.headline)
                            .foregroundStyle(accent).frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(PPServicePressStyle())
                }
            }
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .accessibilityIdentifier("admin.serviceRequests.queue")
    }

    private func card(_ req: PPAdminServiceRequestItem, pinsActions: Bool) -> some View {
        let assigned = isCare(req) && !req.isTerminal && !req.operatorUID.isEmpty &&
            req.operatorUID != Auth.auth().currentUser?.uid
        let options = actions(req)
        let chat: (() -> Void)? = canMessage(req) ? { openChat(for: req) } : nil
        return PPRequestCard(request: req, assignedElsewhere: assigned, history: { present(.history, for: req) },
                             chat: chat, openingChat: openingChat != nil, chatFailed: chatFailed && chat != nil,
                             pinsActions: pinsActions) {
            if let primary = options.first {
                HStack(spacing: 10) {
                    actionButton(PPServiceText("svc_" + primary), symbol: primary == "start" ? "play.fill" : "checkmark") {
                        present(.confirm(primary, req.revision), for: req)
                    }
                    if options.count > 1 { moreActions(Array(options.dropFirst()), for: req) }
                }
            } else if canResolve(req) {
                actionButton(PPServiceText("svc_resolve"), symbol: "checkmark.seal") {
                    resolutionStatus = ""
                    resolutionNote = ""
                    present(.resolve(req.revision), for: req)
                }
            }
        }
        .disabled(openingChat != nil)
    }

    private func moreActions(_ operations: [String], for req: PPAdminServiceRequestItem) -> some View {
        let items = operations.map { op in
            PPMenuHelperItem(
                id: op, title: PPServiceText("svc_" + op),
                systemImage: op == "complete" ? "checkmark.circle" :
                    (op == "decline" ? "xmark.circle" : "calendar.badge.minus"),
                role: isNegative(op) ? .destructive : .standard
            )
        }
        return PPMenuHelper(
            title: req.reference,
            items: items,
            accessibilityLabel: PPServiceText("svc_request_actions"),
            accessibilityValue: req.reference,
            accessibilityIdentifier: "admin.serviceRequests.moreActions",
            onSelect: { item in
                guard operations.contains(item.id) else { return }
                present(.confirm(item.id, req.revision), for: req)
            }
        ) {
            Image(systemName: "ellipsis")
                .font(.body.bold()).foregroundStyle(accent)
                .frame(width: 54, height: 48)
                .background(AdminSurface.primarySoft.opacity(0.65), in: RoundedRectangle(cornerRadius: 15))
        }
        .id(req.revision)
        .disabled(resolving)
    }

    private func isNegative(_ operation: String) -> Bool {
        ["decline", "cancel_by_provider"].contains(operation)
    }

    private func actionButton(_ title: String, symbol: String? = nil,
                              destructiveAction: Bool = false, perform: @escaping () -> Void) -> some View {
        let fill = scheme == .dark ? Color(red: 1, green: 0.58, blue: 0.69) : AdminSurface.primary
        let ink = scheme == .dark ? Color(red: 0.16, green: 0.05, blue: 0.09) : Color.white
        return Button(role: destructiveAction ? .destructive : nil, action: perform) {
            HStack(spacing: 7) {
                if let symbol { Image(systemName: symbol).font(.footnote.bold()).accessibilityHidden(true) }
                Text(title).font(AdminType.headline).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(ink)
            .background(destructiveAction ? destructive : fill, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PPServicePressStyle())
        .disabled(resolving)
    }

    // Service operators can only initiate official customer support for their own actionable work.
    private func canMessage(_ req: PPAdminServiceRequestItem) -> Bool {
        guard !actions(req).isEmpty, let uid = listeningUID,
              !req.customerUid.isEmpty, req.customerUid != PPServiceOfficialOwnerID,
              req.customerUid == req.customerUid.trimmingCharacters(in: .whitespacesAndNewlines),
              !req.customerUid.contains("/"), PPServiceManager.shared().currentAdminCanReadServices()
        else { return false }
        let caps = AdminSupportChatLauncher.currentStaffCapabilities()
        return caps.staffUID == uid && caps.canManage
    }

    private func openChat(for req: PPAdminServiceRequestItem) {
        guard openingChat == nil, activeChat == nil, panelTarget == nil, !resolving,
              let uid = listeningUID, let current = lead, current.id == req.id,
              current.customerUid == req.customerUid, canMessage(current) else { return }
        let token = UUID()
        heroRequestID = current.id
        openingChat = token
        chatFailed = false
        AdminSupportChatLauncher.openCustomerChat(
            customerUID: current.customerUid, customerName: current.customerName, customerPhotoURL: nil,
            orderID: nil, requestID: current.id, sourceScreen: "service_requests"
        ) { result in
            guard openingChat == token else { return }
            openingChat = nil
            guard let latest = lead, latest.id == current.id, latest.customerUid == current.customerUid,
                  listeningUID == uid, canMessage(latest) else { return }
            guard case .success(let chat) = result, chat.currentUID == uid, chat.canManage,
                  !chat.thread.isPartnerSupport, chat.thread.customerID == latest.customerUid,
                  chat.thread.id == AdminSupportChatLauncher.canonicalCustomerThreadID(customerUID: latest.customerUid)
            else {
                chatFailed = true
                return
            }
            activeChat = chat
        }
    }

    // The hero selection is independent of the request and revision being confirmed.
    private func present(_ next: Panel, for req: PPAdminServiceRequestItem) {
        guard !resolving, panelTarget == nil, openingChat == nil, lead?.id == req.id else { return }
        guard let uid = listeningUID, uid == Auth.auth().currentUser?.uid,
              PPServiceManager.shared().currentAdminCanReadServices(), notification?.isCurrent != false else {
            generation = UUID()
            registration?.remove()
            registration = nil
            loading = false
            requests = []
            errorMessage = PPServiceText("Service_Error_NoPermission")
            return
        }
        heroRequestID = req.id
        operationError = nil
        panelTarget = PanelTarget(id: req.id, actorUID: uid, panel: next)
    }

    private func closePanel() {
        guard !resolving else { return }
        operationError = nil
        panelTarget = nil
    }

    private func requestPanel(_ selection: PanelTarget) -> some View {
        let panel = selection.panel
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if typeSize.isAccessibilitySize {
                        Text(panel.title).font(AdminType.title2).accessibilityAddTraits(.isHeader)
                    }
                    if let errorMessage {
                        Text(errorMessage).font(AdminType.body)
                    } else if let req = requests.first(where: { $0.id == selection.id }),
                              notification?.isCurrent != false, selection.actorUID == Auth.auth().currentUser?.uid {
                        panelContent(req, panel: panel)
                    } else {
                        Text(PPServiceText("svc_stale")).font(AdminType.body)
                    }
                }
                .padding(17).frame(maxWidth: 680).frame(maxWidth: .infinity, alignment: .center)
            }
            .id(panel.title)
            .scrollDismissesKeyboard(.interactively)
            .foregroundStyle(AdminSurface.primaryText)
            .background(AdminSurface.background.ignoresSafeArea())
            .navigationTitle(typeSize.isAccessibilitySize ? "" : panel.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(panel.dismissTitle) { closePanel() }
                        .disabled(resolving)
                }
            }
        }
        .tint(accent)
        .interactiveDismissDisabled(resolving)
        .presentationDragIndicator(.visible)
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
    }

    @ViewBuilder private func panelContent(_ req: PPAdminServiceRequestItem, panel: Panel) -> some View {
        switch panel {
        case .history:
            PPRequestPair {
                Text(req.title).font(AdminType.title3)
            } trailing: {
                PPRequestReference(request: req)
            }
            PPAdminRequestHistory(requestID: req.id).id(req.revision)
        case .confirm(let op, let revision):
            PPRequestCard(request: req, assignedElsewhere: false, history: nil) {
                if resolving {
                    progress
                } else if req.revision != revision || !actions(req).contains(op) {
                    stale
                } else {
                    if let operationError { failure(operationError) }
                    actionButton(PPServiceText("svc_confirm"), destructiveAction: isNegative(op)) {
                        submit(req.id, revision: revision, operation: op)
                    }
                }
            }
        case .resolve(let revision):
            resolutionForm(req, revision: revision)
        }
    }

    private var progress: some View {
        ProgressView(PPServiceText("svc_pending")).frame(maxWidth: .infinity, minHeight: 48)
    }

    private var stale: some View { failure(PPServiceText("svc_stale")) }

    private func failure(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.circle").font(AdminType.callout)
            .foregroundStyle(destructive).fixedSize(horizontal: false, vertical: true)
    }

    private var validResolution: Bool {
        ["completed", "cancelled_by_admin"].contains(resolutionStatus) &&
        resolutionNote.utf16.count <= 800 &&
        !resolutionNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func resolutionForm(_ req: PPAdminServiceRequestItem, revision: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            PPRequestPair {
                Text(req.title).font(AdminType.title3)
            } trailing: {
                PPRequestReference(request: req)
            }
            if resolving {
                progress
            } else if req.revision != revision || !canResolve(req) {
                stale
            } else {
                Picker(PPServiceText("svc_decision"), selection: $resolutionStatus) {
                    Text(PPServiceText("svc_choose")).tag("")
                    Text(PPServiceText("svc_completed")).tag("completed")
                    Text(PPServiceText("svc_cancelled_by_admin")).tag("cancelled_by_admin")
                }
                .pickerStyle(.menu).frame(minHeight: 44)
                TextField(PPServiceText("svc_resolution_note_required"), text: $resolutionNote, axis: .vertical)
                    .lineLimit(2...6).font(AdminType.body).padding(12)
                    .background(AdminSurface.background, in: RoundedRectangle(cornerRadius: 12))
                if resolutionNote.utf16.count > 800 { failure(PPServiceText("svc_resolution_limit")) }
                if let operationError { failure(operationError) }
                actionButton(PPServiceText("svc_confirm_resolution"), destructiveAction: resolutionStatus == "cancelled_by_admin") {
                    submit(req.id, revision: revision, operation: "admin_resolve")
                }
                .disabled(!validResolution)
                .opacity(validResolution ? 1 : 0.5)
            }
        }
        .padding(17)
        .background(AdminSurface.card, in: RoundedRectangle(cornerRadius: 23))
    }

    private func submit(_ id: String, revision: Int, operation: String) {
        guard !resolving else { return }
        let review = operation == "admin_resolve"
        guard let panelTarget, panelTarget.id == id, errorMessage == nil, notification?.isCurrent != false,
              panelTarget.actorUID == Auth.auth().currentUser?.uid,
              let current = requests.first(where: { $0.id == id && $0.revision == revision }),
              review ? (canResolve(current) && validResolution) : actions(current).contains(operation) else {
            operationError = PPServiceText("svc_stale")
            return
        }
        operationError = nil
        resolving = true
        if review {
            PPServiceManager.shared().resolveServiceRequest(
                id: id, expectedRevision: revision, resolutionStatus: resolutionStatus,
                resolutionNote: resolutionNote
            ) { error in finish(error) }
        } else {
            PPServiceManager.shared().operateRequest(id, operation: operation, revision: revision) { error in
                finish(error)
            }
        }
    }

    private func finish(_ error: Error?) {
        resolving = false
        if let error {
            operationError = error.localizedDescription
        } else {
            panelTarget = nil
        }
    }
}
