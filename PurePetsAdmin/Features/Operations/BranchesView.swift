//
//  BranchesView.swift
//  PurePetsAdmin
//
//  AXIOM OMEGA 1.3.0 (AXO) × FIRECORE — Branches Operations Command Ledger.
//  Architecture (M5 — Operational Readiness Command Ledger + Dual-Wing Studio):
//  - All mutations route exclusively through FIRECORE `adminBranchCommand`
//    (atomic RBAC/scope revalidation, optimistic `expectedRevision`, mutual exclusion,
//    soft-archive `isDeleted`, and durable server `auditLogs`). Zero direct Firestore writes.
//  - Authoritative `AppConfigCol/ConsumerStockConfig` real-time listener surfaces live
//    consumer-stock branch identity and `syncState` (`active` / `syncing` / `failed`) with 1-tap retry.
//  - Honest 5-pillar metadata readiness telemetry & `Needs Attention` filter across iPhone & iPad.
//  - Full Qatar Blue Plate, Capabilities Matrix, Branch Manager, Compliance (CR/TIN/Hours),
//    and Revision/Audit ledger in the iPad Dual-Wing Inspector.
//  - 100% Beiruti typography, bidirectional Arabic RTL / English LTR, bidi isolation,
//    AX1–AX5 Dynamic Type adaptation, VoiceOver semantics, and Reduce Motion safety.
//

import SwiftUI
@preconcurrency import FirebaseFirestore
import FirebaseAuth
@preconcurrency import FirebaseFunctions
import UIKit

// MARK: - Sendable & Identifiable Conformance

extension PPBranchModel: @unchecked Sendable, Identifiable {
    public var id: String { branchID }
}

// MARK: - Strict Brand Typography Engine (100% Beiruti)

enum BranchType {
    static let largeTitle = Font.custom("Beiruti-Bold", size: 34, relativeTo: .largeTitle)
    static let heroTitle = Font.custom("Beiruti-Bold", size: 28, relativeTo: .title)
    static let title2 = Font.custom("Beiruti-Bold", size: 22, relativeTo: .title2)
    static let title3 = Font.custom("Beiruti-Bold", size: 19, relativeTo: .title3)
    static let headline = Font.custom("Beiruti-Bold", size: 17, relativeTo: .headline)
    static let headlineMedium = Font.custom("Beiruti-Medium", size: 17, relativeTo: .headline)

    static let body = Font.custom("Beiruti-Regular", size: 16, relativeTo: .body)
    static let bodyMedium = Font.custom("Beiruti-Medium", size: 16, relativeTo: .body)
    static let bodyBold = Font.custom("Beiruti-Bold", size: 16, relativeTo: .body)
    static let callout = Font.custom("Beiruti-Regular", size: 15, relativeTo: .callout)
    static let calloutBold = Font.custom("Beiruti-Bold", size: 15, relativeTo: .callout)

    static let subheadline = Font.custom("Beiruti-Regular", size: 14, relativeTo: .subheadline)
    static let subheadlineMedium = Font.custom("Beiruti-Medium", size: 14, relativeTo: .subheadline)
    static let subheadlineBold = Font.custom("Beiruti-Bold", size: 14, relativeTo: .subheadline)
    static let footnote = Font.custom("Beiruti-Regular", size: 13, relativeTo: .footnote)
    static let footnoteMedium = Font.custom("Beiruti-Medium", size: 13, relativeTo: .footnote)
    static let footnoteBold = Font.custom("Beiruti-Bold", size: 13, relativeTo: .footnote)

    static let caption = Font.custom("Beiruti-Regular", size: 12, relativeTo: .caption)
    static let captionMedium = Font.custom("Beiruti-Medium", size: 12, relativeTo: .caption)
    static let captionBold = Font.custom("Beiruti-Bold", size: 12, relativeTo: .caption)
    static let micro = Font.custom("Beiruti-Medium", size: 11, relativeTo: .caption2)
    static let microBold = Font.custom("Beiruti-Bold", size: 11, relativeTo: .caption2)
    static let badgePill = Font.custom("Beiruti-Bold", size: 11, relativeTo: .caption2)

    static let telemetryValue = Font.custom("Beiruti-Bold", size: 22, relativeTo: .title2)
    static let telemetryLarge = Font.custom("Beiruti-Bold", size: 36, relativeTo: .largeTitle)
    static let chipText = Font.custom("Beiruti-Medium", size: 13, relativeTo: .caption)
    static let chipTextBold = Font.custom("Beiruti-Bold", size: 13, relativeTo: .caption)
    static let buttonTitle = Font.custom("Beiruti-Bold", size: 16, relativeTo: .headline)
}

// MARK: - Branch Filter Categories

enum BranchFilterCategory: String, CaseIterable, Identifiable {
    case all = "all"
    case active = "active"
    case needsAttention = "needsAttention"
    case inactive = "inactive"
    case defaultOnly = "default"
    case sharedStock = "shared"
    case perAgentStock = "perAgent"

    var id: String { rawValue }

    func title() -> String {
        switch self {
        case .all:
            return Language.get("Branches_Filter_All", alter: "الكل")
        case .active:
            return Language.get("Branches_Filter_Active", alter: "نشط")
        case .needsAttention:
            return Language.get("Branches_Filter_NeedsAttention", alter: "يحتاج استكمال")
        case .inactive:
            return Language.get("Branches_Filter_Inactive", alter: "غير نشط")
        case .defaultOnly:
            return Language.get("Branches_Filter_Default", alter: "الرئيسي")
        case .sharedStock:
            return Language.get("Branches_Filter_Shared", alter: "مخزون مشترك")
        case .perAgentStock:
            return Language.get("Branches_Filter_Separate", alter: "مخزون الوكيل")
        }
    }

    func icon() -> String {
        switch self {
        case .all: return "square.grid.2x2.fill"
        case .active: return "checkmark.circle.fill"
        case .needsAttention: return "exclamationmark.triangle.fill"
        case .inactive: return "pause.circle.fill"
        case .defaultOnly: return "star.fill"
        case .sharedStock: return "shippingbox.fill"
        case .perAgentStock: return "person.2.fill"
        }
    }
}

enum ConsumerStockSyncState: String {
    var title: String {
        switch self {
        case .active: return Language.get("Branches_SyncStatus_Active", alter: nil)
        case .syncing: return Language.get("Branches_SyncStatus_Syncing", alter: nil)
        case .failed: return Language.get("Branches_SyncStatus_Failed", alter: nil)
        case .unknown: return Language.get("Branches_SyncStatus_Unknown", alter: nil)
        }
    }

    case unknown
    case active
    case syncing
    case failed
}

// MARK: - Branch List ViewModel (FIRECORE Authority Bound)

@MainActor
final class AdminBranchesViewModel: ObservableObject {
    @Published private(set) var branches: [PPBranchModel] = []
    @Published private(set) var filteredBranches: [PPBranchModel] = []
    @Published private(set) var agentCounts: [String: Int] = [:]
    @Published private(set) var authoritativeConsumerBranchID: String? = nil
    @Published private var configSyncState: ConsumerStockSyncState = .unknown
    @Published private var confirmedConsumerIDs = Set<String>()
    var consumerStockSyncState: ConsumerStockSyncState {
        guard let target = authoritativeConsumerBranchID else { return .unknown }
        if configSyncState == .active && !confirmedConsumerIDs.contains(target) { return .unknown }
        return configSyncState
    }
    @Published private(set) var consumerStockSyncError: String? = nil
    @Published private(set) var isCommandBusy: Bool = false
    @Published var searchText: String = ""
    @Published var selectedFilter: BranchFilterCategory = .all
    @Published var selectedBranchID: String? = nil
    @Published private(set) var isLoading: Bool = true
    @Published private(set) var errorMessage: String? = nil
    @Published private(set) var canManage: Bool = false
    @Published private(set) var canManageConsumerStock = false

    private nonisolated(unsafe) var branchesListener: (any ListenerRegistration)?
    private nonisolated(unsafe) var agentsListener: (any ListenerRegistration)?
    private nonisolated(unsafe) var consumerStockConfigListener: (any ListenerRegistration)?

    var totalCount: Int { branches.count }
    var activeCount: Int { branches.filter { $0.isActive }.count }
    var inactiveCount: Int { branches.filter { !$0.isActive }.count }
    var needsAttentionCount: Int { branches.filter { branchNeedsAttention($0) }.count }
    var defaultBranch: PPBranchModel? { branches.first { $0.isDefault } }
    var totalAgentsCount: Int { agentCounts.values.reduce(0, +) }

    // Pickup defaults and branch flags do not select the customer's inventory.
    var consumerStockBranch: PPBranchModel? {
        guard let id = authoritativeConsumerBranchID else { return nil }
        return branches.first { $0.branchID == id }
    }

    func branchNeedsAttention(_ branch: PPBranchModel) -> Bool {
        !branch.hasCoordinates || branch.metadataReadinessScore() < 0.99
    }

    func isConsumerStockBranch(_ branch: PPBranchModel) -> Bool {
        guard let id = authoritativeConsumerBranchID else { return false }
        return branch.branchID == id
    }

    init() {
        evaluatePermissions()
    }

    deinit {
        branchesListener?.remove()
        agentsListener?.remove()
        consumerStockConfigListener?.remove()
    }

    func evaluatePermissions() {
        let staff = PPStaffAuth.shared().cachedCurrentStaff
        self.canManage = staff?.hasPermission(kStaffPermBranchesManage) ?? false
        canManageConsumerStock = canManage && staff?.hasPermission(kStaffPermStockManage) == true
            && staff?.hasGlobalScope() == true
    }

    func startListening() {
        stopListening()
        evaluatePermissions()
        isLoading = true
        errorMessage = nil

        let query = Firestore.firestore().collection(kPPBranchesCol).order(by: "createdAt", descending: true)
        branchesListener = query.addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isLoading = false
                self.confirmedConsumerIDs.removeAll()
                if let error {
                    self.errorMessage = error.localizedDescription
                    return
                }
                guard let documents = snapshot?.documents else { return }
                self.errorMessage = nil
                self.branches = documents.compactMap { doc in
                    let model = PPBranchModel.fromDictionary(doc.data(), withID: doc.documentID)
                    return model.isCanonicalAdminBranch ? model : nil
                }
                if let snapshot, !snapshot.metadata.isFromCache, !snapshot.metadata.hasPendingWrites {
                    self.confirmedConsumerIDs = Set(self.branches.compactMap { branch in
                        guard branch.isActive, !branch.isDeleted, branch.isConsumerAppStock else { return nil }
                        return branch.branchID
                    })
                }
                self.applyFilter()

                if self.selectedBranchID == nil || !self.branches.contains(where: { $0.branchID == self.selectedBranchID }) {
                    self.selectedBranchID = self.defaultBranch?.branchID ?? self.branches.first?.branchID
                }
            }
        }

        startAgentCountListener()
        startConsumerStockConfigListener()
    }

    private func startAgentCountListener() {
        agentsListener = Firestore.firestore().collection("agents").addSnapshotListener { [weak self] snapshot, error in
            Task { @MainActor [weak self] in
                guard let self, error == nil, let documents = snapshot?.documents else { return }
                var counts: [String: Int] = [:]
                for doc in documents {
                    let data = doc.data()
                    if (data["isActive"] as? Bool) == true,
                       let branchId = data["branchId"] as? String,
                       !branchId.isEmpty {
                        counts[branchId, default: 0] += 1
                    }
                }
                self.agentCounts = counts
            }
        }
    }

    private func startConsumerStockConfigListener() {
        consumerStockConfigListener = Firestore.firestore()
            .collection("AppConfigCol")
            .document("ConsumerStockConfig")
            .addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    guard error == nil, let snapshot, snapshot.exists,
                          !snapshot.metadata.isFromCache, !snapshot.metadata.hasPendingWrites,
                          let data = snapshot.data() else {
                        self.authoritativeConsumerBranchID = nil
                        self.configSyncState = .unknown
                        self.consumerStockSyncError = nil
                        return
                    }
                    let rawId = (data["branchId"] as? String) ?? (data["activeConsumerBranchId"] as? String)
                    let trimmedId = rawId?.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.authoritativeConsumerBranchID = (trimmedId?.isEmpty == false) ? trimmedId : nil

                    let rawState = (data["syncState"] as? String)?.lowercased() ?? ""
                    switch rawState {
                    case "active": self.configSyncState = .active
                    case "syncing": self.configSyncState = .syncing
                    case "failed": self.configSyncState = .failed
                    default: self.configSyncState = .unknown
                    }
                    if self.authoritativeConsumerBranchID == nil { self.configSyncState = .unknown }
                    self.consumerStockSyncError = self.consumerStockSyncState == .failed
                        ? Language.get("Branches_Sync_Recovery", alter: nil) : nil
                }
            }
    }

    func stopListening() {
        confirmedConsumerIDs.removeAll()
        authoritativeConsumerBranchID = nil
        configSyncState = .unknown
        consumerStockSyncError = nil
        branchesListener?.remove()
        branchesListener = nil
        agentsListener?.remove()
        agentsListener = nil
        consumerStockConfigListener?.remove()
        consumerStockConfigListener = nil
    }

    func applyFilter() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var pool = branches

        switch selectedFilter {
        case .all:
            break
        case .active:
            pool = pool.filter { $0.isActive }
        case .needsAttention:
            pool = pool.filter { branchNeedsAttention($0) }
        case .inactive:
            pool = pool.filter { !$0.isActive }
        case .defaultOnly:
            pool = pool.filter { $0.isDefault }
        case .sharedStock:
            pool = pool.filter { $0.stockMode == .branch }
        case .perAgentStock:
            pool = pool.filter { $0.stockMode == .perAgent }
        }

        if query.isEmpty {
            filteredBranches = pool
        } else {
            filteredBranches = pool.filter { b in
                b.nameEn.lowercased().contains(query) ||
                b.nameAr.contains(query) ||
                b.code.lowercased().contains(query) ||
                b.address.lowercased().contains(query) ||
                (b.city?.lowercased().contains(query) ?? false) ||
                (b.managerName?.lowercased().contains(query) ?? false)
            }
        }
    }

    func countForFilter(_ category: BranchFilterCategory) -> Int {
        switch category {
        case .all: return branches.count
        case .active: return branches.filter { $0.isActive }.count
        case .needsAttention: return branches.filter { branchNeedsAttention($0) }.count
        case .inactive: return branches.filter { !$0.isActive }.count
        case .defaultOnly: return branches.filter { $0.isDefault }.count
        case .sharedStock: return branches.filter { $0.stockMode == .branch }.count
        case .perAgentStock: return branches.filter { $0.stockMode == .perAgent }.count
        }
    }

    func agentCount(for branchID: String) -> Int {
        guard !branchID.isEmpty else { return 0 }
        return agentCounts[branchID] ?? 0
    }

    func selectedBranch() -> PPBranchModel? {
        guard let id = selectedBranchID else { return nil }
        return branches.first { $0.branchID == id }
    }

    // MARK: - FIRECORE Callable Mutations (Zero Direct Firestore Writes)

    func toggleActive(for branch: PPBranchModel, completion: @escaping @MainActor @Sendable (Bool, String?) -> Void) {
        let branchID = branch.branchID
        guard !branchID.isEmpty, !isCommandBusy else { return }
        guard canManage else {
            completion(false, Language.get("PPAlert_Error_Permission_Message", alter: "Missing or insufficient permissions."))
            return
        }

        if branch.isActive {
            if branch.isDefault {
                completion(false, Language.get("Branches_Cannot_Deactivate_Default", alter: "لا يمكن تعطيل الفرع الرئيسي الافتراضي قبل تعيين فرع رئيسي آخر."))
                return
            }
            if isConsumerStockBranch(branch) {
                completion(false, Language.get("Branches_Cannot_Deactivate_ConsumerStock", alter: "لا يمكن تعطيل فرع مخزون تطبيق العملاء قبل تعيين فرع آخر."))
                return
            }
            let count = agentCount(for: branchID)
            if count > 0 {
                let format = Language.get("Branches_Cannot_Deactivate_Agents", alter: nil)
                completion(false, String(format: format, count))
                return
            }
        }

        let newActive = !branch.isActive
        isCommandBusy = true
        let callable = Functions.functions(region: "us-central1").httpsCallable("adminBranchCommand")
        callable.call([
            "action": "set_active",
            "branchId": branchID,
            "isActive": newActive,
            "expectedRevision": branch.revision
        ]) { [weak self] _, error in
            Task { @MainActor [weak self] in
                self?.isCommandBusy = false
                if let error {
                    completion(false, error.localizedDescription)
                } else {
                    let successMsg = newActive ? Language.get("Branches_Activated", alter: nil) : Language.get("Branches_Deactivated", alter: nil)
                    PPBranchContextManager.shared().reloadAvailableBranches(completion: nil)
                    completion(true, successMsg)
                }
            }
        }
    }

    func setDefaultBranch(_ branch: PPBranchModel, completion: @escaping @MainActor @Sendable (Bool, String?) -> Void) {
        let targetID = branch.branchID
        guard !targetID.isEmpty, !isCommandBusy else { return }
        guard canManage else {
            completion(false, Language.get("PPAlert_Error_Permission_Message", alter: "Missing or insufficient permissions."))
            return
        }
        guard branch.isActive else {
            completion(false, Language.get("Branches_Cannot_Set_Inactive_Default", alter: "فعّل الفرع أولاً قبل تعيينه كفرع رئيسي افتراضي."))
            return
        }

        isCommandBusy = true
        let callable = Functions.functions(region: "us-central1").httpsCallable("adminBranchCommand")
        callable.call([
            "action": "set_default",
            "branchId": targetID,
            "expectedRevision": branch.revision
        ]) { [weak self] _, error in
            Task { @MainActor [weak self] in
                self?.isCommandBusy = false
                if let error {
                    completion(false, error.localizedDescription)
                } else {
                    PPBranchContextManager.shared().applySystemDefaultBranchChange(targetID) { _ in
                        Task { @MainActor in
                            completion(true, Language.get("Branches_Updated", alter: nil))
                        }
                    }
                }
            }
        }
    }

    func setConsumerStockBranch(_ branch: PPBranchModel, completion: @escaping @MainActor @Sendable (Bool, String?) -> Void) {
        let targetID = branch.branchID
        guard !targetID.isEmpty, !isCommandBusy else { return }
        evaluatePermissions()
        guard canManageConsumerStock else {
            completion(false, Language.get("PPAlert_Error_Permission_Message", alter: "Missing or insufficient permissions."))
            return
        }
        guard branch.isActive else {
            completion(false, Language.get("Branches_Cannot_Set_Inactive_Default", alter: "فعّل الفرع أولاً قبل تعيينه."))
            return
        }

        isCommandBusy = true
        let callable = Functions.functions(region: "us-central1").httpsCallable("adminBranchCommand")
        callable.call([
            "action": "set_consumer_stock",
            "branchId": targetID,
            "expectedRevision": branch.revision
        ]) { [weak self] result, error in
            Task { @MainActor [weak self] in
                self?.isCommandBusy = false
                if let error {
                    completion(false, error.localizedDescription)
                    return
                }
                let dict = result?.data as? [String: Any] ?? [:]
                if let sync = dict["consumerStockSync"] as? [String: Any], (sync["ok"] as? Bool) == false {
                    let errMsg = (sync["error"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    completion(false, errMsg?.isEmpty == false ? errMsg : Language.get("Branches_SyncFailed_Title", alter: "تم حفظ الفرع ولكن تعذرت مزامنة مخزون العملاء"))
                    return
                }
                completion(true, Language.get("Branches_UserAppStock_Success", alter: "تم اعتماد مخزون هذا الفرع لتطبيق المستخدمين بنجاح."))
            }
        }
    }

    func retryConsumerStockSync(branchID: String, completion: @escaping @MainActor @Sendable (Bool, String?) -> Void) {
        evaluatePermissions()
        guard canManageConsumerStock, branchID == authoritativeConsumerBranchID,
              !branchID.isEmpty, !isCommandBusy else {
            completion(false, Language.get("PPAlert_Error_Permission_Message", alter: nil))
            return
        }
        isCommandBusy = true
        Functions.functions(region: "us-central1").httpsCallable("syncConsumerBranchStock").call(["branchId": branchID]) { [weak self] _, error in
            Task { @MainActor [weak self] in
                self?.isCommandBusy = false
                if let error {
                    completion(false, error.localizedDescription)
                } else {
                    completion(true, Language.get("Branches_UserAppStock_Success", alter: "تم اعتماد مخزون هذا الفرع لتطبيق المستخدمين بنجاح."))
                }
            }
        }
    }

    /// Archives a branch via FIRECORE `adminBranchCommand` (`action: "archive"`, `isDeleted: true`).
    /// Signature retained for compatibility with `PPBranchEditorView` / `AdminBranchEditorSheet`.
    func deleteBranch(_ branch: PPBranchModel, completion: @escaping @MainActor @Sendable (Bool, String?) -> Void) {
        let branchID = branch.branchID
        guard !branchID.isEmpty, !isCommandBusy else { return }
        guard canManage else {
            completion(false, Language.get("PPAlert_Error_Permission_Message", alter: "Missing or insufficient permissions."))
            return
        }
        if branch.isDefault {
            completion(false, Language.get("Branches_Cannot_Archive_Default", alter: "لا يمكن أرشفة الفرع الرئيسي الافتراضي قبل تعيين فرع رئيسي آخر."))
            return
        }
        if isConsumerStockBranch(branch) {
            completion(false, Language.get("Branches_Cannot_Archive_ConsumerStock", alter: "لا يمكن أرشفة فرع مخزون تطبيق العملاء قبل تعيين فرع آخر."))
            return
        }
        let count = agentCount(for: branchID)
        if count > 0 {
            let format = Language.get("Branches_Cannot_Deactivate_Agents", alter: nil)
            completion(false, String(format: format, count))
            return
        }

        isCommandBusy = true
        let callable = Functions.functions(region: "us-central1").httpsCallable("adminBranchCommand")
        callable.call([
            "action": "archive",
            "branchId": branchID,
            "expectedRevision": branch.revision
        ]) { [weak self] _, error in
            Task { @MainActor [weak self] in
                self?.isCommandBusy = false
                if let error {
                    completion(false, error.localizedDescription)
                } else {
                    PPBranchContextManager.shared().reloadAvailableBranches(completion: nil)
                    completion(true, Language.get("Branches_Archived", alter: "تمت أرشفة الفرع بنجاح."))
                }
            }
        }
    }
}

// MARK: - Root Branches View (Form Factor Dispatcher)

@MainActor
struct AdminBranchesView: View {
    var onDismiss: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @StateObject private var viewModel = AdminBranchesViewModel()
    @State private var editingBranch: PPBranchModel? = nil
    @State private var isPresentingNewBranch = false
    @State private var toastMessage: String? = nil
    @State private var isErrorToast = false

    init(onDismiss: (() -> Void)? = nil) {
        self.onDismiss = onDismiss
    }

    private var isPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad && horizontalSizeClass == .regular
    }

    var body: some View {
        ZStack {
            AdminSurface.background.ignoresSafeArea()

            if isPad {
                BranchesiPadStudioLayout(
                    viewModel: viewModel,
                    onDismiss: handleDismiss,
                    onEditBranch: { branch in editingBranch = branch },
                    onNewBranch: { isPresentingNewBranch = true },
                    onShowToast: { msg, isErr in showToast(msg, isError: isErr) }
                )
            } else {
                BranchesiPhoneLayout(
                    viewModel: viewModel,
                    onDismiss: handleDismiss,
                    onEditBranch: { branch in editingBranch = branch },
                    onNewBranch: { isPresentingNewBranch = true },
                    onShowToast: { msg, isErr in showToast(msg, isError: isErr) }
                )
            }

            if let message = toastMessage {
                VStack {
                    Spacer()
                    toastBanner(message: message, isError: isErrorToast)
                        .padding(.horizontal, AdminSpacing.screenMargin)
                        .padding(.bottom, AdminSpacing.lg)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                .animation(AdminAnimation.standard, value: toastMessage)
            }
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .onAppear {
            viewModel.startListening()
        }
        .onDisappear {
            viewModel.stopListening()
        }
        .fullScreenCover(item: $editingBranch) { branch in
            AdminBranchEditorSheet(
                branch: branch,
                canManage: viewModel.canManage,
                agentCount: viewModel.agentCount(for: branch.branchID),
                onDismiss: { editingBranch = nil },
                onSaved: { msg in
                    editingBranch = nil
                    showToast(msg, isError: false)
                },
                onDelete: { b in
                    editingBranch = nil
                    confirmArchiveBranch(b)
                }
            )
        }
        .fullScreenCover(isPresented: $isPresentingNewBranch) {
            AdminBranchEditorSheet(
                branch: nil,
                canManage: viewModel.canManage,
                agentCount: 0,
                onDismiss: { isPresentingNewBranch = false },
                onSaved: { msg in
                    isPresentingNewBranch = false
                    showToast(msg, isError: false)
                },
                onDelete: nil
            )
        }
    }

    private func handleDismiss() {
        if let onDismiss {
            onDismiss()
        } else {
            dismiss()
        }
    }

    private func confirmArchiveBranch(_ branch: PPBranchModel) {
        PPAlertHelper.showConfirmation(
            in: nil,
            title: Language.get("Branches_Archive_Title", alter: "أرشفة الفرع"),
            subtitle: String(format: Language.get("Branches_Archive_Confirm_Format", alter: "هل تريد أرشفة الفرع \"%@\"؟ سيتم تعطيله وإخفاؤه من العمليات مع حفظ كامل السجلات التاريخية."), branch.localizedName()),
            confirmButton: Language.get("Branches_Archive_Action", alter: "أرشفة الفرع"),
            cancelButton: Language.get("Cancel", alter: "إلغاء"),
            icon: UIImage(systemName: "archivebox.fill"),
            confirmBlock: { _, didConfirm in
                guard didConfirm else { return }
                viewModel.deleteBranch(branch) { success, msg in
                    if success {
                        showToast(msg ?? Language.get("Branches_Archived", alter: "تمت أرشفة الفرع بنجاح."), isError: false)
                    } else if let msg {
                        showToast(msg, isError: true)
                    }
                }
            },
            cancelBlock: nil
        )
    }

    private func showToast(_ message: String, isError: Bool) {
        guard !message.isEmpty else { return }
        UINotificationFeedbackGenerator().notificationOccurred(isError ? .error : .success)
        toastMessage = message
        isErrorToast = isError
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if toastMessage == message {
                toastMessage = nil
            }
        }
    }

    private func toastBanner(message: String, isError: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundColor(isError ? Color(uiColor: .ppError) : Color(uiColor: .ppSuccess))
                .font(BranchType.headline)

            Text(message)
                .font(BranchType.captionBold)
                .foregroundColor(AdminSurface.primaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(isError ? Color(uiColor: .ppError).opacity(0.35) : Color(uiColor: .ppSuccess).opacity(0.35), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.12), radius: 14, y: 5)
    }
}

// MARK: - iPhone Layout: Tactile Operations Deck

@MainActor
private struct BranchesiPhoneLayout: View {
    @ObservedObject var viewModel: AdminBranchesViewModel
    let onDismiss: () -> Void
    let onEditBranch: (PPBranchModel) -> Void
    let onNewBranch: () -> Void
    let onShowToast: (String, Bool) -> Void

    @State private var isRefreshing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                Color.clear.frame(height: PPStatusBarHelper.statusBarHeight)
                navigationHeader
            }
            .background(AdminSurface.background.ignoresSafeArea(edges: .top))

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 16) {
                    if let err = viewModel.errorMessage {
                        BranchActionableErrorBanner(message: err)
                    }
                    if viewModel.canManageConsumerStock, viewModel.consumerStockSyncState == .failed,
                       let syncBranch = viewModel.consumerStockBranch {
                        BranchSyncRecoveryBanner(
                            message: viewModel.consumerStockSyncError ?? Language.get("Error_Generic", alter: "تعذرت المزامنة"),
                            isRetrying: viewModel.isCommandBusy
                        ) {
                            viewModel.retryConsumerStockSync(branchID: syncBranch.branchID) { ok, msg in
                                onShowToast(msg ?? "", !ok)
                            }
                        }
                    }

                    executiveTelemetryDeck
                    commandRibbonSection
                    branchRosterContent
                }
                .padding(.horizontal, AdminSpacing.screenMargin)
                .padding(.top, 8)
                .padding(.bottom, AdminSpacing.xxl)
            }
            .refreshable {
                viewModel.startListening()
            }
        }
    }

    private var navigationHeader: some View {
        HStack(spacing: 14) {
            Button(action: onDismiss) {
                Image(systemName: Language.isRTL() ? "arrow.right" : "arrow.left")
                    .font(BranchType.headline)
                    .foregroundColor(AdminSurface.primaryText)
                    .frame(width: 44, height: 44)
                    .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.7), lineWidth: 0.8)
                    )
                    .shadow(color: Color.black.opacity(0.04), radius: 6, x: 0, y: 2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Language.get("Back", alter: "رجوع"))
            .accessibilityIdentifier("branches.backButton")

            VStack(alignment: .leading, spacing: 2) {
                Text(Language.get("Branches_Title", alter: "الفروع"))
                    .font(BranchType.heroTitle)
                    .foregroundColor(AdminSurface.primaryText)
                    .accessibilityAddTraits(.isHeader)

                HStack(spacing: 6) {
                    Circle()
                        .fill(Color(uiColor: .ppSuccess))
                        .frame(width: 7, height: 7)
                    Text(Language.get("CommandCenter_Operations_Workspace", alter: "مساحة عمل العمليات"))
                        .font(BranchType.captionBold)
                        .foregroundColor(Color(uiColor: .ppSuccess))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                if !reduceMotion {
                    withAnimation(.easeInOut(duration: 0.5)) { isRefreshing = true }
                }
                viewModel.startListening()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    isRefreshing = false
                }
            }) {
                Image(systemName: "arrow.clockwise")
                    .font(BranchType.headline)
                    .foregroundColor(AdminSurface.primaryText)
                    .rotationEffect(.degrees(isRefreshing && !reduceMotion ? 360 : 0))
                    .frame(width: 44, height: 44)
                    .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.7), lineWidth: 0.8)
                    )
                    .shadow(color: Color.black.opacity(0.04), radius: 6, x: 0, y: 2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Language.get("Refresh", alter: "تحديث"))
            .accessibilityIdentifier("branches.refreshButton")
        }
        .padding(.horizontal, AdminSpacing.screenMargin)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    private var executiveTelemetryDeck: some View {
        VStack(spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 10) {
                    Text(Language.get("Branches_Subtitle", alter: "إدارة فروع المتجر وأنواع المخزون والمواقع."))
                        .font(BranchType.subheadline)
                        .foregroundColor(AdminSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if viewModel.canManage {
                        newBranchButton
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text(Language.get("Branches_Subtitle", alter: "إدارة فروع المتجر وأنواع المخزون والمواقع."))
                        .font(BranchType.subheadline)
                        .foregroundColor(AdminSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)

                    if viewModel.canManage {
                        newBranchButton
                    }
                }
            }

            let columns: [GridItem] = dynamicTypeSize.isAccessibilitySize
                ? [GridItem(.flexible()), GridItem(.flexible())]
                : [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]

            LazyVGrid(columns: columns, spacing: 8) {
                telemetryCapsule(
                    title: Language.get("Branches_Telemetry_Total", alter: "إجمالي الفروع"),
                    value: "\(viewModel.totalCount)",
                    icon: "building.2.fill",
                    color: AdminSurface.primary
                )

                telemetryCapsule(
                    title: Language.get("Branches_Telemetry_Active", alter: "الفروع النشطة"),
                    value: "\(viewModel.activeCount)",
                    icon: "checkmark.seal.fill",
                    color: Color(uiColor: .ppSuccess)
                )

                telemetryCapsule(
                    title: Language.get("Branches_Filter_NeedsAttention", alter: "يحتاج استكمال"),
                    value: "\(viewModel.needsAttentionCount)",
                    icon: "exclamationmark.triangle.fill",
                    color: viewModel.needsAttentionCount > 0 ? Color(uiColor: .ppWarning) : Color(uiColor: .ppSuccess)
                )

                telemetryCapsule(
                    title: Language.get("Branches_Telemetry_Workforce", alter: "القوة الميدانية"),
                    value: "\(viewModel.totalAgentsCount)",
                    icon: "person.2.fill",
                    color: Color(uiColor: .ppAccent)
                )
            }

            // Authoritative Consumer Stock Strip
            if let consumerBranch = viewModel.consumerStockBranch {
                HStack(spacing: 8) {
                    Image(systemName: "iphone.badge.play")
                        .font(BranchType.captionBold)
                        .foregroundColor(AdminSurface.primary)
                    Text(Language.get("Branches_ConsumerAuthority_Label", alter: "فرع مخزون تطبيق العملاء المعتمد"))
                        .font(BranchType.caption)
                        .foregroundColor(AdminSurface.secondaryText)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(consumerBranch.localizedName())
                        .font(BranchType.captionBold)
                        .foregroundColor(AdminSurface.primaryText)
                        .lineLimit(1)
                    ConsumerStockSyncPill(state: viewModel.consumerStockSyncState)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(AdminSurface.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                Label(Language.get("Branches_Sync_Unconfigured", alter: nil), systemImage: "shippingbox")
                    .font(BranchType.caption)
                    .foregroundColor(AdminSurface.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(AdminSurface.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.8), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.04), radius: 10, y: 3)
        )
    }

    private var newBranchButton: some View {
        Button(action: {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            onNewBranch()
        }) {
            HStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(BranchType.captionBold)
                Text(Language.get("Branches_New", alter: "فرع جديد"))
                    .font(BranchType.buttonTitle)
            }
            .foregroundColor(.white)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(
                LinearGradient(
                    colors: [AdminSurface.primary, AdminSurface.primary.opacity(0.88)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: Capsule()
            )
            .shadow(color: AdminSurface.primary.opacity(0.32), radius: 8, y: 3)
        }
        .buttonStyle(BranchPressStyle())
        .accessibilityIdentifier("branches.newButton")
    }

    private func telemetryCapsule(title: String, value: String, icon: String, color: Color) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(BranchType.microBold)
                    .foregroundColor(color)
                Text(title)
                    .font(BranchType.micro)
                    .foregroundColor(AdminSurface.secondaryText)
                    .lineLimit(1)
            }

            Text(value)
                .font(BranchType.telemetryValue)
                .foregroundColor(AdminSurface.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }

    private var commandRibbonSection: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(AdminSurface.secondaryText)
                    .font(BranchType.body)

                TextField(Language.get("Branches_Search", alter: "بحث في الفروع…"), text: $viewModel.searchText)
                    .font(BranchType.body)
                    .foregroundColor(AdminSurface.primaryText)
                    .onChange(of: viewModel.searchText) { _ in
                        viewModel.applyFilter()
                    }
                    .accessibilityIdentifier("branches.searchField")

                if !viewModel.searchText.isEmpty {
                    Button {
                        viewModel.searchText = ""
                        viewModel.applyFilter()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(AdminSurface.secondaryText)
                            .font(BranchType.body)
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Language.get("Clear", alter: "مسح"))
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.8), lineWidth: 0.8)
            )

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(BranchFilterCategory.allCases) { category in
                        let isSelected = viewModel.selectedFilter == category
                        let count = viewModel.countForFilter(category)

                        Button(action: {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82)) {
                                viewModel.selectedFilter = category
                                viewModel.applyFilter()
                            }
                        }) {
                            HStack(spacing: 6) {
                                Image(systemName: category.icon())
                                    .font(BranchType.captionBold)
                                Text(category.title())
                                    .font(isSelected ? BranchType.chipTextBold : BranchType.chipText)
                                Text("\(count)")
                                    .font(BranchType.microBold)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(
                                        isSelected ? Color.white.opacity(0.25) : AdminSurface.primary.opacity(0.12),
                                        in: Capsule()
                                    )
                            }
                            .foregroundColor(isSelected ? .white : AdminSurface.primaryText)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 38)
                            .background(
                                isSelected ? AdminSurface.primary : AdminSurface.surface,
                                in: Capsule()
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(
                                        isSelected ? Color.clear : Color(uiColor: .ppSurfaceBorder).opacity(0.7),
                                        lineWidth: 0.8
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                        .accessibilityIdentifier("branches.filter.\(category.rawValue)")
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    @ViewBuilder
    private var branchRosterContent: some View {
        if viewModel.isLoading {
            VStack(spacing: 12) {
                ForEach(0..<4, id: \.self) { _ in
                    BranchCardSkeletonView()
                }
            }
        } else if viewModel.branches.isEmpty {
            AdminEmptyStateView(
                symbol: "building.2",
                title: Language.get("Branches_Empty_Title", alter: "لا توجد فروع بعد"),
                subtitle: Language.get("Branches_Empty_Subtitle", alter: "أنشئ أول فرع لتنظيم المخزون والمواقع."),
                actionTitle: viewModel.canManage ? Language.get("Branches_Empty_CTA", alter: "فرع جديد") : nil,
                action: onNewBranch
            )
            .padding(.top, 30)
        } else if viewModel.filteredBranches.isEmpty {
            AdminEmptyStateView(
                symbol: "magnifyingglass",
                title: Language.get("Branches_NoResults_Title", alter: "لا توجد نتائج"),
                subtitle: Language.get("Branches_NoResults_Subtitle", alter: "جرّب كلمة بحث مختلفة.")
            )
            .padding(.top, 30)
        } else {
            LazyVStack(spacing: 12) {
                ForEach(viewModel.filteredBranches) { branch in
                    SovereignBranchCard(
                        branch: branch,
                        agentCount: viewModel.agentCount(for: branch.branchID),
                        canManage: viewModel.canManage,
                        isSelected: false,
                        isConsumerStock: viewModel.isConsumerStockBranch(branch),
                        canManageConsumerStock: viewModel.canManageConsumerStock,
                        consumerStockSyncState: viewModel.consumerStockSyncState,
                        onTap: {
                            if viewModel.canManage {
                                onEditBranch(branch)
                            }
                        },
                        onToggleActive: { confirmToggleActive(branch) },
                        onSetDefault: { confirmSetDefault(branch) },
                        onSetConsumerStock: { confirmSetConsumerStock(branch) }
                    )
                }
            }
        }
    }

    private func confirmSetConsumerStock(_ branch: PPBranchModel) {
        PPAlertHelper.showConfirmation(
            in: nil,
            title: Language.get("Branches_UserAppStock_Title", alter: "مخزون تطبيق المستخدمين"),
            subtitle: String(format: Language.get("Branches_UserAppStock_Confirm_Format", alter: "هل تريد اعتماد مخزون فرع \"%@\" ليظهر ويُستخدم في تطبيق المستخدمين (iOS)؟"), branch.localizedName()),
            confirmButton: Language.get("Confirm", alter: "تأكيد"),
            cancelButton: Language.get("Cancel", alter: "إلغاء"),
            icon: UIImage(systemName: "iphone.badge.play"),
            confirmBlock: { _, didConfirm in
                guard didConfirm else { return }
                viewModel.setConsumerStockBranch(branch) { success, msg in
                    onShowToast(msg ?? "", !success)
                }
            },
            cancelBlock: nil
        )
    }

    private func confirmSetDefault(_ branch: PPBranchModel) {
        PPAlertHelper.showConfirmation(
            in: nil,
            title: Language.get("Branches_Default_Label", alter: "تعيين كفرع افتراضي"),
            subtitle: String(format: Language.get("Branches_Default_Confirm_Format", alter: "هل تريد تعيين الفرع \"%@\" كفرع رئيسي افتراضي؟"), branch.localizedName()),
            confirmButton: Language.get("Confirm", alter: "تأكيد"),
            cancelButton: Language.get("Cancel", alter: "إلغاء"),
            icon: UIImage(systemName: "star.fill"),
            confirmBlock: { _, didConfirm in
                guard didConfirm else { return }
                viewModel.setDefaultBranch(branch) { success, msg in
                    onShowToast(msg ?? "", !success)
                }
            },
            cancelBlock: nil
        )
    }

    private func confirmToggleActive(_ branch: PPBranchModel) {
        if branch.isActive {
            PPAlertHelper.showConfirmation(
                in: nil,
                title: Language.get("Branches_Deactivate", alter: "تعطيل"),
                subtitle: String(format: Language.get("Branches_Deactivate_Confirm_Format", alter: "هل تريد تعطيل الفرع \"%@\"؟ لن يظهر هذا الفرع في عمليات البيع حتى يتم تنشيطه مجدداً."), branch.localizedName()),
                confirmButton: Language.get("Branches_Deactivate", alter: "تعطيل"),
                cancelButton: Language.get("Cancel", alter: "إلغاء"),
                icon: UIImage(systemName: "pause.circle.fill"),
                confirmBlock: { _, didConfirm in
                    guard didConfirm else { return }
                    viewModel.toggleActive(for: branch) { success, msg in
                        onShowToast(msg ?? "", !success)
                    }
                },
                cancelBlock: nil
            )
        } else {
            viewModel.toggleActive(for: branch) { success, msg in
                onShowToast(msg ?? "", !success)
            }
        }
    }
}

// MARK: - iPad Layout: Dual-Wing Branch Operations Console

@MainActor
private struct BranchesiPadStudioLayout: View {
    @ObservedObject var viewModel: AdminBranchesViewModel
    let onDismiss: () -> Void
    let onEditBranch: (PPBranchModel) -> Void
    let onNewBranch: () -> Void
    let onShowToast: (String, Bool) -> Void

    @State private var isRefreshing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: PPStatusBarHelper.statusBarHeight)

            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    leftWingHeader
                    leftWingCommandBar
                    leftWingRosterList
                    leftWingFooterCTA
                }
                .frame(width: 400)
                .background(AdminSurface.surface)
                .overlay(
                    Rectangle()
                        .fill(Color(uiColor: .ppSurfaceBorder).opacity(0.8))
                        .frame(width: 1),
                    alignment: .trailing
                )

                VStack(spacing: 0) {
                    if let selected = viewModel.selectedBranch() {
                        BranchStudioInspectorView(
                            branch: selected,
                            agentCount: viewModel.agentCount(for: selected.branchID),
                            canManage: viewModel.canManage,
                            isConsumerStock: viewModel.isConsumerStockBranch(selected),
                            canManageConsumerStock: viewModel.canManageConsumerStock,
                            consumerStockSyncState: viewModel.consumerStockSyncState,
                            isCommandBusy: viewModel.isCommandBusy,
                            onEdit: { onEditBranch(selected) },
                            onToggleActive: { confirmToggleActive(selected) },
                            onSetDefault: { confirmSetDefault(selected) },
                            onSetConsumerStock: { confirmSetConsumerStock(selected) },
                            onRetrySync: {
                                viewModel.retryConsumerStockSync(branchID: selected.branchID) { ok, msg in
                                    onShowToast(msg ?? "", !ok)
                                }
                            },
                            onShowToast: onShowToast
                        )
                    } else {
                        studioEmptyInspector
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AdminSurface.background)
            }
        }
    }

    private var leftWingHeader: some View {
        HStack(spacing: 12) {
            Button(action: onDismiss) {
                Image(systemName: Language.isRTL() ? "arrow.right" : "arrow.left")
                    .font(BranchType.headline)
                    .foregroundColor(AdminSurface.primaryText)
                    .frame(width: 44, height: 44)
                    .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .accessibilityLabel(Language.get("Back", alter: "رجوع"))

            VStack(alignment: .leading, spacing: 2) {
                Text(Language.get("Branches_Title", alter: "الفروع"))
                    .font(BranchType.heroTitle)
                    .foregroundColor(AdminSurface.primaryText)
                    .accessibilityAddTraits(.isHeader)

                HStack(spacing: 6) {
                    Circle()
                        .fill(Color(uiColor: .ppSuccess))
                        .frame(width: 7, height: 7)
                    Text(String(format: Language.get("Branches_Count_Format", alter: "%ld إجمالي · %ld نشط"), viewModel.totalCount, viewModel.activeCount))
                        .font(BranchType.captionBold)
                        .foregroundColor(AdminSurface.secondaryText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                if !reduceMotion {
                    withAnimation(.easeInOut(duration: 0.5)) { isRefreshing = true }
                }
                viewModel.startListening()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    isRefreshing = false
                }
            }) {
                Image(systemName: "arrow.clockwise")
                    .font(BranchType.headline)
                    .foregroundColor(AdminSurface.primaryText)
                    .rotationEffect(.degrees(isRefreshing && !reduceMotion ? 360 : 0))
                    .frame(width: 44, height: 44)
                    .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .accessibilityLabel(Language.get("Refresh", alter: "تحديث"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(AdminSurface.surface)
    }

    private var leftWingCommandBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(AdminSurface.secondaryText)
                    .font(BranchType.body)

                TextField(Language.get("Branches_Search", alter: "بحث في الفروع…"), text: $viewModel.searchText)
                    .font(BranchType.body)
                    .foregroundColor(AdminSurface.primaryText)
                    .onChange(of: viewModel.searchText) { _ in
                        viewModel.applyFilter()
                    }

                if !viewModel.searchText.isEmpty {
                    Button {
                        viewModel.searchText = ""
                        viewModel.applyFilter()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(AdminSurface.secondaryText)
                            .font(BranchType.body)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.8), lineWidth: 0.8)
            )

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(BranchFilterCategory.allCases) { cat in
                        let isSel = viewModel.selectedFilter == cat
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            viewModel.selectedFilter = cat
                            viewModel.applyFilter()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: cat.icon())
                                    .font(BranchType.microBold)
                                Text(cat.title())
                                    .font(isSel ? BranchType.chipTextBold : BranchType.chipText)
                            }
                            .foregroundColor(isSel ? .white : AdminSurface.primaryText)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 34)
                            .background(isSel ? AdminSurface.primary : AdminSurface.control, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .hoverEffect(.highlight)
                        .accessibilityAddTraits(isSel ? [.isSelected] : [])
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private var leftWingRosterList: some View {
        ScrollView(.vertical, showsIndicators: true) {
            LazyVStack(spacing: 8) {
                if viewModel.isLoading {
                    ForEach(0..<4, id: \.self) { _ in
                        BranchCardSkeletonView()
                    }
                } else if viewModel.filteredBranches.isEmpty {
                    AdminEmptyStateView(
                        symbol: "magnifyingglass",
                        title: Language.get("Branches_NoResults_Title", alter: "لا توجد نتائج"),
                        subtitle: Language.get("Branches_NoResults_Subtitle", alter: "جرّب كلمة بحث مختلفة.")
                    )
                    .padding(.top, 40)
                } else {
                    ForEach(viewModel.filteredBranches) { branch in
                        let isSelected = viewModel.selectedBranchID == branch.branchID
                        SovereignBranchCard(
                            branch: branch,
                            agentCount: viewModel.agentCount(for: branch.branchID),
                            canManage: viewModel.canManage,
                            isSelected: isSelected,
                            isConsumerStock: viewModel.isConsumerStockBranch(branch),
                            canManageConsumerStock: viewModel.canManageConsumerStock,
                            consumerStockSyncState: viewModel.consumerStockSyncState,
                            onTap: {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                viewModel.selectedBranchID = branch.branchID
                            },
                            onToggleActive: { confirmToggleActive(branch) },
                            onSetDefault: { confirmSetDefault(branch) },
                            onSetConsumerStock: { confirmSetConsumerStock(branch) }
                        )
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .frame(maxHeight: .infinity)
    }

    private var leftWingFooterCTA: some View {
        VStack(spacing: 0) {
            Divider()
            if viewModel.canManage {
                Button(action: {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    onNewBranch()
                }) {
                    HStack(spacing: 8) {
                        Image(systemName: "plus.circle.fill")
                            .font(BranchType.headline)
                        Text(Language.get("Branches_New", alter: "فرع جديد"))
                            .font(BranchType.buttonTitle)
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 50)
                    .background(AdminSurface.primary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .shadow(color: AdminSurface.primary.opacity(0.32), radius: 8, y: 3)
                }
                .buttonStyle(BranchPressStyle())
                .hoverEffect(.lift)
                .padding(16)
                .accessibilityIdentifier("branches.newButton")
            }
        }
        .background(AdminSurface.surface)
    }

    private var studioEmptyInspector: some View {
        VStack(spacing: 20) {
            ZStack {
                Circle()
                    .fill(AdminSurface.primary.opacity(0.08))
                    .frame(width: 100, height: 100)
                Image(systemName: "building.2.crop.circle")
                    .font(BranchType.telemetryLarge)
                    .foregroundColor(AdminSurface.primary)
            }

            VStack(spacing: 6) {
                Text(Language.get("Branches_Studio_SelectBranch", alter: "اختر فرعاً للمعاينة"))
                    .font(BranchType.heroTitle)
                    .foregroundColor(AdminSurface.primaryText)
                Text(Language.get("Branches_Studio_SelectBranch_Desc", alter: "اختر أي فرع من القائمة الجانبية لعرض العمليات والمخزون وجهات الاتصال."))
                    .font(BranchType.body)
                    .foregroundColor(AdminSurface.secondaryText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 400)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }

    private func confirmSetConsumerStock(_ branch: PPBranchModel) {
        PPAlertHelper.showConfirmation(
            in: nil,
            title: Language.get("Branches_UserAppStock_Title", alter: "مخزون تطبيق المستخدمين"),
            subtitle: String(format: Language.get("Branches_UserAppStock_Confirm_Format", alter: "هل تريد اعتماد مخزون فرع \"%@\" ليظهر ويُستخدم في تطبيق المستخدمين (iOS)؟"), branch.localizedName()),
            confirmButton: Language.get("Confirm", alter: "تأكيد"),
            cancelButton: Language.get("Cancel", alter: "إلغاء"),
            icon: UIImage(systemName: "iphone.badge.play"),
            confirmBlock: { _, didConfirm in
                guard didConfirm else { return }
                viewModel.setConsumerStockBranch(branch) { success, msg in
                    onShowToast(msg ?? "", !success)
                }
            },
            cancelBlock: nil
        )
    }

    private func confirmSetDefault(_ branch: PPBranchModel) {
        PPAlertHelper.showConfirmation(
            in: nil,
            title: Language.get("Branches_Default_Label", alter: "تعيين كفرع افتراضي"),
            subtitle: String(format: Language.get("Branches_Default_Confirm_Format", alter: "هل تريد تعيين الفرع \"%@\" كفرع رئيسي افتراضي؟"), branch.localizedName()),
            confirmButton: Language.get("Confirm", alter: "تأكيد"),
            cancelButton: Language.get("Cancel", alter: "إلغاء"),
            icon: UIImage(systemName: "star.fill"),
            confirmBlock: { _, didConfirm in
                guard didConfirm else { return }
                viewModel.setDefaultBranch(branch) { success, msg in
                    onShowToast(msg ?? "", !success)
                }
            },
            cancelBlock: nil
        )
    }

    private func confirmToggleActive(_ branch: PPBranchModel) {
        if branch.isActive {
            PPAlertHelper.showConfirmation(
                in: nil,
                title: Language.get("Branches_Deactivate", alter: "تعطيل"),
                subtitle: String(format: Language.get("Branches_Deactivate_Confirm_Format", alter: "هل تريد تعطيل الفرع \"%@\"؟ لن يظهر هذا الفرع في عمليات البيع حتى يتم تنشيطه مجدداً."), branch.localizedName()),
                confirmButton: Language.get("Branches_Deactivate", alter: "تعطيل"),
                cancelButton: Language.get("Cancel", alter: "إلغاء"),
                icon: UIImage(systemName: "pause.circle.fill"),
                confirmBlock: { _, didConfirm in
                    guard didConfirm else { return }
                    viewModel.toggleActive(for: branch) { success, msg in
                        onShowToast(msg ?? "", !success)
                    }
                },
                cancelBlock: nil
            )
        } else {
            viewModel.toggleActive(for: branch) { success, msg in
                onShowToast(msg ?? "", !success)
            }
        }
    }
}

// MARK: - Consumer Stock Sync Status Pill

private struct ConsumerStockSyncPill: View {
    let state: ConsumerStockSyncState

    var body: some View {
        let (title, color): (String, Color) = {
            switch state {
            case .active:
                return (Language.get("Branches_SyncStatus_Active", alter: "المخزون متزامن"), AdminSurface.emerald)
            case .syncing:
                return (Language.get("Branches_SyncStatus_Syncing", alter: "جارٍ المزامنة…"), AdminSurface.primary)
            case .failed:
                return (Language.get("Branches_SyncStatus_Failed", alter: "المزامنة متعثرة"), Color(uiColor: .ppError))
            case .unknown:
                return (Language.get("Branches_SyncStatus_Unknown", alter: nil), AdminSurface.secondaryText)
            }
        }()

        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(title)
                .font(BranchType.microBold)
                .foregroundColor(color)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(color.opacity(0.12), in: Capsule())
    }
}

// MARK: - Sovereign Branch Card (Shared across iPhone and iPad)

@MainActor
private struct SovereignBranchCard: View {
    let branch: PPBranchModel
    let agentCount: Int
    let canManage: Bool
    let isSelected: Bool
    let isConsumerStock: Bool
    let canManageConsumerStock: Bool
    let consumerStockSyncState: ConsumerStockSyncState
    let onTap: () -> Void
    let onToggleActive: () -> Void
    let onSetDefault: () -> Void
    let onSetConsumerStock: () -> Void

    private var readinessPct: Int {
        Int((branch.metadataReadinessScore() * 100.0).rounded())
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 14) {
                leadingIconBox

                VStack(alignment: .leading, spacing: 5) {
                    titleRow
                    metadataRow
                    telemetryRow
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: Language.isRTL() ? "chevron.left" : "chevron.right")
                    .font(BranchType.captionBold)
                    .foregroundColor(AdminSurface.secondaryText.opacity(0.5))
                    .accessibilityHidden(true)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(isSelected ? AdminSurface.primary.opacity(0.06) : AdminSurface.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(
                        isSelected ? AdminSurface.primary : Color(uiColor: .ppSurfaceBorder).opacity(0.7),
                        lineWidth: isSelected ? 1.5 : 0.8
                    )
            )
            .shadow(color: Color.black.opacity(isSelected ? 0.06 : 0.02), radius: 8, y: 2)
        }
        .buttonStyle(BranchPressStyle())
        .hoverEffect(.highlight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(branch.localizedName())
        .accessibilityValue([
            "\(branch.code), \(readinessPct)%",
            branch.isDefault ? Language.get("Branches_Telemetry_Default", alter: nil) : "",
            isConsumerStock ? Language.get("Branches_ConsumerAuthority_Label", alter: nil) : "",
            isConsumerStock ? consumerStockSyncState.title : ""
        ].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityIdentifier("branches.card.\(branch.branchID)")
        .contextMenu {
            if canManage {
                Button(action: onTap) {
                    Label(Language.get("Edit", alter: "تعديل"), systemImage: "pencil")
                }

                if canManageConsumerStock && !isConsumerStock && branch.isActive {
                    Button(action: onSetConsumerStock) {
                        Label(Language.get("Branches_SetUserAppStock", alter: "اعتماد كمخزون تطبيق العملاء"), systemImage: "iphone.badge.play")
                    }
                }

                if !branch.isDefault {
                    if branch.isActive {
                        Button(action: onSetDefault) {
                            Label(Language.get("Branches_Default_Label", alter: "تعيين كفرع افتراضي"), systemImage: "star.fill")
                        }
                    }

                    Button(action: onToggleActive) {
                        Label(
                            branch.isActive ? Language.get("Branches_Deactivate", alter: "تعطيل") : Language.get("Branches_Activate", alter: "تفعيل"),
                            systemImage: branch.isActive ? "pause.circle" : "play.circle"
                        )
                    }
                }
            }
        }
    }

    private var leadingIconBox: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: branch.isActive
                            ? [AdminSurface.primary, AdminSurface.primary.opacity(0.85)]
                            : [Color.gray.opacity(0.3), Color.gray.opacity(0.2)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 52, height: 52)
                .shadow(color: branch.isActive ? AdminSurface.primary.opacity(0.25) : Color.clear, radius: 6, y: 2)

            Image(systemName: branch.isDefault ? "building.columns.fill" : "building.2.fill")
                .font(BranchType.title3)
                .foregroundColor(branch.isActive ? .white : AdminSurface.secondaryText)

            VStack {
                Spacer()
                HStack {
                    Spacer()
                    Circle()
                        .fill(branch.isActive ? Color(uiColor: .ppSuccess) : Color(uiColor: .ppError))
                        .frame(width: 10, height: 10)
                        .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                        .offset(x: Language.isRTL() ? -2 : 2, y: 2)
                }
            }
            .frame(width: 52, height: 52)
        }
    }

    private var titleRow: some View {
        HStack(spacing: 6) {
            Text(branch.localizedName())
                .font(BranchType.headline)
                .foregroundColor(branch.isActive ? AdminSurface.primaryText : AdminSurface.secondaryText)
                .lineLimit(1)

            if isConsumerStock {
                consumerStockBadge
            }

            if branch.isDefault {
                defaultBadge
            }
        }
    }

    private var consumerStockBadge: some View {
        HStack(spacing: 3) {
            Image(systemName: "iphone.badge.play")
                .font(BranchType.microBold)
            Text(Language.get("Branches_UserAppStock_Badge", alter: "مخزون تطبيق العملاء"))
                .font(BranchType.badgePill)
        }
        .foregroundColor(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .background(
            LinearGradient(
                colors: [Color(uiColor: .systemTeal), Color(uiColor: .systemBlue)],
                startPoint: .leading,
                endPoint: .trailing
            ),
            in: Capsule()
        )
    }

    private var defaultBadge: some View {
        HStack(spacing: 3) {
            Image(systemName: "crown.fill")
                .font(BranchType.microBold)
            Text(Language.get("Branches_Default", alter: "الرئيسي"))
                .font(BranchType.badgePill)
        }
        .foregroundColor(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .background(Color(uiColor: .ppWarning), in: Capsule())
    }

    private var metadataRow: some View {
        HStack(spacing: 8) {
            if !branch.code.isEmpty {
                Text(PPBranchFormatters.bidiIsolated(branch.code))
                    .font(BranchType.captionBold)
                    .foregroundColor(AdminSurface.primary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(AdminSurface.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }

            if !branch.address.isEmpty {
                HStack(spacing: 3) {
                    Image(systemName: "mappin.and.ellipse")
                        .font(BranchType.micro)
                    Text(branch.address)
                        .font(BranchType.caption)
                        .lineLimit(1)
                }
                .foregroundColor(AdminSurface.secondaryText)
            }
        }
    }

    private var telemetryRow: some View {
        let readinessTint: Color = readinessPct >= 99 ? AdminSurface.emerald : (readinessPct >= 60 ? AdminSurface.primary : AdminSurface.amber)
        return HStack(spacing: 8) {
            HStack(spacing: 4) {
                Image(systemName: branch.stockMode == .branch ? "shippingbox.fill" : "person.2.fill")
                    .font(BranchType.micro)
                Text(branch.localizedStockModeName())
                    .font(BranchType.captionMedium)
            }
            .foregroundColor(AdminSurface.secondaryText)

            Text("•")
                .font(BranchType.caption)
                .foregroundColor(AdminSurface.secondaryText.opacity(0.5))

            HStack(spacing: 4) {
                Image(systemName: "person.badge.shield.checkmark.fill")
                    .font(BranchType.micro)
                Text("\(agentCount) \(Language.get(agentCount == 1 ? "Branches_Agent_Count" : "Branches_Agent_Count_Plural", alter: "وكلاء"))")
                    .font(BranchType.captionMedium)
            }
            .foregroundColor(agentCount > 0 ? Color(uiColor: .ppSuccess) : AdminSurface.secondaryText)

            Spacer(minLength: 4)

            // Pickup Coordinate & Metadata Readiness Chip
            HStack(spacing: 4) {
                Image(systemName: branch.hasCoordinates ? "location.fill" : "location.slash.fill")
                    .font(.system(size: 9, weight: .bold))
                Text("\(readinessPct)%")
                    .font(BranchType.microBold)
            }
            .foregroundColor(readinessTint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(readinessTint.opacity(0.11), in: Capsule())
        }
    }
}

// MARK: - iPad Studio Inspector View (Right Wing)

@MainActor
private struct BranchStudioInspectorView: View {
    let branch: PPBranchModel
    let agentCount: Int
    let canManage: Bool
    let isConsumerStock: Bool
    let canManageConsumerStock: Bool
    let consumerStockSyncState: ConsumerStockSyncState
    let isCommandBusy: Bool
    let onEdit: () -> Void
    let onToggleActive: () -> Void
    let onSetDefault: () -> Void
    let onSetConsumerStock: () -> Void
    let onRetrySync: () -> Void
    let onShowToast: (String, Bool) -> Void

    private var readinessPct: Int {
        Int((branch.metadataReadinessScore() * 100.0).rounded())
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(spacing: 20) {
                heroStudioBanner
                telemetryGrid
                consumerStockCard
                capabilitiesComplianceCard
                stockArchitectureCard
                workforceCard
                locationContactCard
                governanceCard
            }
            .padding(24)
        }
    }

    private var heroStudioBanner: some View {
        HStack(spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: branch.isActive
                                ? [AdminSurface.primary, AdminSurface.primary.opacity(0.85)]
                                : [Color.gray.opacity(0.35), Color.gray.opacity(0.2)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 76, height: 76)
                    .shadow(color: branch.isActive ? AdminSurface.primary.opacity(0.3) : Color.clear, radius: 10, y: 4)

                Image(systemName: branch.isDefault ? "building.columns.fill" : "building.2.fill")
                    .font(BranchType.telemetryLarge)
                    .foregroundColor(.white)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(branch.localizedName())
                        .font(BranchType.heroTitle)
                        .foregroundColor(AdminSurface.primaryText)

                    if branch.isDefault {
                        Text(Language.get("Branches_Studio_IsDefaultBadge", alter: "الفرع الرئيسي للنظام"))
                            .font(BranchType.captionBold)
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 3)
                            .background(Color(uiColor: .ppWarning), in: Capsule())
                    }

                    if isConsumerStock {
                        HStack(spacing: 4) {
                            Image(systemName: "iphone")
                                .font(BranchType.microBold)
                            Text(Language.get("Branches_UserAppStock_Badge", alter: "مخزون تطبيق العملاء"))
                                .font(BranchType.captionBold)
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(AdminSurface.primary, in: Capsule())
                    }
                }

                HStack(spacing: 10) {
                    Text(PPBranchFormatters.bidiIsolated(branch.code))
                        .font(BranchType.captionBold)
                        .foregroundColor(AdminSurface.primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(AdminSurface.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                    HStack(spacing: 4) {
                        Circle()
                            .fill(branch.isActive ? Color(uiColor: .ppSuccess) : Color(uiColor: .ppError))
                            .frame(width: 8, height: 8)
                        Text(branch.isActive ? Language.get("Active", alter: "نشط") : Language.get("Inactive", alter: "غير نشط"))
                            .font(BranchType.captionBold)
                            .foregroundColor(branch.isActive ? Color(uiColor: .ppSuccess) : Color(uiColor: .ppError))
                    }

                    BranchReadinessRingBadge(ratio: branch.metadataReadinessScore(), label: "\(readinessPct)%")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if canManage {
                HStack(spacing: 10) {
                    if !branch.isDefault {
                        if branch.isActive {
                            Button(action: onSetDefault) {
                                HStack(spacing: 6) {
                                    Image(systemName: "star.fill")
                                        .font(BranchType.captionBold)
                                    Text(Language.get("Branches_Studio_MakeDefault", alter: "تعيين كفرع رئيسي"))
                                        .font(BranchType.buttonTitle)
                                }
                                .foregroundColor(Color(uiColor: .ppWarning))
                                .padding(.horizontal, 14)
                                .frame(height: 44)
                                .background(Color(uiColor: .ppWarning).opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(BranchPressStyle())
                            .disabled(isCommandBusy)
                            .hoverEffect(.highlight)
                        }

                        Button(action: onToggleActive) {
                            HStack(spacing: 6) {
                                Image(systemName: branch.isActive ? "pause.circle.fill" : "play.circle.fill")
                                    .font(BranchType.captionBold)
                                Text(branch.isActive ? Language.get("Branches_Deactivate", alter: "تعطيل") : Language.get("Branches_Activate", alter: "تفعيل"))
                                    .font(BranchType.buttonTitle)
                            }
                            .foregroundColor(branch.isActive ? Color(uiColor: .ppError) : Color(uiColor: .ppSuccess))
                            .padding(.horizontal, 14)
                            .frame(height: 44)
                            .background((branch.isActive ? Color(uiColor: .ppError) : Color(uiColor: .ppSuccess)).opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(BranchPressStyle())
                        .disabled(isCommandBusy)
                        .hoverEffect(.highlight)
                    }

                    Button(action: onEdit) {
                        HStack(spacing: 6) {
                            Image(systemName: "pencil")
                                .font(BranchType.captionBold)
                            Text(Language.get("Edit", alter: "تعديل"))
                                .font(BranchType.buttonTitle)
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 18)
                        .frame(height: 44)
                        .background(AdminSurface.primary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .shadow(color: AdminSurface.primary.opacity(0.3), radius: 6, y: 2)
                    }
                    .buttonStyle(BranchPressStyle())
                    .hoverEffect(.lift)
                }
            }
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(AdminSurface.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.8), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.04), radius: 10, y: 3)
        )
    }

    private var telemetryGrid: some View {
        HStack(spacing: 14) {
            studioMetricCard(
                title: Language.get("Branches_Stock_Mode", alter: "نوع المخزون"),
                value: branch.localizedStockModeName(),
                subtitle: branch.stockMode == .branch
                    ? Language.get("Branches_Stock_Shared_Help", alter: "جميع الفروع تشارك نفس المخزون.")
                    : Language.get("Branches_Stock_Separate_Help", alter: "كل فرع يدير مخزونه الخاص."),
                icon: branch.stockMode == .branch ? "shippingbox.fill" : "person.2.fill",
                color: AdminSurface.primary
            )

            studioMetricCard(
                title: Language.get("Branches_Agents", alter: "الوكلاء"),
                value: "\(agentCount)",
                subtitle: agentCount > 0
                    ? Language.get("Branches_Telemetry_Agents_Unit", alter: "وكيل نشط مسجل")
                    : Language.get("Branches_No_Agents_Assigned", alter: "لا يوجد وكلاء معينون"),
                icon: "person.badge.shield.checkmark.fill",
                color: Color(uiColor: .ppSuccess)
            )

            studioMetricCard(
                title: Language.get("Branches_Address", alter: "العنوان"),
                value: branch.address.isEmpty ? "—" : branch.address,
                subtitle: branch.formattedBluePlateAddress() ?? Language.get("Branches_Region_Qatar", alter: "دولة قطر"),
                icon: branch.hasCoordinates ? "mappin.and.ellipse" : "location.slash.fill",
                color: branch.hasCoordinates ? Color(uiColor: .ppAccent) : AdminSurface.amber
            )
        }
    }

    private func studioMetricCard(title: String, value: String, subtitle: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(BranchType.subheadlineMedium)
                    .foregroundColor(AdminSurface.secondaryText)
                Spacer()
                Image(systemName: icon)
                    .font(BranchType.headline)
                    .foregroundColor(color)
            }
            Text(value)
                .font(BranchType.title2)
                .foregroundColor(AdminSurface.primaryText)
                .lineLimit(1)
            Text(subtitle)
                .font(BranchType.caption)
                .foregroundColor(AdminSurface.secondaryText)
                .lineLimit(1)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AdminSurface.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.8), lineWidth: 0.8)
                )
        )
    }

    private var consumerStockCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(isConsumerStock ? AdminSurface.primary.opacity(0.12) : AdminSurface.control)
                        .frame(width: 42, height: 42)
                    Image(systemName: isConsumerStock ? "iphone.badge.play" : "iphone")
                        .font(BranchType.headline)
                        .foregroundColor(isConsumerStock ? AdminSurface.primary : AdminSurface.secondaryText)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(Language.get("Branches_Studio_UserAppStockTitle", alter: "مخزون تطبيق المستخدمين (iOS)"))
                            .font(BranchType.title3)
                            .foregroundColor(AdminSurface.primaryText)

                        if isConsumerStock {
                            ConsumerStockSyncPill(state: consumerStockSyncState)
                        }
                    }

                    Text(Language.get("Branches_Studio_UserAppStockSubtitle", alter: "الفرع الذي يُعرض مخزونه للمستخدمين في متجر التطبيق ويتم خصم المبيعات منه"))
                        .font(BranchType.caption)
                        .foregroundColor(AdminSurface.secondaryText)
                }

                Spacer()

                if canManageConsumerStock && isConsumerStock && [.failed, .unknown].contains(consumerStockSyncState) {
                    Button(action: onRetrySync) {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                            Text(Language.get("Branches_SyncRetry_Action", alter: "إعادة مزامنة المخزون"))
                        }
                        .font(BranchType.captionBold)
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 38)
                        .background(AdminSurface.amber, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(BranchPressStyle())
                    .disabled(isCommandBusy)
                } else if canManageConsumerStock && !isConsumerStock && branch.isActive {
                    Button(action: onSetConsumerStock) {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(BranchType.captionBold)
                            Text(Language.get("Branches_Studio_SetUserAppStock", alter: "اعتماد مخزون هذا الفرع لتطبيق المستخدمين"))
                                .font(BranchType.buttonTitle)
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 38)
                        .background(AdminSurface.primary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(BranchPressStyle())
                    .disabled(isCommandBusy)
                    .hoverEffect(.lift)
                }
            }

            Text(Language.get("Branches_UserAppStock_Help", alter: "اعتماد مخزون هذا الفرع كمخزون متاح للمستخدمين في تطبيق Pure Pets للعملاء."))
                .font(BranchType.body)
                .foregroundColor(AdminSurface.secondaryText)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AdminSurface.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(
                            isConsumerStock ? AdminSurface.primary.opacity(0.4) : Color(uiColor: .ppSurfaceBorder).opacity(0.8),
                            lineWidth: isConsumerStock ? 1.4 : 0.8
                        )
                )
        )
    }

    private var capabilitiesComplianceCard: some View {
        let activeCaps = BranchCapabilityDescriptor.allCases.filter { branch.hasCapability($0.rawValue) }
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "checkmark.shield.fill")
                    .font(BranchType.headline)
                    .foregroundColor(AdminSurface.primary)
                Text(Language.get("Branches_Capabilities_Title", alter: "القدرات والخدمات التشغيلية"))
                    .font(BranchType.title3)
                    .foregroundColor(AdminSurface.primaryText)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(activeCaps) { cap in
                        HStack(spacing: 5) {
                            Image(systemName: cap.symbol)
                                .font(BranchType.captionBold)
                            Text(cap.title)
                                .font(BranchType.captionBold)
                        }
                        .foregroundColor(AdminSurface.primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(AdminSurface.primary.opacity(0.10), in: Capsule())
                    }
                }
            }

            Divider()

            HStack(spacing: 20) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Language.get("Branches_Manager_Title", alter: "مدير الفرع المسؤول"))
                        .font(BranchType.caption)
                        .foregroundColor(AdminSurface.secondaryText)
                    Text(branch.managerName?.isEmpty == false ? branch.managerName! : (branch.managerId?.isEmpty == false ? PPBranchFormatters.bidiIsolated(branch.managerId!) : Language.get("Branches_Manager_None", alter: "لم يُعيَّن مدير بعد")))
                        .font(BranchType.bodyBold)
                        .foregroundColor(AdminSurface.primaryText)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(Language.get("Branches_CRNumber", alter: "السجل التجاري (CR)"))
                        .font(BranchType.caption)
                        .foregroundColor(AdminSurface.secondaryText)
                    Text(branch.crNumber?.isEmpty == false ? PPBranchFormatters.bidiIsolated(branch.crNumber!) : "—")
                        .font(BranchType.bodyBold)
                        .foregroundColor(AdminSurface.primaryText)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(Language.get("Branches_TaxNumber", alter: "الرقم الضريبي (TIN)"))
                        .font(BranchType.caption)
                        .foregroundColor(AdminSurface.secondaryText)
                    Text(branch.taxNumber?.isEmpty == false ? PPBranchFormatters.bidiIsolated(branch.taxNumber!) : "—")
                        .font(BranchType.bodyBold)
                        .foregroundColor(AdminSurface.primaryText)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(Language.get("Branches_OperatingHours", alter: "ساعات العمل التشغيلية"))
                        .font(BranchType.caption)
                        .foregroundColor(AdminSurface.secondaryText)
                    Text(branch.operatingHours?.isEmpty == false ? PPBranchFormatters.bidiIsolated(branch.operatingHours!) : "—")
                        .font(BranchType.bodyBold)
                        .foregroundColor(AdminSurface.primaryText)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AdminSurface.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.8), lineWidth: 0.8)
                )
        )
    }

    private var stockArchitectureCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "cube.transparent.fill")
                    .font(BranchType.headline)
                    .foregroundColor(AdminSurface.primary)
                Text(Language.get("Branches_Studio_StockArchitecture", alter: "بنية إدارة المخزون"))
                    .font(BranchType.title3)
                    .foregroundColor(AdminSurface.primaryText)
            }

            Text(branch.stockMode == .branch
                 ? Language.get("Branches_Stock_Shared_Help", alter: "جميع الفروع تشارك نفس المخزون.")
                 : Language.get("Branches_Stock_Separate_Help", alter: "كل فرع يدير مخزونه الخاص."))
                .font(BranchType.body)
                .foregroundColor(AdminSurface.secondaryText)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AdminSurface.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.8), lineWidth: 0.8)
                )
        )
    }

    private var workforceCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "person.2.fill")
                    .font(BranchType.headline)
                    .foregroundColor(Color(uiColor: .ppSuccess))
                Text(Language.get("Branches_Studio_WorkforceDeployment", alter: "توزيع القوة البشرية"))
                    .font(BranchType.title3)
                    .foregroundColor(AdminSurface.primaryText)
                Spacer()
                Text("\(agentCount) \(Language.get("Branches_Agents", alter: "الوكلاء"))")
                    .font(BranchType.captionBold)
                    .foregroundColor(Color(uiColor: .ppSuccess))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color(uiColor: .ppSuccess).opacity(0.12), in: Capsule())
            }

            Text(agentCount > 0
                 ? String(format: Language.get("Branches_Workforce_Active_Format", alter: "يوجد %ld وكيل نشط مسجل ضمن هذا النطاق التشغيلي لتنفيذ الطلبات وحركة المخزون."), agentCount)
                 : Language.get("Branches_Workforce_Empty", alter: "لم يتم ربط أي وكلاء مبيعات بهذا الفرع حتى الآن. يمكنك تعيين الوكلاء من قسم إدارة الوكلاء."))
                .font(BranchType.body)
                .foregroundColor(AdminSurface.secondaryText)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AdminSurface.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.8), lineWidth: 0.8)
                )
        )
    }

    private var locationContactCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "phone.fill")
                    .font(BranchType.headline)
                    .foregroundColor(Color(uiColor: .ppAccent))
                Text(Language.get("Branches_Studio_LocationDispatch", alter: "الموقع والاتصال الميداني"))
                    .font(BranchType.title3)
                    .foregroundColor(AdminSurface.primaryText)
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Language.get("Branches_Address", alter: "العنوان"))
                        .font(BranchType.captionMedium)
                        .foregroundColor(AdminSurface.secondaryText)
                    Text(branch.address.isEmpty ? "—" : branch.address)
                        .font(BranchType.bodyBold)
                        .foregroundColor(AdminSurface.primaryText)
                    if let bluePlate = branch.formattedBluePlateAddress() {
                        Text(bluePlate)
                            .font(BranchType.caption)
                            .foregroundColor(AdminSurface.secondaryText)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if !branch.address.isEmpty {
                    Button(action: {
                        UIPasteboard.general.string = branch.address
                        onShowToast(Language.get("Branches_Address_Copied", alter: "تم نسخ العنوان إلى الحافظة"), false)
                    }) {
                        HStack(spacing: 4) {
                            Image(systemName: "doc.on.doc")
                                .font(BranchType.captionBold)
                            Text(Language.get("Branches_Copy_Address", alter: "نسخ"))
                                .font(BranchType.captionBold)
                        }
                        .foregroundColor(AdminSurface.primary)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 36)
                        .background(AdminSurface.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(BranchPressStyle())
                    .hoverEffect(.highlight)
                }

                Divider().frame(height: 36)

                VStack(alignment: .leading, spacing: 4) {
                    Text(Language.get("Branches_Phone", alter: "الهاتف"))
                        .font(BranchType.captionMedium)
                        .foregroundColor(AdminSurface.secondaryText)
                    Text(branch.phone.isEmpty ? "—" : PPBranchFormatters.bidiIsolated(branch.phone))
                        .font(BranchType.bodyBold)
                        .foregroundColor(AdminSurface.primaryText)
                    if let email = branch.email, !email.isEmpty {
                        Text(PPBranchFormatters.bidiIsolated(email))
                            .font(BranchType.caption)
                            .foregroundColor(AdminSurface.secondaryText)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let dial = PPBranchFormatters.dialablePhone(branch.phone), let url = URL(string: "tel://\(dial)") {
                    Button(action: {
                        UIApplication.shared.open(url)
                    }) {
                        HStack(spacing: 4) {
                            Image(systemName: "phone.arrow.up.right.fill")
                                .font(BranchType.captionBold)
                            Text(Language.get("Branches_Call_Phone", alter: "اتصال"))
                                .font(BranchType.captionBold)
                        }
                        .foregroundColor(Color(uiColor: .ppSuccess))
                        .padding(.horizontal, 10)
                        .frame(minHeight: 36)
                        .background(Color(uiColor: .ppSuccess).opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(BranchPressStyle())
                    .hoverEffect(.highlight)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AdminSurface.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.8), lineWidth: 0.8)
                )
        )
    }

    private var governanceCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "shield.lefthalf.filled")
                    .font(BranchType.headline)
                    .foregroundColor(AdminSurface.primary)
                Text(Language.get("Branches_Studio_Governance", alter: "الحوكمة والسجلات"))
                    .font(BranchType.title3)
                    .foregroundColor(AdminSurface.primaryText)
                Spacer()
                Text(String(
                    format: Language.get("Branches_Revision_Format", alter: "الإصدار #%ld · المخطط V%ld"),
                    branch.revision,
                    max(2, branch.schemaVersion)
                ))
                .font(BranchType.captionBold)
                .foregroundColor(AdminSurface.primary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(AdminSurface.primary.opacity(0.10), in: Capsule())
            }

            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Language.get("Branches_DocID", alter: "معرّف الوثيقة"))
                        .font(BranchType.caption)
                        .foregroundColor(AdminSurface.secondaryText)
                    Text(PPBranchFormatters.bidiIsolated(branch.branchID))
                        .font(BranchType.captionBold)
                        .foregroundColor(AdminSurface.primaryText)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(Language.get("Branches_CreatedAt", alter: "تاريخ الإنشاء"))
                        .font(BranchType.caption)
                        .foregroundColor(AdminSurface.secondaryText)
                    Text(PPBranchFormatters.mediumDateTime(branch.createdAt))
                        .font(BranchType.captionBold)
                        .foregroundColor(AdminSurface.primaryText)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(Language.get("Branches_UpdatedAt", alter: "آخر تحديث"))
                        .font(BranchType.caption)
                        .foregroundColor(AdminSurface.secondaryText)
                    Text(PPBranchFormatters.mediumDateTime(branch.updatedAt))
                        .font(BranchType.captionBold)
                        .foregroundColor(AdminSurface.primaryText)
                }

                if !branch.updatedBy.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Language.get("Branches_UpdatedBy", alter: "آخر تعديل بواسطة"))
                            .font(BranchType.caption)
                            .foregroundColor(AdminSurface.secondaryText)
                        Text(PPBranchFormatters.bidiIsolated(branch.updatedBy))
                            .font(BranchType.captionBold)
                            .foregroundColor(AdminSurface.primaryText)
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AdminSurface.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.8), lineWidth: 0.8)
                )
        )
    }
}

// MARK: - Skeleton Shimmer Card

@MainActor
private struct BranchCardSkeletonView: View {
    @State private var isShimmering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.gray.opacity(0.15))
                .frame(width: 52, height: 52)

            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.gray.opacity(0.15))
                    .frame(width: 140, height: 16)
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.gray.opacity(0.12))
                    .frame(width: 90, height: 12)
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.gray.opacity(0.10))
                    .frame(width: 180, height: 12)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AdminSurface.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.7), lineWidth: 0.8)
                )
        )
        .opacity(reduceMotion ? 1.0 : (isShimmering ? 0.5 : 1.0))
        .onAppear {
            if !reduceMotion {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    isShimmering = true
                }
            }
        }
    }
}

// Note: AdminBranchEditorSheet and PPBranchEditorView are defined in PPBranchEditorView.swift
