//
//  ProvidersView.swift
//  PurePetsAdmin
//
//  Reimagined from absolute first principles for PurePets Flagship Admin.
//

import SwiftUI
import UIKit
import FirebaseAuth
import FirebaseFirestore
import FirebaseFunctions

extension PPProviderApplication: @unchecked Sendable, Identifiable {
    public var id: String {
        return applicationID.isEmpty ? userId : applicationID
    }
}

extension PPProviderPlan: @unchecked Sendable, Identifiable {
    public var id: String { planID }
}

extension PPProviderCommissionRecord: @unchecked Sendable, Identifiable {
    public var id: String { recordID }
}

// MARK: - Color & Token Constants

private enum ProviderTheme {
    static let pending = Color(red: 0.96, green: 0.62, blue: 0.14) // Amber
    static let approved = Color(red: 0.08, green: 0.74, blue: 0.48) // Emerald
    static let rejected = Color(red: 0.94, green: 0.28, blue: 0.34) // Crimson
    static let changesRequested = Color(red: 0.95, green: 0.45, blue: 0.15) // Warning Tangerine
    static let resubmitted = Color(red: 0.35, green: 0.45, blue: 0.95) // Royal Indigo
    static let brand = AdminSurface.primary
    
    static func tone(for status: String) -> (color: Color, text: String, symbol: String) {
        switch status.lowercased() {
        case "approved":
            return (approved, Language.get("Providers_Approved", alter: "مقبول ومفعّل"), "checkmark.seal.fill")
        case "rejected":
            return (rejected, Language.get("Providers_Rejected", alter: "مرفوض"), "xmark.octagon.fill")
        case "under_review":
            return (Color.indigo, Language.get("Providers_UnderReview", alter: "قيد المراجعة"), "hourglass.circle.fill")
        case "changes_requested":
            return (changesRequested, Language.get("Providers_ChangesRequested", alter: "تعديلات مطلوبة"), "exclamationmark.bubble.fill")
        case "resubmitted":
            return (resubmitted, Language.get("Providers_Resubmitted", alter: "معاد تقديمه"), "arrow.counterclockwise.circle.fill")
        default: // pending / submitted
            return (pending, Language.get("Providers_Pending", alter: "بانتظار القرار"), "clock.arrow.circlepath")
        }
    }
    
    static func localizedType(_ type: String) -> (text: String, icon: String) {
        switch type.lowercased() {
        case "organization":
            return (Language.get("Providers_Type_organization", alter: "جهة تبنٍّ"), "building.2")
        case "marketplace", "store":
            return (Language.get("Providers_Type_Marketplace", alter: "متجر تجاري"), "bag.fill")
        case "clinic", "vet", "veterinarian":
            return (Language.get("Providers_Type_Clinic", alter: "عيادة بيطرية"), "cross.case.fill")
        case "delivery", "delivery_company":
            return (Language.get("Providers_Type_Delivery", alter: "شركة توصيل"), "shippingbox.fill")
        case "services", "service_provider":
            return (Language.get("Providers_Type_Services", alter: "مقدم خدمات"), "pawprint.fill")
        default:
            return (type.isEmpty ? Language.get("Providers_Type_General", alter: "مزود خدمة") : type, "person.badge.shield.checkmark.fill")
        }
    }
}

// MARK: - Provider Tab Identifier

public enum ProviderTab: String, CaseIterable, Sendable {
    case subscriptions
    case applications
    case plans
    case features
    case accounting

    var localizedTitle: String {
        switch self {
        case .subscriptions: return Language.get("PartnerSub_Tab", alter: "الاشتراكات")
        case .applications: return Language.get("Providers_Applications_Tab", alter: "الطلبات")
        case .plans: return Language.get("Providers_Plans_Tab", alter: "الباقات")
        case .features: return Language.get("Providers_Features_Tab", alter: "الميزات")
        case .accounting: return Language.get("Providers_Accounting_Tab", alter: "المحاسبة")
        }
    }

    var icon: String {
        switch self {
        case .subscriptions: return "calendar.badge.clock"
        case .applications: return "tray.full.fill"
        case .plans: return "square.stack.3d.up"
        case .features: return "slider.horizontal.3"
        case .accounting: return "building.columns"
        }
    }
}

// Official delivery access review is available to technical roots and the
// canonical Pure Pets Owner only. The UID check is intentional: ordinary
// company owners and delegated staff must not gain workforce-provisioning access.
private enum AdminDeliveryAccessReviewerPolicy {
    static let officialOwnerUID = "PUIDPOFFICILAL20262214"

    static func allows(uid: String, staff: PPStaffDoc) -> Bool {
        guard staff.uid == uid, staff.isActive(), staff.hasGlobalScope() else { return false }
        if staff.roleIdentifier == "super_admin" {
            return staff.hasPermission("iam.staff.create")
        }
        return uid == officialOwnerUID
            && staff.roleIdentifier == "owner"
            && staff.hasPermission("providers.manage")
            && staff.hasPermission("delivery.driver.manage")
    }
}

// MARK: - Main Providers Hub (Tabbed: Subscriptions · Applications · Plans · Features · Accounting)

public struct AdminProvidersView: View {
    public var onDismiss: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedTab: ProviderTab
    @State private var ledgerReaderUID: String?

    private var visibleProviderTabs: [ProviderTab] {
        ProviderTab.allCases.filter { $0 != .accounting || (ledgerReaderUID != nil && PPProviderService.canViewAccounting) }
    }
    @StateObject private var sharedViewModel = ProviderApplicationsViewModel()
    @State private var deliveryAccessPresentation: AdminDeliveryReviewerPresentation? = nil
    @State private var deliveryReviewerUID: String? = nil
    @State private var workspaceActor = Auth.auth().currentUser?.uid
    @State private var deliveryReviewerAuthListener: AuthStateDidChangeListenerHandle? = nil
    @State private var pendingDeliveryAccessDeepLinkConsumed = false
    private let initialApplicationID: String?
    private let initialDeliveryAccessRequestUID: String?

    // The staff cache is populated asynchronously and is not observable by this
    // view. Resolve it into local state so the owner entry appears after the
    // canonical staff read instead of being permanently omitted on first render.
    private func refreshDeliveryReviewerAccess(for uid: String) {
        PPStaffAuth.shared().refreshCurrentStaff { staff, error in
            DispatchQueue.main.async {
                guard Auth.auth().currentUser?.uid == uid else { return }
                self.ledgerReaderUID = error == nil && PPProviderService.canViewAccounting ? uid : nil
                guard error == nil, let staff,
                      AdminDeliveryAccessReviewerPolicy.allows(uid: uid, staff: staff) else {
                    self.deliveryReviewerUID = nil
                    return
                }
                self.deliveryReviewerUID = uid
                if !self.pendingDeliveryAccessDeepLinkConsumed,
                   let reqUID = self.initialDeliveryAccessRequestUID, !reqUID.isEmpty {
                    self.pendingDeliveryAccessDeepLinkConsumed = true
                    self.deliveryAccessPresentation = AdminDeliveryReviewerPresentation(id: uid)
                }
            }
        }
    }

    public init(initialTab: ProviderTab = .subscriptions,
                initialApplicationID: String? = nil,
                initialDeliveryAccessRequestUID: String? = nil,
                onDismiss: (() -> Void)? = nil) {
        _selectedTab = State(initialValue: initialTab)
        self.initialApplicationID = initialApplicationID?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.initialDeliveryAccessRequestUID = initialDeliveryAccessRequestUID?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.onDismiss = onDismiss
    }

    public var body: some View {
        NavigationStack {
            workspace
                .toolbar(.hidden, for: .navigationBar)
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .onAppear {
            if deliveryReviewerAuthListener == nil {
                deliveryReviewerAuthListener = Auth.auth().addStateDidChangeListener { _, user in
                    let nextActor = user?.uid
                    DispatchQueue.main.async {
                        guard workspaceActor != nextActor else { return }
                        workspaceActor = nextActor
                        sharedViewModel.resetForActorChange()
                        if nextActor != nil && selectedTab == .applications { sharedViewModel.startListening() }
                    }
                    guard let uid = nextActor else {
                        DispatchQueue.main.async {
                            self.deliveryReviewerUID = nil
                            self.ledgerReaderUID = nil
                        }
                        return
                    }
                    self.refreshDeliveryReviewerAccess(for: uid)
                }
            }
        }
        .onDisappear {
            if let deliveryReviewerAuthListener {
                Auth.auth().removeStateDidChangeListener(deliveryReviewerAuthListener)
            }
            deliveryReviewerAuthListener = nil
            deliveryReviewerUID = nil
            ledgerReaderUID = nil
        }
        .sheet(item: $deliveryAccessPresentation) { presentation in
            AdminDeliveryAccessReviewSheet(uid: presentation.id)
                .id(presentation.id)
                .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        }
    }

    private var workspace: some View {
        GeometryReader { geometry in
            let isRegular = geometry.size.width >= 760 && !dynamicTypeSize.isAccessibilitySize
            let containerMaxWidth: CGFloat = isRegular ? 1200 : .infinity

            ZStack(alignment: .top) {
                AdminSurface.background.ignoresSafeArea()

                VStack(spacing: 0) {
                    workspaceHeader(isRegular: isRegular)
                    Divider()
                    providerTabContent(isRegular: isRegular)
                        .frame(maxWidth: containerMaxWidth)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if !isRegular {
                        VStack(spacing: 0) {
                            Divider()
                            providerTabPicker
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        // Extend the bar's surface into the home-indicator area;
                        // its controls and the content viewport keep native insets.
                        .background(AdminSurface.surface, ignoresSafeAreaEdges: .bottom)
                    }
                }
            }
        }
    }

    private func workspaceHeader(isRegular: Bool) -> some View {
        HStack(spacing: 8) {
            Button(action: handleDismiss) {
                Image(systemName: "chevron.backward")
                    .font(.headline)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Language.get("Back", alter: "رجوع"))
            if isRegular {
                scrollingProviderRail
                Button { sharedViewModel.fetch() } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 44, height: 44)
                }
                .accessibilityLabel(Language.get("Refresh", alter: "تحديث") + " " + ProviderTab.applications.localizedTitle)
                .keyboardShortcut("r", modifiers: .command)
            } else {
                Text(Language.get("Providers_Management_Title", alter: "إدارة منظومة المزودين"))
                    .font(PPBrandFont.bold(size: 17, relativeTo: .headline))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
            }
            if deliveryReviewerUID != nil {
                Button {
                    guard let uid = deliveryReviewerUID else { return }
                    deliveryAccessPresentation = AdminDeliveryReviewerPresentation(id: uid)
                } label: {
                    Image(systemName: "person.badge.shield.checkmark")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Language.get("AccessReview_title", alter: nil))
                .accessibilityHint(Language.get("AccessReview_subtitle", alter: nil))
                .accessibilityIdentifier("admin.providers.delivery")
            } else if !isRegular {
                Color.clear.frame(width: 44, height: 1).accessibilityHidden(true)
            }
        }
        .foregroundStyle(AdminSurface.primaryText)
        .buttonStyle(ProviderPressStyle())
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(AdminSurface.surface, ignoresSafeAreaEdges: .top)
    }

    private func handleDismiss() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if let onDismiss {
            onDismiss()
        } else {
            dismiss()
            PPAdminNavigationFallback.popOrDismiss()
        }
    }

    // MARK: - AION · Workspace rail
    private var providerTabPicker: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                scrollingProviderRail
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 2) {
                        ForEach(visibleProviderTabs, id: \.self) { tab in
                            providerRailButton(tab, expands: true)
                        }
                    }
                    scrollingProviderRail
                }
            }
        }
        .padding(.horizontal, 4)
    }

    private var scrollingProviderRail: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(visibleProviderTabs.enumerated()), id: \.element) { index, tab in
                        providerRailButton(tab, expands: false)
                            .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                            .id(tab)
                    }
                }
            }
            .onAppear { proxy.scrollTo(selectedTab, anchor: .center) }
            .onChange(of: visibleProviderTabs) { _, _ in
                proxy.scrollTo(selectedTab, anchor: .center)
            }
            .onChange(of: selectedTab) { _, tab in
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                    proxy.scrollTo(tab, anchor: .center)
                }
            }
        }
    }

    private func providerRailButton(_ tab: ProviderTab, expands: Bool) -> some View {
        let isSelected = selectedTab == tab
        let pendingCount = tab == .applications ? sharedViewModel.pendingCount : 0
        return Button {
            guard selectedTab != tab else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                selectedTab = tab
            }
        } label: {
            VStack(spacing: 4) {
                HStack(spacing: 3) {
                    Image(systemName: tab.icon)
                        .font(.system(size: 16, weight: isSelected ? .semibold : .regular))
                    if pendingCount > 0 {
                        Text(pendingCount, format: .number)
                            .font(PPBrandFont.bold(size: 10, relativeTo: .caption2))
                            .foregroundStyle(AdminSurface.primaryText)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(ProviderTheme.pending.opacity(0.24), in: Capsule())
                    }
                }
                Text(tab.localizedTitle)
                    .font(PPBrandFont.bold(size: 12.5, relativeTo: .caption))
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(isSelected ? AdminSurface.primary : AdminSurface.secondaryText)
            .padding(.horizontal, expands ? 2 : 9)
            .padding(.vertical, 6)
            .frame(minWidth: 44, maxWidth: expands ? .infinity : nil, minHeight: 52)
            .overlay(alignment: .top) {
                if isSelected {
                    Capsule().fill(AdminSurface.primary).frame(width: 24, height: 2).accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ProviderPressStyle())
        .accessibilityIdentifier("admin.providers.tab." + tab.rawValue)
        .accessibilityLabel(tab.localizedTitle)
        .accessibilityValue(pendingCount > 0 ? String(pendingCount) : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private func providerTabContent(isRegular: Bool) -> some View {
        switch selectedTab {
        case .subscriptions:
            AdminLegacyViewControllerWrapper { PPProviderSubscriptionsViewController() }
        case .applications:
            AdminProviderApplicationsView(viewModel: sharedViewModel, isRegular: isRegular, initialApplicationID: initialApplicationID)
        case .plans:
            AdminLegacyViewControllerWrapper {
                let vc = PPProviderPlansViewController()
                vc.isEmbeddedInTab = true
                return vc
            }
        case .features:
            if let staff = PPStaffAuth.shared().cachedCurrentStaff, staff.uid == Auth.auth().currentUser?.uid,
               staff.isActive(), staff.hasPermission("providers.view") || staff.hasPermission("providers.manage") {
                AdminProviderFeaturesView(isRegular: isRegular)
            } else {
                Text(Language.get("PartnerSub_Permission", alter: nil)).font(AdminType.body)
            }
        case .accounting:
            if let ledgerReaderUID, ledgerReaderUID == Auth.auth().currentUser?.uid, PPProviderService.canViewAccounting {
                AdminProviderAccountingView(isEmbeddedInTab: true).id(ledgerReaderUID)
            } else {
                Text(Language.get("Fin_Access", alter: nil))
                    .font(AdminType.body)
            }
        }
    }
}

// MARK: - Reusable Legacy VC Wrapper

private struct AdminLegacyViewControllerWrapper: UIViewControllerRepresentable {
    let factory: () -> UIViewController

    func makeUIViewController(context: Context) -> UIViewController { factory() }
    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
}

// MARK: - NextGen V10 Provider Feature & Entitlement Catalog (First Principles)

public struct ProviderFeatureModel: Identifiable, Hashable, Sendable {
    public let id: String
    public let featureKey: String
    public let titleAr: String
    public let titleEn: String
    public let descriptionAr: String
    public let descriptionEn: String
    public let planID: String
    public let planNameAr: String
    public let planNameEn: String
    public let providerType: String
    public let planStatus: String
    public let enabled: Bool
    public let limitValue: String

    public var isUnlimited: Bool {
        let clean = limitValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty || clean == "0" || clean.lowercased() == "unlimited"
    }

    public var localizedTitle: String {
        let isArabic = Language.isRTL()
        if isArabic {
            if !titleAr.isEmpty { return titleAr }
            if !titleEn.isEmpty { return titleEn }
            return featureKey
        } else {
            if !titleEn.isEmpty { return titleEn }
            if !titleAr.isEmpty { return titleAr }
            return featureKey
        }
    }

    public var localizedDescription: String {
        let isArabic = Language.isRTL()
        if isArabic {
            if !descriptionAr.isEmpty { return descriptionAr }
            return descriptionEn
        } else {
            if !descriptionEn.isEmpty { return descriptionEn }
            return descriptionAr
        }
    }

    public var localizedPlanName: String {
        let isArabic = Language.isRTL()
        if isArabic {
            if !planNameAr.isEmpty { return planNameAr }
            if !planNameEn.isEmpty { return planNameEn }
            return planID
        } else {
            if !planNameEn.isEmpty { return planNameEn }
            if !planNameAr.isEmpty { return planNameAr }
            return planID
        }
    }

    public var localizedProviderType: String {
        let type = providerType.lowercased()
        let direct = Language.get("Providers_Type_\(type)", alter: "")
        if !direct.isEmpty && direct != "Providers_Type_\(type)" {
            return direct
        }
        return ProviderTheme.localizedType(providerType).text
    }

    public var sectorIcon: String {
        let token = providerType.lowercased()
        if token.contains("market") || token.contains("store") || token.contains("سوق") || token.contains("متجر") {
            return "cart.fill"
        } else if token.contains("pharm") || token.contains("med") || token.contains("صيدل") {
            return "cross.case.fill"
        } else if token.contains("clinic") || token.contains("vet") || token.contains("عياد") || token.contains("بيطر") {
            return "stethoscope"
        } else if token.contains("delivery") || token.contains("توصيل") {
            return "box.truck.badge.clock.fill"
        } else if token.contains("hotel") || token.contains("board") || token.contains("فندق") || token.contains("استضاف") {
            return "bed.double.fill"
        } else if token.contains("train") || token.contains("تدريب") {
            return "figure.walk"
        } else if token.contains("groom") || token.contains("salon") || token.contains("حلاق") {
            return "scissors"
        } else if token.contains("product") || token.contains("produce") || token.contains("إنتاج") {
            return "building.2.crop.break.fill"
        } else if token.contains("service") || token.contains("خدم") {
            return "pawprint.fill"
        }
        return "shield.lefthalf.filled.badge.checkmark"
    }

    public var sectorColor: Color {
        let token = providerType.lowercased()
        if token.contains("market") || token.contains("store") || token.contains("سوق") || token.contains("متجر") {
            return Color.blue
        } else if token.contains("pharm") || token.contains("med") || token.contains("صيدل") {
            return Color.purple
        } else if token.contains("clinic") || token.contains("vet") || token.contains("عياد") || token.contains("بيطر") {
            return Color(red: 0.08, green: 0.74, blue: 0.48) // Emerald
        } else if token.contains("delivery") || token.contains("توصيل") {
            return Color(red: 0.95, green: 0.45, blue: 0.15) // Orange
        } else if token.contains("hotel") || token.contains("board") || token.contains("فندق") {
            return Color.indigo
        } else if token.contains("train") || token.contains("تدريب") {
            return Color.orange
        } else if token.contains("groom") || token.contains("salon") {
            return Color.pink
        } else if token.contains("product") || token.contains("produce") || token.contains("إنتاج") {
            return Color(red: 0.15, green: 0.68, blue: 0.85) // Cyan
        } else if token.contains("service") || token.contains("خدم") {
            return Color.teal
        }
        return AdminSurface.primary
    }

    public func matches(query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return true }
        return featureKey.lowercased().contains(q) ||
            titleAr.lowercased().contains(q) ||
            titleEn.lowercased().contains(q) ||
            planNameAr.lowercased().contains(q) ||
            planNameEn.lowercased().contains(q) ||
            planID.lowercased().contains(q) ||
            providerType.lowercased().contains(q) ||
            localizedProviderType.lowercased().contains(q) ||
            descriptionAr.lowercased().contains(q) ||
            descriptionEn.lowercased().contains(q)
    }
}

public enum FeatureFilterOption: String, CaseIterable, Identifiable, Sendable {
    case all
    case activeOnly
    case limitsOnly
    case inactiveOnly

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .all: return Language.get("All", alter: "الكل")
        case .activeOnly: return Language.get("active_features_word", alter: "المفعلة")
        case .limitsOnly: return Language.get("limits_count_word", alter: "ذات قيود")
        case .inactiveOnly: return Language.get("Providers_Status_Inactive", alter: "المعطلة")
        }
    }
}

@MainActor
final class ProviderFeaturesViewModel: ObservableObject {
    @Published var allFeatures: [ProviderFeatureModel] = []
    @Published var availableProviderTypes: [String] = []
    @Published var selectedProviderType: String? = nil // nil = All
    @Published var activeFilter: FeatureFilterOption = .all
    @Published var searchQuery: String = ""
    @Published var isLoading: Bool = false
    @Published var isRefreshing: Bool = false
    @Published var error: Error? = nil
    @Published var selectedFeatureForDetail: ProviderFeatureModel? = nil
    @Published var copiedKeyToast: String? = nil

    // Telemetry
    var totalCount: Int { allFeatures.count }
    var activeCount: Int { allFeatures.filter(\.enabled).count }
    var sectorsCount: Int { availableProviderTypes.count }
    var limitsCount: Int { allFeatures.filter { !$0.isUnlimited }.count }

    var activePercentage: Int {
        totalCount > 0 ? Int((Double(activeCount) / Double(totalCount)) * 100) : 0
    }

    var filteredFeatures: [ProviderFeatureModel] {
        var result = allFeatures

        if let selectedType = selectedProviderType, !selectedType.isEmpty {
            result = result.filter { $0.providerType.caseInsensitiveCompare(selectedType) == .orderedSame }
        }

        switch activeFilter {
        case .all:
            break
        case .activeOnly:
            result = result.filter { $0.enabled }
        case .limitsOnly:
            result = result.filter { !$0.isUnlimited }
        case .inactiveOnly:
            result = result.filter { !$0.enabled }
        }

        let cleanQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanQuery.isEmpty {
            result = result.filter { $0.matches(query: cleanQuery) }
        }

        return result
    }

    func countForType(_ type: String?) -> Int {
        guard let type = type, !type.isEmpty else {
            return allFeatures.count
        }
        return allFeatures.filter { $0.providerType.caseInsensitiveCompare(type) == .orderedSame }.count
    }

    func fetch(isPullToRefresh: Bool = false) {
        guard !isLoading, !isRefreshing else { return }
        if isPullToRefresh {
            isRefreshing = true
        } else {
            isLoading = true
        }
        error = nil

        PPProviderService.shared().fetchPlans { [weak self] plans, err in
            guard let self = self else { return }
            Task { @MainActor in
                self.isLoading = false
                self.isRefreshing = false
                if let err = err {
                    self.error = err
                    return
                }

                if plans.isEmpty {
                    self.allFeatures = []
                    self.availableProviderTypes = []
                    return
                }

                var parsed: [ProviderFeatureModel] = []
                var identities: [String: Int] = [:]
                var typesSet = Set<String>()
                var orderedTypes: [String] = []

                for plan in plans {
                    let pID = plan.planID
                    let pStatus = plan.status
                    let pType = plan.providerType
                    let planNameDict = plan.name as? [String: Any] ?? [:]
                    let pNameAr = planNameDict["ar"] as? String ?? ""
                    let pNameEn = planNameDict["en"] as? String ?? ""

                    for doc in plan.featureDocuments {
                        guard let fKey = doc["featureKey"] as? String, !fKey.isEmpty else { continue }

                        var tAr = ""
                        var tEn = ""
                        if let tDict = doc["title"] as? [String: Any] {
                            tAr = tDict["ar"] as? String ?? ""
                            tEn = tDict["en"] as? String ?? ""
                        } else if let tStr = doc["title"] as? String {
                            tAr = tStr
                            tEn = tStr
                        }

                        var dAr = ""
                        var dEn = ""
                        if let dDict = (doc["description"] as? [String: Any]) ?? (doc["desc"] as? [String: Any]) {
                            dAr = dDict["ar"] as? String ?? ""
                            dEn = dDict["en"] as? String ?? ""
                        } else if let dStr = (doc["description"] as? String) ?? (doc["desc"] as? String) {
                            dAr = dStr
                            dEn = dStr
                        }

                        let fType = (doc["providerType"] as? String)?.isEmpty == false ? (doc["providerType"] as! String) : pType
                        let isEnabled = (doc["enabled"] as? NSNumber)?.boolValue ?? (doc["enabled"] as? Bool ?? true)

                        var limitStr = ""
                        if let lStr = doc["limitValue"] as? String, !lStr.isEmpty {
                            limitStr = lStr
                        } else if let lNum = doc["limitValue"] as? NSNumber {
                            limitStr = lNum.stringValue
                        } else if let lNum = doc["limit"] as? NSNumber {
                            limitStr = lNum.stringValue
                        } else if let lStr = doc["limit"] as? String {
                            limitStr = lStr
                        }

                        let documentID = doc["featureId"] as? String ?? doc["id"] as? String ?? ""
                        let identity = [pID, fKey, fType, documentID].map { "\($0.utf8.count):\($0)" }.joined()
                        let occurrence = identities[identity, default: 0]
                        identities[identity] = occurrence + 1
                        let modelID = identity + "#" + String(occurrence)
                        let item = ProviderFeatureModel(
                            id: modelID,
                            featureKey: fKey,
                            titleAr: tAr,
                            titleEn: tEn,
                            descriptionAr: dAr,
                            descriptionEn: dEn,
                            planID: pID,
                            planNameAr: pNameAr,
                            planNameEn: pNameEn,
                            providerType: fType,
                            planStatus: pStatus,
                            enabled: isEnabled,
                            limitValue: limitStr
                        )
                        parsed.append(item)

                        if !fType.isEmpty && !typesSet.contains(fType) {
                            typesSet.insert(fType)
                            orderedTypes.append(fType)
                        }
                    }
                }

                self.allFeatures = parsed
                self.availableProviderTypes = orderedTypes
            }
        }
    }

    func copyFeatureKey(_ key: String) {
        UIPasteboard.general.string = key
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .easeInOut(duration: 0.16)) {
            copiedKeyToast = key
        }
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if self.copiedKeyToast == key {
                withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .easeOut(duration: 0.16)) {
                    self.copiedKeyToast = nil
                }
            }
        }
    }
}

// MARK: - AdminProviderFeaturesView (NextGen V10 Sovereign Interface)

public struct AdminProviderFeaturesView: View {
    public let isRegular: Bool
    @StateObject private var viewModel = ProviderFeaturesViewModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(isRegular: Bool) {
        self.isRegular = isRegular
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 12) {
                    catalogOverview
                    searchAndControlHorizon
                    sectorCarouselBar

                    if viewModel.error != nil && !viewModel.allFeatures.isEmpty {
                        Label(Language.get("ProviderFile_LastLoaded", alter: "تعذر التحديث. تُعرض آخر بيانات محمّلة."), systemImage: "exclamationmark.circle")
                            .font(AdminType.footnote)
                            .foregroundStyle(AdminSurface.primaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    mainCatalogContent(viewModel.filteredFeatures)
                        .padding(.bottom, 40)
                }
                .padding(.horizontal, AdminSpacing.screenMargin)
                .padding(.top, 10)
            }
            .refreshable {
                viewModel.fetch(isPullToRefresh: true)
            }

            // Floating Copy Toast Notification
            if let copiedKey = viewModel.copiedKeyToast {
                copyToastView(key: copiedKey)
                    .transition(reduceMotion ? .identity : .opacity)
                    .padding(.bottom, 20)
            }
        }
        .onAppear {
            if viewModel.allFeatures.isEmpty {
                viewModel.fetch()
            }
        }
        .sheet(item: $viewModel.selectedFeatureForDetail) { feature in
            AdminFeatureInspectorSheet(feature: feature, records: viewModel.allFeatures) {
                viewModel.copyFeatureKey(feature.featureKey)
            }
            .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        }
    }

    private var catalogOverview: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Language.get("Providers_Features_HeroTitle", alter: "دليل الصلاحيات والميزات"))
                .font(AdminType.title2)
                .foregroundStyle(AdminSurface.primaryText)
                .accessibilityAddTraits(.isHeader)
            if viewModel.isLoading && viewModel.allFeatures.isEmpty {
                ProgressView()
            } else if !viewModel.allFeatures.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6),
                                         count: dynamicTypeSize.isAccessibilitySize ? 1 : (isRegular ? 4 : 2)), spacing: 6) {
                    catalogMetrics
                }
                Text(String(viewModel.sectorsCount) + " " + Language.get("types_count_word", alter: "القطاعات"))
                    .font(AdminType.caption)
                    .foregroundStyle(AdminCommandInk.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var catalogMetrics: some View {
        telemetryPill(title: Language.get("total_features_word", alter: "الإجمالي"), value: viewModel.totalCount, selected: viewModel.activeFilter == .all && viewModel.selectedProviderType == nil) {
            viewModel.activeFilter = .all
            viewModel.selectedProviderType = nil
        }
        telemetryPill(title: Language.get("active_features_word", alter: "المفعلة"), value: viewModel.activeCount, selected: viewModel.activeFilter == .activeOnly) {
            viewModel.activeFilter = viewModel.activeFilter == .activeOnly ? .all : .activeOnly
        }
        telemetryPill(title: FeatureFilterOption.inactiveOnly.localizedTitle,
                      value: viewModel.totalCount - viewModel.activeCount,
                      selected: viewModel.activeFilter == .inactiveOnly) {
            viewModel.activeFilter = viewModel.activeFilter == .inactiveOnly ? .all : .inactiveOnly
        }
        telemetryPill(title: Language.get("limits_count_word", alter: "القيود"), value: viewModel.limitsCount, selected: viewModel.activeFilter == .limitsOnly) {
            viewModel.activeFilter = viewModel.activeFilter == .limitsOnly ? .all : .limitsOnly
        }
    }

    private func telemetryPill(title: String, value: Int, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                Text(String(value)).font(AdminType.headline).monospacedDigit()
                Text(title).font(AdminType.captionBold).fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(selected ? AdminSurface.primary : AdminSurface.primaryText)
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(alignment: .bottom) {
                if selected { Capsule().fill(AdminSurface.primary).frame(height: 2).padding(.horizontal, 10) }
            }
        }
        .buttonStyle(ProviderPressStyle())
        .accessibilityLabel(title)
        .accessibilityValue(String(value))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var searchAndControlHorizon: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").accessibilityHidden(true)
                TextField(Language.get("Providers_Features_Search_Placeholder", alter: "بحث في الميزات"),
                          text: $viewModel.searchQuery)
                    .font(AdminType.callout)
                    .foregroundStyle(AdminSurface.primaryText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !viewModel.searchQuery.isEmpty {
                    Button { viewModel.searchQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(Language.get("Clear", alter: "مسح"))
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, 4)
            .frame(minHeight: 46)
            .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 13))
            Button { viewModel.fetch() } label: {
                ZStack {
                    if viewModel.isLoading || viewModel.isRefreshing {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(ProviderPressStyle())
            .disabled(viewModel.isLoading || viewModel.isRefreshing)
            .accessibilityLabel(Language.get("Refresh", alter: "تحديث"))
        }
        .foregroundStyle(AdminCommandInk.secondary)
    }

    private var sectorCarouselBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                // "All" Sector Chip
                let isAllSelected = viewModel.selectedProviderType == nil
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                        viewModel.selectedProviderType = nil
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "square.grid.2x2.fill")
                            .font(.system(size: 11, weight: isAllSelected ? .bold : .medium))
                        Text(Language.get("All", alter: "الكل"))
                            .font(PPBrandFont.bold(size: 12.5, relativeTo: .caption))
                        Text("(\(viewModel.totalCount))")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(isAllSelected ? Color.white : AdminSurface.primaryText)
                    .padding(.horizontal, 13)
                    .frame(minHeight: 44)
                    .background(
                        isAllSelected
                            ? AdminSurface.primary
                            : AdminSurface.control,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(isAllSelected ? Color.clear : Color(uiColor: .ppSurfaceBorder).opacity(0.35), lineWidth: 0.75)
                    )
                }
                .buttonStyle(ProviderPressStyle())
                .accessibilityAddTraits(isAllSelected ? .isSelected : [])

                // Individual Sector Chips
                ForEach(viewModel.availableProviderTypes, id: \.self) { type in
                    let isSelected = viewModel.selectedProviderType == type
                    let count = viewModel.countForType(type)
                    let sector = ProviderFeatureModel(
                        id: "", featureKey: "", titleAr: "", titleEn: "", descriptionAr: "", descriptionEn: "",
                        planID: "", planNameAr: "", planNameEn: "", providerType: type, planStatus: "", enabled: true, limitValue: ""
                    )

                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                            viewModel.selectedProviderType = isSelected ? nil : type
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: sector.sectorIcon)
                                .font(.system(size: 11, weight: isSelected ? .bold : .medium))
                            Text(sector.localizedProviderType)
                                .font(PPBrandFont.bold(size: 12.5, relativeTo: .caption))
                            Text("(\(count))")
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                        }
                        .foregroundStyle(isSelected ? Color.white : AdminSurface.primaryText)
                        .padding(.horizontal, 13)
                        .frame(minHeight: 44)
                        .background(
                            isSelected
                                ? AdminSurface.primary
                                : AdminSurface.control,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(isSelected ? Color.clear : Color(uiColor: .ppSurfaceBorder).opacity(0.35), lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(ProviderPressStyle())
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }

    // MARK: - 4. Main Catalog Content
    @ViewBuilder
    private func mainCatalogContent(_ results: [ProviderFeatureModel]) -> some View {
        if viewModel.isLoading && viewModel.allFeatures.isEmpty {
            skeletonLoadingStack.accessibilityHidden(true)
        } else if let error = viewModel.error, viewModel.allFeatures.isEmpty {
            errorStateView(error: error)
        } else if results.isEmpty {
            emptyStateView
        } else {
            Text(String(format: Language.get("Providers_Visible_Format", alter: "%lld معروض"), Int64(results.count)))
                .font(AdminType.caption)
                .foregroundStyle(AdminCommandInk.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if isRegular {
                // iPad Aerospace 2-Column Responsive Bento Grid
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                    ForEach(results) { feature in
                        AdminFeatureCardView(
                            feature: feature,
                            onCopyKey: {
                                viewModel.copyFeatureKey(feature.featureKey)
                            },
                            onInspect: {
                                viewModel.selectedFeatureForDetail = feature
                            }
                        )
                    }
                }
            } else {
                // iPhone High-Velocity Fluid Vertical Stack
                LazyVStack(spacing: 11) {
                    ForEach(results) { feature in
                        AdminFeatureCardView(
                            feature: feature,
                            onCopyKey: {
                                viewModel.copyFeatureKey(feature.featureKey)
                            },
                            onInspect: {
                                viewModel.selectedFeatureForDetail = feature
                            }
                        )
                    }
                }
            }
        }
    }

    // MARK: - Skeleton Loading Stack
    private var skeletonLoadingStack: some View {
        VStack(spacing: 12) {
            ForEach(0..<6, id: \.self) { _ in
                AdminFeatureSkeletonCard()
            }
        }
    }

    // MARK: - Error State View
    private func errorStateView(error: Error) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 38))
                .foregroundStyle(Color.orange)

            Text(Language.get("Providers_Features_LoadFailed", alter: "تعذر تحميل دليل الميزات"))
                .font(PPBrandFont.bold(size: 17, relativeTo: .headline))
                .foregroundStyle(AdminSurface.primaryText)

            Text(error.localizedDescription)
                .font(PPBrandFont.regular(size: 13, relativeTo: .body))
                .foregroundStyle(AdminCommandInk.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            Button {
                viewModel.fetch()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.clockwise")
                    Text(Language.get("Retry", alter: "إعادة المحاولة"))
                }
                .font(PPBrandFont.bold(size: 14, relativeTo: .subheadline))
                .foregroundStyle(.white)
                .padding(.horizontal, 22)
                .padding(.vertical, 10)
                .background(AdminSurface.primary, in: Capsule())
            }
            .buttonStyle(ProviderPressStyle())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 50)
    }

    // MARK: - Empty State View
    private var emptyStateView: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(AdminSurface.control)
                    .frame(width: 68, height: 68)
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(AdminCommandInk.secondary)
            }

            Text(Language.get("Providers_Features_Empty", alter: "لا توجد ميزات مطابقة"))
                .font(PPBrandFont.bold(size: 17, relativeTo: .headline))
                .foregroundStyle(AdminSurface.primaryText)

            Text(Language.get("Providers_Features_Empty_Subtitle", alter: "جرّب تغيير كلمات البحث أو إلغاء تحديد فلتر القطاع."))
                .font(PPBrandFont.regular(size: 13, relativeTo: .subheadline))
                .foregroundStyle(AdminCommandInk.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 30)

            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                    viewModel.searchQuery = ""
                    viewModel.selectedProviderType = nil
                    viewModel.activeFilter = .all
                }
            } label: {
                Text(Language.get("Reset_Filters", alter: "إعادة ضبط البحث والتصفية"))
                    .font(PPBrandFont.bold(size: 13.5, relativeTo: .subheadline))
                    .foregroundStyle(AdminSurface.primary)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
                    .background(AdminSurface.primary.opacity(0.10), in: Capsule())
            }
            .buttonStyle(ProviderPressStyle())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }

    // MARK: - Floating Copy Toast
    private func copyToastView(key: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Color(uiColor: .ppSuccess))

            Text(Language.get("Copied_To_Clipboard", alter: "تم نسخ المفتاح:"))
                .font(PPBrandFont.medium(size: 12.5, relativeTo: .caption))
                .foregroundStyle(.white)

            Text(key)
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.black.opacity(0.88))
                .shadow(color: Color.black.opacity(0.25), radius: 12, x: 0, y: 4)
        )
    }
}

// MARK: - Flagship Feature Card View (NextGen V10)

private struct AdminFeatureCardView: View {
    let feature: ProviderFeatureModel
    let onCopyKey: () -> Void
    let onInspect: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: onInspect) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: feature.sectorIcon)
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(AdminSurface.primaryText)
                            .frame(width: 38, height: 38)
                            .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 11))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(feature.localizedTitle).font(AdminType.headline).foregroundStyle(AdminSurface.primaryText)
                            Text(feature.localizedProviderType + " · " + feature.localizedPlanName)
                                .font(AdminType.caption).foregroundStyle(AdminCommandInk.secondary)
                        }.fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.forward")
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(AdminCommandInk.secondary)
                            .accessibilityHidden(true)
                    }
                    if !feature.localizedDescription.isEmpty {
                        Text(feature.localizedDescription).font(AdminType.footnote).foregroundStyle(AdminCommandInk.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { statusLabel; Spacer(minLength: 0); quotaLabel }
                        VStack(alignment: .leading, spacing: 5) { statusLabel; quotaLabel }
                    }
                }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }.buttonStyle(ProviderPressStyle())
            HStack(spacing: 8) {
                Text(feature.featureKey)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(AdminCommandInk.secondary)
                    .environment(\.layoutDirection, .leftToRight)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(action: onCopyKey) {
                    Image(systemName: "doc.on.doc")
                        .foregroundStyle(AdminSurface.primary)
                        .frame(width: 44, height: 44)
                }.buttonStyle(.plain)
                    .accessibilityLabel(Text(Language.get("Copy", alter: "نسخ") + " " + feature.featureKey))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(AdminSurface.hairline, lineWidth: 0.75))
    }

    private var statusLabel: some View {
        Label(feature.enabled ? Language.get("Providers_Status_Active", alter: "نشط") : Language.get("Providers_Status_Inactive", alter: "معطل"),
              systemImage: feature.enabled ? "checkmark.circle.fill" : "pause.circle")
            .font(AdminType.captionBold)
            .foregroundStyle(feature.enabled ? AdminSurface.emerald : AdminCommandInk.secondary)
    }

    private var quotaLabel: some View {
        Label(feature.isUnlimited ? Language.get("unlimited_limit", alter: "غير محدود") : feature.limitValue + " " + Language.get("limit_units", alter: "عنصر"),
              systemImage: feature.isUnlimited ? "infinity" : "gauge.with.needle")
            .font(AdminType.caption).foregroundStyle(AdminCommandInk.secondary)
    }
}

// MARK: - Sovereign Feature Inspector Sheet (NextGen V10)

private struct AdminFeatureInspectorSheet: View {
    let feature: ProviderFeatureModel
    let records: [ProviderFeatureModel]
    let onCopyKey: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    private func planState(for feature: ProviderFeatureModel) -> String {
        switch feature.planStatus.lowercased() {
        case "active": return Language.get("Providers_Status_Active", alter: "نشط")
        case "inactive", "disabled": return Language.get("Providers_Status_Inactive", alter: "معطل")
        case "paused": return Language.get("PartnerSub_Status_paused", alter: "متوقف مؤقتًا")
        case "expired": return Language.get("PartnerSub_Status_expired", alter: "منتهي الصلاحية")
        default: return feature.planStatus.isEmpty ? "—" : feature.planStatus
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            AdminSovereignNavigationBar(title: Language.get("Providers_Features_Detail_Title", alter: "تفاصيل الصلاحية والميزة"), isModal: true, onBack: { dismiss() }) { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: feature.sectorIcon)
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(AdminSurface.primaryText)
                            .frame(width: 52, height: 52)
                            .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 15))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(feature.localizedTitle).font(AdminType.title2).foregroundStyle(AdminSurface.primaryText)
                            Label(feature.enabled ? Language.get("Providers_Status_Active", alter: "نشط") : Language.get("Providers_Status_Inactive", alter: "معطل"),
                                  systemImage: feature.enabled ? "checkmark.circle.fill" : "pause.circle")
                                .font(AdminType.captionBold).foregroundStyle(AdminSurface.primaryText)
                            if !feature.localizedDescription.isEmpty {
                                Text(feature.localizedDescription).font(AdminType.body).foregroundStyle(AdminCommandInk.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18))
                    VStack(alignment: .leading, spacing: 10) {
                        Text(Language.get("Providers_Specifications", alter: "المواصفات والحدود التشغيلية"))
                            .font(AdminType.headline).foregroundStyle(AdminSurface.primaryText)
                        specRow(title: Language.get("Providers_Plan_Title", alter: "الخطة المربوطة"), value: feature.localizedPlanName, icon: "rectangle.stack")
                        Divider()
                        specRow(title: Language.get("Providers_Type_Title", alter: "قطاع المزود"), value: feature.localizedProviderType, icon: feature.sectorIcon)
                        Divider()
                        specRow(title: Language.get("Providers_Limit_Title", alter: "سقف الاستخدام والقيود"), value: feature.isUnlimited ? Language.get("unlimited_limit", alter: "غير محدود") : feature.limitValue, icon: "gauge.with.needle")
                        Divider()
                        specRow(title: Language.get("Providers_Plan_Status", alter: "حالة الخطة"), value: planState(for: feature), icon: "checkmark.shield")
                    }.padding(16).background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18))
                    planComparison
                    VStack(alignment: .leading, spacing: 10) {
                        Text(Language.get("Providers_FeatureKey_Title", alter: "المفتاح البرمجي للصلاحية"))
                            .font(AdminType.captionBold).foregroundStyle(AdminCommandInk.secondary)
                        Text(feature.featureKey)
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(AdminSurface.primaryText)
                            .environment(\.layoutDirection, .leftToRight)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                        Button {
                            onCopyKey()
                            copied = true
                        } label: {
                            Label(copied ? Language.get("Copied", alter: "تم النسخ") : Language.get("Providers_Copy_Key", alter: "نسخ المفتاح البرمجي"), systemImage: copied ? "checkmark" : "doc.on.doc")
                                .font(AdminType.calloutBold).foregroundStyle(.white)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .padding(.horizontal, 8)
                                .background(AdminSurface.primary, in: RoundedRectangle(cornerRadius: 13))
                        }.buttonStyle(ProviderPressStyle())

                    }.padding(16).background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18))
                }.padding(16).frame(maxWidth: 640).frame(maxWidth: .infinity)
            }.background(AdminSurface.background)
        }
        .background(AdminSurface.background)
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
    }

    // Only compare actual feature records. Missing plan data cannot establish a denial.
    @ViewBuilder private var planComparison: some View {
        let matches = records.filter { $0.featureKey == feature.featureKey && $0.planID != feature.planID }
            .sorted { $0.localizedPlanName.localizedStandardCompare($1.localizedPlanName) == .orderedAscending }
        if !matches.isEmpty {
            LazyVStack(alignment: .leading, spacing: 12) {
                Text(Language.get("ProviderFile_OtherPlans", alter: "الميزة في الباقات الأخرى"))
                    .font(AdminType.headline).accessibilityAddTraits(.isHeader)
                ForEach(matches) { entry in
                    Divider()
                    VStack(alignment: .leading, spacing: 5) {
                        Text(entry.localizedPlanName).font(AdminType.calloutBold)
                        Text(entry.localizedProviderType + " · " + planState(for: entry))
                            .font(AdminType.caption).foregroundStyle(AdminCommandInk.secondary)
                        let state = entry.enabled ? Language.get("Providers_Status_Active", alter: "نشط") : Language.get("Providers_Status_Inactive", alter: "معطل")
                        let limit = entry.isUnlimited ? Language.get("unlimited_limit", alter: "غير محدود") : entry.limitValue
                        Label(entry.enabled ? state + " · " + limit : state,
                              systemImage: entry.enabled ? "checkmark.circle" : "pause.circle")
                            .font(AdminType.captionBold)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                }
            }
            .foregroundStyle(AdminSurface.primaryText)
            .padding(16)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private func specRow(title: String, value: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(AdminSurface.primary).frame(width: 26).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(AdminType.caption).foregroundStyle(AdminCommandInk.secondary)
                Text(value).font(AdminType.headline).foregroundStyle(AdminSurface.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }.padding(.vertical, 3)
    }
}

// MARK: - Skeleton Shimmer Card

private struct AdminFeatureSkeletonCard: View {
    @State private var phase: CGFloat = 0

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(AdminSurface.control)
                .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 6) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(AdminSurface.control)
                    .frame(width: 140, height: 14)

                RoundedRectangle(cornerRadius: 4)
                    .fill(AdminSurface.control)
                    .frame(width: 90, height: 10)
            }

            Spacer()

            RoundedRectangle(cornerRadius: 8)
                .fill(AdminSurface.control)
                .frame(width: 50, height: 20)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AdminSurface.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.3), lineWidth: 0.75)
        )
        .opacity(0.65)
    }
}

// Only submitted work belongs to a reviewer. Corrections return to the
// partner until a fresh submission arrives. Managed organizations have
// their own verified decision path.
@MainActor
private enum PartnerReviewAccess {
    static func canReadFile(_ uid: String) -> Bool {
        guard !uid.isEmpty, uid == Auth.auth().currentUser?.uid,
              let staff = PPStaffAuth.shared().cachedCurrentStaff else { return false }
        return staff.uid == uid && staff.isActive() && staff.hasGlobalScope() &&
            (staff.hasPermission("providers.view") || staff.hasPermission("providers.manage"))
    }

    static func permits(_ uid: String) -> Bool {
        guard !uid.isEmpty, uid == Auth.auth().currentUser?.uid,
              let staff = PPStaffAuth.shared().cachedCurrentStaff else { return false }
        return staff.uid == uid && staff.isActive() && staff.hasGlobalScope() && staff.hasPermission("providers.manage")
    }

    static func eligible(_ application: PPProviderApplication) -> Bool {
        !application.userId.isEmpty && application.userId != Auth.auth().currentUser?.uid &&
            application.providerType != "organization" &&
            ["pending", "submitted", "under_review", "resubmitted"].contains(application.status.lowercased())
    }

    static func evidenceReady(_ application: PPProviderApplication) -> Bool {
        let form = application.form
        let count = ["commercialRegistrationDocumentURL", "licenseDocumentURL"].filter {
            !(form[$0] as? String ?? "").isEmpty
        }.count + ((form["documentRefs"] as? [String])?.count ?? 0)
        guard application.documents.count == count else { return false }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        // The verification sheet emits whole seconds. Server snapshots may include milliseconds.
        let wholeSeconds = ISO8601DateFormatter()
        let now = Date()
        return application.documents.values.allSatisfy { value in
            guard let record = value as? [String: Any], record["status"] as? String == "verified",
                  record["verificationStamp"] is [String: Any] else { return false }
            guard let expiry = record["expiryDate"] as? String else { return true }
            guard let end = formatter.date(from: expiry) ?? wholeSeconds.date(from: expiry) else { return false }
            return end > now
        }
    }

    static func canReview(_ application: PPProviderApplication) -> Bool {
        eligible(application) && permits(Auth.auth().currentUser?.uid ?? "")
    }
}

// MARK: - Applications View Model

@MainActor
final class ProviderApplicationsViewModel: ObservableObject {
    @Published var applications: [PPProviderApplication] = []
    @Published var searchText: String = ""
    @Published var selectedFilter: AppFilter = .all
    @Published var isLoading: Bool = false
    @Published var isRefreshing: Bool = false
    @Published var error: Error?
    @Published var selectedDetailApp: PPProviderApplication?
    @Published var reviewTargetApp: PPProviderApplication?
    private var pendingDeepLinkApplicationID: String?
    private var openedApplicationID: String?
    private var listenerRegistration: ListenerRegistration?
    private var listenerID = UUID()
    private var readID = UUID()
    
    enum AppFilter: String, CaseIterable {
        case all = "all"
        case pending = "pending"
        case changesRequested = "changes_requested"
        case resubmitted = "resubmitted"
        case approved = "approved"
        case rejected = "rejected"
        
        var localizedTitle: String {
            switch self {
            case .all: return Language.get("All", alter: "الكل")
            case .pending: return Language.get("Providers_Pending", alter: "قيد المراجعة")
            case .changesRequested: return Language.get("Providers_ChangesRequested", alter: "تعديلات مطلوبة")
            case .resubmitted: return Language.get("Providers_Resubmitted", alter: "معاد تقديمه")
            case .approved: return Language.get("Providers_Approved", alter: "مقبول ومفعّل")
            case .rejected: return Language.get("Providers_Rejected", alter: "مرفوض")
            }
        }
        
        var icon: String {
            switch self {
            case .all: return "square.grid.2x2.fill"
            case .pending: return "clock.fill"
            case .changesRequested: return "exclamationmark.bubble.fill"
            case .resubmitted: return "arrow.counterclockwise.circle.fill"
            case .approved: return "checkmark.seal.fill"
            case .rejected: return "xmark.octagon.fill"
            }
        }
    }
    
    enum ProviderTypeFilter: String, CaseIterable {
        case all = "all"
        case store = "store"
        case clinic = "clinic"
        case delivery = "delivery"
        case service = "service"
        case organization = "organization"
        
        var localizedTitle: String {
            switch self {
            case .all: return Language.get("Providers_Filter_AllTypes", alter: "كافة الأنشطة")
            case .store: return Language.get("Providers_Filter_Store", alter: "متاجر ومستلزمات")
            case .clinic: return Language.get("Providers_Filter_Clinic", alter: "عيادات وبيطرة")
            case .delivery: return Language.get("Providers_Filter_Delivery", alter: "شركات التوصيل")
            case .service: return Language.get("Providers_Filter_Service", alter: "خدمات ورعاية")
            case .organization: return ProviderTheme.localizedType(rawValue).text
            }
        }
        
        var icon: String {
            switch self {
            case .all: return "square.grid.2x2"
            case .store: return "cart.fill"
            case .clinic: return "cross.case.fill"
            case .delivery: return "shippingbox.fill"
            case .service: return "pawprint.fill"
            case .organization: return "building.2"
            }
        }
    }
    
    enum RiskProfileFilter: String, CaseIterable {
        case all = "all"
        case highRisk = "high_risk"
        case expiringDocs = "expiring_docs"
        case unassigned = "unassigned"
        
        var localizedTitle: String {
            switch self {
            case .all: return Language.get("Providers_Risk_All", alter: "كافة الملفات")
            case .highRisk: return Language.get("Providers_Risk_High", alter: "ملفات حرجة / متكررة")
            case .expiringDocs: return Language.get("Providers_Risk_ExpiringDocs", alter: "مستندات قاربت الانتهاء")
            case .unassigned: return Language.get("Providers_Risk_Unassigned", alter: "بانتظار مراجع")
            }
        }
        
        var icon: String {
            switch self {
            case .all: return "shield"
            case .highRisk: return "exclamationmark.triangle.fill"
            case .expiringDocs: return "calendar.badge.exclamationmark"
            case .unassigned: return "person.badge.shield.checkmark.fill"
            }
        }
    }
    
    @Published var selectedTypeFilter: ProviderTypeFilter = .all
    @Published var selectedRiskFilter: RiskProfileFilter = .all
    
    // Batch Mode State
    @Published var isBatchMode: Bool = false
    @Published var selectedBatchIds: Set<String> = []
    @Published var isExecutingBatch: Bool = false
    @Published var batchSuccessMessage: String?
    
    // MARK: - Robust Merchant Display Name Resolver (Never Blank)
    static func resolveDisplayName(for application: PPProviderApplication) -> String {
        let form = application.form
        if application.providerType == "organization" {
            let name = ["businessName", "companyName", "name"].compactMap {
                (form[$0] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            }.first(where: { !$0.isEmpty }) ?? ""
            return name.isEmpty ? ProviderTheme.localizedType("organization").text : name
        }
        let candidates: [Any?] = [
            form["businessName"],
            form["fullName"],
            form["companyName"],
            form["legalName"],
            form["storeName"],
            form["name"],
            application.userSummary["displayName"],
            application.userSummary["name"],
            form["phone"],
            application.userId,
            application.applicationID
        ]

        for candidate in candidates {
            if let str = candidate as? String {
                let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed
                }
            }
        }
        return Language.get("Providers_Applications_UnknownApplicant", alter: "طلب مزود خدمة")
    }

    var filteredApps: [PPProviderApplication] {
        let searched = searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? applications : applications.filter { app in
            let q = searchText.lowercased()
            let name = Self.resolveDisplayName(for: app)
            let email = (app.form["email"] as? String) ?? (app.userSummary["email"] as? String) ?? ""
            let phone = (app.form["phone"] as? String) ?? (app.userSummary["phone"] as? String) ?? ""
            let city = (app.form["city"] as? String) ?? ""
            let appId = app.applicationID
            let userId = app.userId
            
            return name.localizedCaseInsensitiveContains(q)
                || email.localizedCaseInsensitiveContains(q)
                || phone.localizedCaseInsensitiveContains(q)
                || city.localizedCaseInsensitiveContains(q)
                || appId.localizedCaseInsensitiveContains(q)
                || userId.localizedCaseInsensitiveContains(q)
        }
        
        var result = searched
        
        // 1. Status Filter
        switch selectedFilter {
        case .all:
            break
        case .pending:
            result = result.filter {
                let s = $0.status.lowercased()
                return s == "pending" || s == "under_review" || s == "submitted" || s.isEmpty
            }
        case .changesRequested:
            result = result.filter { $0.status.lowercased() == "changes_requested" }
        case .resubmitted:
            result = result.filter { $0.status.lowercased() == "resubmitted" }
        case .approved:
            result = result.filter { $0.status.lowercased() == "approved" }
        case .rejected:
            result = result.filter { $0.status.lowercased() == "rejected" }
        }
        
        // 2. Provider Type Filter
        switch selectedTypeFilter {
        case .all:
            break
        case .store:
            result = result.filter {
                let t = $0.providerType.lowercased()
                return t == "store" || t == "marketplace" || t == "products" || t == "accessories"
            }
        case .clinic:
            result = result.filter {
                let t = $0.providerType.lowercased()
                return t == "clinic" || t == "vet"
            }
        case .delivery:
            result = result.filter {
                let t = $0.providerType.lowercased()
                return t == "delivery" || t == "delivery_company"
            }
        case .organization:
            result = result.filter { $0.providerType == "organization" }
        case .service:
            result = result.filter {
                let t = $0.providerType.lowercased()
                return t == "service" || t == "boarding" || t == "hotel"
            }
        }
        
        // 3. Risk / Attention Filter
        switch selectedRiskFilter {
        case .all:
            break
        case .highRisk:
            result = result.filter { app in
                if app.resubmissionCount >= 2 { return true }
                let cr = (app.form["commercialRegistrationNumber"] as? String) ?? (app.form["crNumber"] as? String) ?? ""
                if cr.isEmpty && (app.providerType == "store" || app.providerType == "marketplace" || app.providerType == "vet") {
                    return true
                }
                return false
            }
        case .expiringDocs:
            result = result.filter { app in
                let now = Date().timeIntervalSince1970
                let docs = app.documents
                for (_, value) in docs {
                    if let docDict = value as? [String: Any], let exp = docDict["expiresAt"] {
                        var expTime: TimeInterval = 0
                        if let s = exp as? String, let d = ISO8601DateFormatter().date(from: s) {
                            expTime = d.timeIntervalSince1970
                        } else if let n = exp as? Double {
                            expTime = n
                        }
                        if expTime > 0 && expTime - now < 30 * 86400 {
                            return true
                        }
                    }
                }
                return false
            }
        case .unassigned:
            result = result.filter {
                $0.reviewedBy.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        }
        
        return result
    }
    
    var pendingCount: Int {
        applications.filter {
            let s = $0.status.lowercased()
            return s == "pending" || s == "under_review" || s == "submitted" || s.isEmpty
        }.count
    }
    
    var changesRequestedCount: Int {
        applications.filter { $0.status.lowercased() == "changes_requested" }.count
    }
    
    var resubmittedCount: Int {
        applications.filter { $0.status.lowercased() == "resubmitted" }.count
    }
    
    var approvedCount: Int {
        applications.filter { $0.status.lowercased() == "approved" }.count
    }
    
    var rejectedCount: Int {
        applications.filter { $0.status.lowercased() == "rejected" }.count
    }
    
    func openApplication(_ applicationID: String) {
        let clean = applicationID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 200, !clean.contains("/") else { return }
        // A pop or tab switch must not replay the original deep link.
        guard openedApplicationID != clean else { return }
        selectedFilter = .all
        selectedTypeFilter = .all
        selectedRiskFilter = .all
        searchText = ""
        pendingDeepLinkApplicationID = clean
        selectPendingDeepLinkApplicationIfAvailable()
        if selectedDetailApp == nil && listenerRegistration == nil {
            fetch()
        }
    }

    private func selectPendingDeepLinkApplicationIfAvailable() {
        guard let pending = pendingDeepLinkApplicationID else { return }
        guard let match = applications.first(where: {
            $0.applicationID == pending || $0.profileId == pending
        }) else { return }
        openedApplicationID = pending
        selectedDetailApp = match
        pendingDeepLinkApplicationID = nil
    }

    private func accept(_ apps: [PPProviderApplication]?, error: Error?) {
        isLoading = false
        isRefreshing = false
        self.error = error
        if let error {
            // Never retain the last user's application details after loss of access.
            let failure = error as NSError
            // Firestore permission-denied and unauthenticated are terminal for the cached list.
            if [7, 16].contains(failure.code) { clearApplications() }
            return
        }
        applications = apps ?? []
        selectedBatchIds.formIntersection(applications.map(\.applicationID))
        selectPendingDeepLinkApplicationIfAvailable()
        if let current = selectedDetailApp {
            selectedDetailApp = applications.first { $0.id == current.id }
        }
    }

    private func clearApplications() {
        applications = []
        selectedDetailApp = nil
        reviewTargetApp = nil
        selectedBatchIds.removeAll()
        isBatchMode = false
        openedApplicationID = nil
        pendingDeepLinkApplicationID = nil
    }

    func resetForActorChange() {
        stopListening()
        clearApplications()
        error = nil
        isLoading = false
        isRefreshing = false
    }

    func startListening() {
        guard listenerRegistration == nil, let uid = Auth.auth().currentUser?.uid else { return }
        if applications.isEmpty { isLoading = true }
        let ticket = UUID()
        listenerID = ticket
        listenerRegistration = PPProviderService.shared().listenApplications { [weak self] apps, error in
            DispatchQueue.main.async {
                guard let self, ticket == self.listenerID, uid == Auth.auth().currentUser?.uid else { return }
                self.readID = UUID()
                if error != nil { self.stopListening() }
                self.accept(apps, error: error)
            }
        }
    }

    func stopListening() {
        listenerID = UUID()
        readID = UUID()
        listenerRegistration?.remove()
        listenerRegistration = nil
        isRefreshing = false
    }

    func fetch() {
        guard let uid = Auth.auth().currentUser?.uid else { resetForActorChange(); return }
        if applications.isEmpty { isLoading = true }
        isRefreshing = true
        error = nil
        let ticket = UUID()
        readID = ticket
        PPProviderService.shared().fetchApplications { [weak self] apps, error in
            DispatchQueue.main.async {
                guard let self, self.readID == ticket, uid == Auth.auth().currentUser?.uid else { return }
                self.accept(apps, error: error)
            }
        }
    }

    func submitReview(
        appID: String,
        decision: String,
        notes: String,
        rejectionCode: String?,
        reviewFindings: [[String: Any]]?,
        expectedVersion: NSNumber,
        idempotencyKey: String,
        completion: @escaping @MainActor (Bool, String?) -> Void
    ) {
        guard let uid = Auth.auth().currentUser?.uid, PartnerReviewAccess.permits(uid),
              let current = applications.first(where: { $0.applicationID == appID }),
              current.version == expectedVersion.intValue, PartnerReviewAccess.eligible(current) else {
            completion(false, nil)
            return
        }
        PPProviderService.shared().reviewApplication(
            appID, status: decision, notes: notes, rejectionCode: rejectionCode,
            reviewFindings: reviewFindings, expectedVersion: expectedVersion, idempotencyKey: idempotencyKey
        ) { [weak self] result, error in
            let confirmed = error == nil && result?["ok"] as? Bool == true &&
                result?["applicationId"] as? String == appID && result?["decision"] as? String == decision
            let approvedProfile = result?["providerType"] as? String == "marketplace"
                ? result?["partnerId"] as? String : nil
            DispatchQueue.main.async {
                guard let self, PartnerReviewAccess.permits(uid) else { completion(false, nil); return }
                if confirmed {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                }
                if !confirmed || self.listenerRegistration == nil { self.fetch() }
                completion(confirmed, confirmed ? approvedProfile : nil)
            }
        }
    }

    func toggleBatchMode() {
        isBatchMode.toggle()
        if !isBatchMode {
            selectedBatchIds.removeAll()
        }
    }
    
    func toggleSelect(appId: String) {
        if selectedBatchIds.contains(appId) {
            selectedBatchIds.remove(appId)
        } else {
            selectedBatchIds.insert(appId)
        }
    }
    
    func selectAllFiltered() {
        let ids = filteredApps.map { $0.applicationID }
        selectedBatchIds.formUnion(ids)
    }
    
    func clearSelection() {
        selectedBatchIds.removeAll()
    }
    
    func executeBatchAssignReviewer(reviewerUid: String, completion: @escaping @Sendable (Bool) -> Void) {
        let ids = Array(selectedBatchIds)
        guard !ids.isEmpty else { return }
        isExecutingBatch = true
        PPProviderService.shared().batchAssignReviewer(ids, reviewerUid: reviewerUid) { [weak self] count, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isExecutingBatch = false
                if let error = error {
                    self.error = error
                    completion(false)
                } else {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    self.batchSuccessMessage = String(format: Language.get("Providers_Batch_Success", alter: "تم تنفيذ العملية المجمعة على %d طلبات بنجاح."), count)
                    self.clearSelection()
                    self.isBatchMode = false
                    self.fetch()
                    completion(true)
                }
            }
        }
    }
    
    func executeBatchAddTag(tag: String, completion: @escaping @Sendable (Bool) -> Void) {
        let ids = Array(selectedBatchIds)
        guard !ids.isEmpty else { return }
        isExecutingBatch = true
        PPProviderService.shared().batchAddTag(ids, tag: tag) { [weak self] count, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isExecutingBatch = false
                if let error = error {
                    self.error = error
                    completion(false)
                } else {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    self.batchSuccessMessage = String(format: Language.get("Providers_Batch_Success", alter: "تم تنفيذ العملية المجمعة على %d طلبات بنجاح."), count)
                    self.clearSelection()
                    self.isBatchMode = false
                    self.fetch()
                    completion(true)
                }
            }
        }
    }
}

// MARK: - Reimagined Provider Applications Queue Screen

struct AdminProviderApplicationsView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject var viewModel: ProviderApplicationsViewModel
    var isRegular: Bool = false
    var initialApplicationID: String? = nil
    @State private var spinAngle: Double = 0
    @State private var showAssignReviewerAlert = false
    @State private var reviewerUidInput = ""
    @State private var showAddTagAlert = false
    @State private var tagInput = ""
    
    init(viewModel: ProviderApplicationsViewModel? = nil,
         isRegular: Bool = false,
         initialApplicationID: String? = nil) {
        if let vm = viewModel {
            self.viewModel = vm
        } else {
            self.viewModel = ProviderApplicationsViewModel()
        }
        self.isRegular = isRegular
        self.initialApplicationID = initialApplicationID
    }
    
    public var body: some View {
        ZStack {
            AdminSurface.background.ignoresSafeArea()
            
            if isRegular {
                // MARK: - iPad Aerospace Split Review Workspace
                HStack(alignment: .top, spacing: 0) {
                    // Left Wing: Master Applications Queue (410pt)
                    VStack(spacing: 0) {
                        ScrollView {
                            LazyVStack(spacing: 14) {
                                unifiedReviewCard
                                masterQueueListSection
                            }
                            .padding(.horizontal, 16)
                            .padding(.top, 8)
                            .padding(.bottom, 48)
                        }
                    }
                    .frame(minWidth: 320, idealWidth: 360, maxWidth: 395)
                    .background(AdminSurface.background)
                    .overlay(
                        Rectangle()
                            .fill(Color(uiColor: .ppSurfaceBorder).opacity(0.65))
                            .frame(width: 1),
                        alignment: .trailing
                    )

                    // Right Wing: Live Application Dossier Inspector
                    Group {
                        if let selectedApp = viewModel.selectedDetailApp {
                            AdminProviderApplicationDetailView(
                                application: selectedApp,
                                viewModel: viewModel,
                                isPushMode: false,
                                onBack: {
                                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                                        viewModel.selectedDetailApp = nil
                                    }
                                }
                            )
                            .id(selectedApp.id)
                            .transition(reduceMotion ? .identity : .opacity)
                        } else {
                            emptyInspectorPlaceholder
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(AdminSurface.background)
                }
            } else {
                // MARK: - iPhone High-Velocity Single-Column Stack
                ScrollView {
                    LazyVStack(spacing: 16) {
                        unifiedReviewCard
                        applicationsListSection
                    }
                    .padding(.horizontal, AdminSpacing.screenMargin)
                    .padding(.top, 8)
                    .padding(.bottom, 48)
                }
                .refreshable {
                    await withCheckedContinuation { continuation in
                        viewModel.fetch()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                            continuation.resume()
                        }
                    }
                }
            }
            
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if viewModel.isBatchMode {
                batchFloatingActionBar
                    .transition(reduceMotion ? .identity : .opacity)
            }
        }
        .navigationDestination(isPresented: Binding(
            get: { !isRegular && viewModel.selectedDetailApp != nil },
            set: { if !$0 && !isRegular { viewModel.selectedDetailApp = nil } }
        )) {
            if let app = viewModel.selectedDetailApp {
                AdminProviderApplicationDetailView(application: app, viewModel: viewModel, isPushMode: true,
                                                   onBack: { viewModel.selectedDetailApp = nil })
                    .id(app.id)
                    .toolbar(.hidden, for: .navigationBar)
            }
        }
        .sheet(item: $viewModel.reviewTargetApp) { app in
            ProviderReviewDecisionSheet(application: app, viewModel: viewModel)
                .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        }
        .alert(Language.get("Providers_Batch_AssignReviewer", alter: "تعيين مراجع"), isPresented: $showAssignReviewerAlert) {
            TextField(Language.get("Providers_Batch_EnterReviewerUid", alter: "معرّف المراجع"), text: $reviewerUidInput)
            Button(Language.get("Confirm", alter: "تأكيد")) {
                let uid = reviewerUidInput.trimmingCharacters(in: .whitespacesAndNewlines)
                if !uid.isEmpty {
                    viewModel.executeBatchAssignReviewer(reviewerUid: uid) { _ in }
                    reviewerUidInput = ""
                }
            }
            Button(Language.get("Cancel", alter: "إلغاء"), role: .cancel) {
                reviewerUidInput = ""
            }
        }
        .alert(Language.get("Providers_Batch_AddTag", alter: "إضافة وسم"), isPresented: $showAddTagAlert) {
            TextField(Language.get("Providers_Batch_EnterTag", alter: "الوسم (مثال: عاجل)"), text: $tagInput)
            Button(Language.get("Confirm", alter: "تأكيد")) {
                let tag = tagInput.trimmingCharacters(in: .whitespacesAndNewlines)
                if !tag.isEmpty {
                    viewModel.executeBatchAddTag(tag: tag) { _ in }
                    tagInput = ""
                }
            }
            Button(Language.get("Cancel", alter: "إلغاء"), role: .cancel) {
                tagInput = ""
            }
        }
        .onAppear {
            viewModel.startListening()
            if let initialApplicationID {
                viewModel.openApplication(initialApplicationID)
            } else if isRegular && viewModel.selectedDetailApp == nil {
                if let firstPending = viewModel.filteredApps.first(where: {
                    let s = $0.status.lowercased()
                    return s == "pending" || s == "under_review" || s == "changes_requested" || s == "resubmitted"
                }) ?? viewModel.filteredApps.first {
                    viewModel.selectedDetailApp = firstPending
                }
            }
        }
        .onDisappear {
            viewModel.stopListening()
        }
    }
    
    // MARK: - AION unified review card
    private var unifiedReviewCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(Language.get("Providers_Applications_HeroTitle", alter: "طلبات انضمام المزودين"))
                        .font(AdminType.title2)
                        .foregroundStyle(AdminSurface.primaryText)
                        .accessibilityAddTraits(.isHeader)
                    if !viewModel.applications.isEmpty && viewModel.error == nil {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 6) { totalApplicationsLabel; Text("·").foregroundStyle(AdminCommandInk.secondary); visibleApplicationsLabel }
                            VStack(alignment: .leading, spacing: 2) { totalApplicationsLabel; visibleApplicationsLabel }
                        }
                    }
                }
                Spacer(minLength: 0)
                Button { viewModel.fetch() } label: {
                    ZStack {
                        if viewModel.isRefreshing || viewModel.isLoading {
                            ProgressView().tint(AdminSurface.primary)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(AdminSurface.primary)
                        }
                    }
                    .frame(width: 44, height: 44)
                    .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 13))
                }
                .buttonStyle(ProviderPressStyle())
                .accessibilityLabel(Language.get("Refresh", alter: "تحديث"))
            }

            if viewModel.isLoading && viewModel.applications.isEmpty {
                ProgressView().frame(maxWidth: .infinity, alignment: .center)
            }

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach([ProviderApplicationsViewModel.AppFilter.all, .pending, .approved, .changesRequested, .resubmitted, .rejected], id: \.self) { filter in
                            statusControl(filter).id(filter)
                        }
                    }
                }
                .onAppear { proxy.scrollTo(viewModel.selectedFilter, anchor: .center) }
                .onChange(of: viewModel.selectedFilter) { _, newValue in
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                        proxy.scrollTo(newValue, anchor: .center)
                    }
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { applicationSearchField; batchToggle }
                VStack(alignment: .leading, spacing: 6) { applicationSearchField; batchToggle }
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { providerTypeMenu; riskProfileMenu }
                VStack(alignment: .leading, spacing: 6) { providerTypeMenu; riskProfileMenu }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.55), lineWidth: 0.75))
        .accessibilityIdentifier("admin.providers.unifiedReviewCard")
    }

    private func statusCount(_ filter: ProviderApplicationsViewModel.AppFilter) -> Int {
        switch filter {
        case .all: return viewModel.applications.count
        case .pending: return viewModel.pendingCount
        case .changesRequested: return viewModel.changesRequestedCount
        case .resubmitted: return viewModel.resubmittedCount
        case .approved: return viewModel.approvedCount
        case .rejected: return viewModel.rejectedCount
        }
    }

    private func statusControl(_ filter: ProviderApplicationsViewModel.AppFilter) -> some View {
        let selected = viewModel.selectedFilter == filter
        let unavailable = viewModel.error != nil || (viewModel.isLoading && viewModel.applications.isEmpty)
        let count = unavailable ? "—" : String(statusCount(filter))
        return Button {
            guard !selected else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            viewModel.selectedFilter = filter
        } label: {
            HStack(spacing: 6) {
                Text(filter.localizedTitle).font(AdminType.captionBold)
                Text(count).font(AdminType.caption).monospacedDigit()
            }
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(selected ? AdminSurface.primary : AdminSurface.primaryText)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(selected ? AdminSurface.primary.opacity(0.09) : AdminSurface.control,
                        in: RoundedRectangle(cornerRadius: 12))
            .overlay(alignment: .bottom) {
                if selected { Capsule().fill(AdminSurface.primary).frame(height: 2).padding(.horizontal, 10) }
            }
        }
        .buttonStyle(ProviderPressStyle())
        .accessibilityLabel(filter.localizedTitle)
        .accessibilityValue(count)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("admin.providers.status." + filter.rawValue)
    }

    private var totalApplicationsLabel: some View {
        Text(String(format: Language.get("Providers_TotalApps_Format", alter: "%lld طلب انضمام إجمالي"), Int64(viewModel.applications.count)))
            .font(AdminType.caption2).foregroundStyle(AdminCommandInk.secondary)
    }

    private var visibleApplicationsLabel: some View {
        Text(String(format: Language.get("Providers_Visible_Format", alter: "%lld معروض"), Int64(viewModel.filteredApps.count)))
            .font(AdminType.caption2Bold).foregroundStyle(AdminSurface.primary)
    }

    private var applicationSearchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(AdminCommandInk.secondary)
                .accessibilityHidden(true)
            TextField(Language.get("Providers_Search_Placeholder", alter: "ابحث بالاسم، المتجر، الجوال، المدينة، أو المعرّف..."), text: $viewModel.searchText)
                .font(AdminType.callout)
                .foregroundStyle(AdminSurface.primaryText)
                .frame(minWidth: 100)
            if !viewModel.searchText.isEmpty {
                Button { viewModel.searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(AdminCommandInk.tertiary)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Language.isRTL() ? "مسح البحث" : "Clear search")
            }
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 44)
        .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 12))
    }

    private var batchToggle: some View {
        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { viewModel.toggleBatchMode() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: viewModel.isBatchMode ? "checkmark.circle.fill" : "checklist")
                    .font(.system(size: 14, weight: .semibold))
                Text(viewModel.isBatchMode ? Language.get("Providers_Batch_Done", alter: "إلغاء التحديد") : Language.get("Providers_Batch_Mode", alter: "تحديد"))
                    .font(AdminType.caption2Bold)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(viewModel.isBatchMode ? Color.white : AdminSurface.primary)
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .background(viewModel.isBatchMode ? AdminSurface.primary : AdminSurface.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(ProviderPressStyle())
        .accessibilityAddTraits(viewModel.isBatchMode ? .isSelected : [])
    }

    private var providerTypeMenu: some View {
        Menu {
            ForEach(ProviderApplicationsViewModel.ProviderTypeFilter.allCases, id: \.self) { filter in
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    viewModel.selectedTypeFilter = filter
                } label: {
                    Label(filter.localizedTitle, systemImage: viewModel.selectedTypeFilter == filter ? "checkmark" : filter.icon)
                }
            }
        } label: {
            filterMenuLabel(title: viewModel.selectedTypeFilter.localizedTitle, icon: viewModel.selectedTypeFilter.icon, selected: viewModel.selectedTypeFilter != .all)
        }
        .accessibilityLabel(Language.isRTL() ? "نوع المزود" : "Provider type")
        .accessibilityValue(viewModel.selectedTypeFilter.localizedTitle)
    }

    private var riskProfileMenu: some View {
        Menu {
            ForEach(ProviderApplicationsViewModel.RiskProfileFilter.allCases, id: \.self) { filter in
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    viewModel.selectedRiskFilter = filter
                } label: {
                    Label(filter.localizedTitle, systemImage: viewModel.selectedRiskFilter == filter ? "checkmark" : filter.icon)
                }
            }
        } label: {
            filterMenuLabel(title: viewModel.selectedRiskFilter.localizedTitle, icon: viewModel.selectedRiskFilter.icon, selected: viewModel.selectedRiskFilter != .all)
        }
        .accessibilityLabel(Language.isRTL() ? "مستوى المخاطر" : "Risk profile")
        .accessibilityValue(viewModel.selectedRiskFilter.localizedTitle)
    }

    private func filterMenuLabel(title: String, icon: String, selected: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).accessibilityHidden(true)
            Text(title).font(AdminType.caption2Bold).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).accessibilityHidden(true)
        }
        .foregroundStyle(selected ? AdminSurface.primary : AdminSurface.primaryText)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(selected ? AdminSurface.primary.opacity(0.10) : AdminSurface.control, in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Master Queue List Section (Dedicated iPad Master Pane)
    
    @ViewBuilder
    private var masterQueueListSection: some View {
        if viewModel.isLoading {
            VStack(spacing: 16) {
                ProgressView()
                    .scaleEffect(1.2)
                    .tint(AdminSurface.primary)
                Text(Language.get("Loading", alter: "جاري جلب طلبات المزودين..."))
                    .font(AdminType.caption1)
                    .foregroundStyle(AdminCommandInk.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 220)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        } else if viewModel.filteredApps.isEmpty {
            VStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(AdminSurface.primary.opacity(0.10))
                        .frame(width: 52, height: 52)
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(AdminSurface.primary)
                }
                Text(Language.get("Empty", alter: "لا توجد طلبات مطابقة"))
                    .font(AdminType.headline)
                    .foregroundStyle(AdminSurface.primaryText)
            }
            .frame(maxWidth: .infinity, minHeight: 180)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        } else {
            LazyVStack(spacing: 10) {
                ForEach(viewModel.filteredApps, id: \.applicationID) { app in
                    PPProviderApplicationCard(
                        application: app,
                        isRegular: true,
                        isSelected: viewModel.selectedDetailApp?.id == app.id,
                        isBatchMode: viewModel.isBatchMode,
                        isBatchSelected: viewModel.selectedBatchIds.contains(app.applicationID),
                        onToggleBatchSelect: {
                            viewModel.toggleSelect(appId: app.applicationID)
                        }
                    ) {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                            viewModel.selectedDetailApp = app
                        }
                    } onReviewAction: {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        viewModel.reviewTargetApp = app
                    }
                }
            }
        }
    }

    // MARK: - Empty Inspector Placeholder (iPad Right Pane)

    private var emptyInspectorPlaceholder: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(AdminSurface.primary.opacity(0.08))
                    .frame(width: 80, height: 80)
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(AdminSurface.primary)
            }
            
            VStack(spacing: 6) {
                Text(Language.get("Providers_SelectToInspect", alter: "اختر طلباً من قائمة الانتظار"))
                    .font(PPBrandFont.bold(size: 20, relativeTo: .title3))
                    .foregroundStyle(AdminSurface.primaryText)
                
                Text(Language.get("Providers_SelectToInspect_Sub", alter: "حدد أحد طلبات المزودين لمعاينة الملف التجاري، فحص التراخيص والمستندات، وإصدار القرارات."))
                    .font(AdminType.caption1)
                    .foregroundStyle(AdminCommandInk.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }
            
            if let firstPending = viewModel.filteredApps.first(where: {
                let s = $0.status.lowercased()
                return s == "pending" || s == "under_review" || s == "changes_requested" || s == "resubmitted"
            }) ?? viewModel.filteredApps.first {
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                        viewModel.selectedDetailApp = firstPending
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "hand.tap.fill")
                            .font(.system(size: 13, weight: .bold))
                        Text(Language.get("Providers_InspectFirstPending", alter: "معاينة أول طلب معلق"))
                            .font(AdminType.captionBold)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(AdminSurface.primary, in: Capsule(style: .continuous))
                }
                .buttonStyle(ProviderPressStyle())
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
        .background(AdminSurface.background)
    }

    // MARK: - Applications List Section (iPhone Stack)
    
    @ViewBuilder
    private var applicationsListSection: some View {
        if viewModel.isLoading {
            VStack(spacing: 16) {
                ProgressView()
                    .scaleEffect(1.2)
                    .tint(AdminSurface.primary)
                Text(Language.get("Loading", alter: "جاري جلب طلبات المزودين..."))
                    .font(AdminType.caption1)
                    .foregroundStyle(AdminCommandInk.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 220)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        } else if viewModel.filteredApps.isEmpty {
            VStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(AdminSurface.primary.opacity(0.10))
                        .frame(width: 64, height: 64)
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(AdminSurface.primary)
                }
                
                Text(Language.get("Empty", alter: "لا توجد طلبات مطابقة"))
                    .font(AdminType.headline)
                    .foregroundStyle(AdminSurface.primaryText)
                
                Text(Language.get("Providers_Empty_Subtitle", alter: "جرب تغيير معايير البحث أو تصفية الحالة لعرض الطلبات."))
                    .font(AdminType.caption1)
                    .foregroundStyle(AdminCommandInk.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                
                if !viewModel.searchText.isEmpty || viewModel.selectedFilter != .all {
                    Button {
                        viewModel.searchText = ""
                        viewModel.selectedFilter = .all
                    } label: {
                        Text(Language.get("ResetFilters", alter: "إعادة ضبط الفلاتر"))
                            .font(AdminType.captionBold)
                            .foregroundStyle(AdminSurface.primary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(AdminSurface.primary.opacity(0.10), in: Capsule(style: .continuous))
                    }
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 220)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        } else {
            LazyVStack(spacing: 12) {
                ForEach(viewModel.filteredApps, id: \.applicationID) { app in
                    PPProviderApplicationCard(
                        application: app,
                        isRegular: false,
                        isSelected: false,
                        isBatchMode: viewModel.isBatchMode,
                        isBatchSelected: viewModel.selectedBatchIds.contains(app.applicationID),
                        onToggleBatchSelect: {
                            viewModel.toggleSelect(appId: app.applicationID)
                        }
                    ) {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        viewModel.selectedDetailApp = app
                    } onReviewAction: {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        viewModel.reviewTargetApp = app
                    }
                }
            }
        }
    }
    
    // MARK: - Batch Floating Action Bar
    private var batchFloatingActionBar: some View {
        let controls = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 10))
        return VStack(spacing: 4) {
            HStack {
                Text(String(format: Language.get("Providers_Batch_SelectedCount", alter: "تم تحديد %d طلبات"), viewModel.selectedBatchIds.count))
                    .font(AdminType.captionBold)
                Spacer()
                Button {
                    if viewModel.selectedBatchIds.count == viewModel.filteredApps.count {
                        viewModel.clearSelection()
                    } else {
                        viewModel.selectAllFiltered()
                    }
                } label: {
                    Text(viewModel.selectedBatchIds.count == viewModel.filteredApps.count ? Language.get("Providers_Batch_Clear", alter: "مسح التحديد") : Language.get("Providers_Batch_SelectAll", alter: "تحديد الكل"))
                        .font(AdminType.captionBold)
                        .frame(minHeight: 44)
                }
            }
            controls {
                Button { showAssignReviewerAlert = true } label: {
                    Text(Language.get("Providers_Batch_AssignReviewer", alter: "تعيين مراجع"))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(AdminSurface.primary, in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(.white)
                }
                Button { showAddTagAlert = true } label: {
                    Text(Language.get("Providers_Batch_AddTag", alter: "إضافة وسم"))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .font(AdminType.captionBold)
            .disabled(viewModel.selectedBatchIds.isEmpty || viewModel.isExecutingBatch)
        }
        .tint(AdminSurface.primary)
        .padding(.horizontal, AdminSpacing.screenMargin)
        .padding(.bottom, 8)
        .background(AdminSurface.surface)
        .overlay(alignment: .top) { Divider() }
    }
}

// MARK: - Flagship Provider Application Card

private struct PPProviderApplicationCard: View {
    let application: PPProviderApplication
    var isRegular: Bool = false
    var isSelected: Bool = false
    var isBatchMode: Bool = false
    var isBatchSelected: Bool = false
    var onToggleBatchSelect: (() -> Void)? = nil
    let onTap: () -> Void
    let onReviewAction: () -> Void
    
    var body: some View {
        let statusTone = ProviderTheme.tone(for: application.status)
        let typeInfo = ProviderTheme.localizedType(application.providerType)
        let name = resolvedName
        let dateText = resolvedDateText
        let isPending = PartnerReviewAccess.canReview(application)
        
        VStack(alignment: .leading, spacing: 8) {
            Button {
                if isBatchMode { onToggleBatchSelect?() } else { onTap() }
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: isBatchMode ? (isBatchSelected ? "checkmark.circle.fill" : "circle") : typeInfo.icon)
                        .font(.headline)
                        .foregroundStyle(isBatchSelected ? AdminSurface.primary : AdminSurface.primaryText)
                        .frame(width: 36, height: 36)
                        .background(AdminSurface.control, in: Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(name)
                            .font(PPBrandFont.bold(size: 18, relativeTo: .headline))
                            .foregroundStyle(AdminSurface.primaryText)
                        Text([typeInfo.text, resolvedCity ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(AdminType.footnote)
                        Label(statusTone.text, systemImage: statusTone.symbol)
                            .font(AdminType.captionBold)
                            .foregroundStyle(AdminSurface.primaryText)
                        Text(isOrganization ? dateText : "\u{2068}\(shortenedID)\u{2069} · \(dateText)")
                            .font(AdminType.caption).monospacedDigit()
                        if !isOrganization {
                            if application.resubmissionCount > 1 {
                                Label(String(application.resubmissionCount) + " × " + Language.get("Providers_Resubmitted", alter: "معاد تقديمه"), systemImage: "arrow.counterclockwise")
                                    .font(AdminType.caption)
                            }
                            if !application.reviewedBy.isEmpty {
                                Label(application.reviewedBy, systemImage: "person.crop.circle")
                                    .font(AdminType.caption)
                            }
                            if !application.tags.isEmpty {
                                Text(application.tags.prefix(2).map { "#" + $0 }.joined(separator: "  "))
                                    .font(AdminType.caption)
                            }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(AdminCommandInk.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !isBatchMode {
                        Image(systemName: "chevron.forward")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AdminCommandInk.secondary)
                            .padding(.top, 10)
                            .accessibilityHidden(true)
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(ProviderPressStyle())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits((isBatchMode ? isBatchSelected : isSelected) ? .isSelected : [])
            if isPending && !isOrganization && !isBatchMode {
                Divider()
                Button(action: { onReviewAction() }) {
                    Text(Language.get("Providers_Decide", alter: "اتخاذ القرار"))
                        .font(AdminType.calloutBold)
                        .foregroundStyle(AdminSurface.primary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(ProviderPressStyle())
            }
        }
        .padding(14)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16)
            .strokeBorder((isBatchMode ? isBatchSelected : isSelected) ? AdminSurface.primary : AdminSurface.hairline, lineWidth: 1))
    }

    private var resolvedName: String {
        ProviderApplicationsViewModel.resolveDisplayName(for: application)
    }
    
    private var resolvedCity: String? {
        (application.form["city"] as? String)
    }
    
    private var resolvedDateText: String {
        let date = application.submittedAt ?? application.createdAt ?? application.updatedAt
        guard let date else { return "—" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: Language.currentLanguageCode())
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
    
    private var isOrganization: Bool { application.providerType == "organization" }

    private var shortenedID: String {
        if isOrganization { return ProviderTheme.localizedType("organization").text }
        let id = application.applicationID.isEmpty ? application.userId : application.applicationID
        if id.count > 16 {
            let prefix = id.prefix(6)
            let suffix = id.suffix(6)
            return "\(prefix)...\(suffix)"
        }
        return id
    }
}

// MARK: - Document Inspection Model

public struct PPDocumentInspectionItem: Identifiable, Sendable {
    public var id: String { documentID }
    public let documentID: String
    public let applicationVersion: Int
    public let type: String
    public let localizedTitle: String
    public let fileUrl: String
    public let fileName: String
    public var status: String
    public var reviewFinding: String?
    public var verifiedByUid: String?
    public var verifiedAt: String?
    public var expiryDate: String?
    public var checksum: String?
}

// MARK: - Reimagined Provider Application Detail / Dossier View (Zero Gap & Full iPad Support)

public struct AdminProviderApplicationDetailView: View {
    let application: PPProviderApplication
    @ObservedObject var viewModel: ProviderApplicationsViewModel
    var isPushMode: Bool = true
    var onBack: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var reviewingApplication: PPProviderApplication?
    @State private var copiedField: String? = nil
    @State private var selectedInspectionDoc: PPDocumentInspectionItem? = nil
    @State private var subscriptionWorkspace: [String: Any]? = nil
    @State private var isLoadingSubscription: Bool = false
    @State private var subscriptionError: String? = nil
    @State private var showingFinance = false
    @State private var showingAdvancedSubscriptionDossier: Bool = false
    @State private var organizationTermRefresh = 0
    @State private var subscriptionRequestID = UUID()
    
    init(
        application: PPProviderApplication,
        viewModel: ProviderApplicationsViewModel,
        isPushMode: Bool = true,
        onBack: (() -> Void)? = nil
    ) {
        self.application = application
        self.viewModel = viewModel
        self.isPushMode = isPushMode
        self.onBack = onBack
    }
    
    @State private var fileActor = Auth.auth().currentUser?.uid ?? ""
    @State private var accessRevision = 0
    @State private var copyTicket = UUID()
    @State private var showingBankNumber = false
    @Environment(\.scenePhase) private var scenePhase
    @AccessibilityFocusState private var focusedSection: FileSection?

    private enum FileSection: String, Hashable {
        case identity, organization, documents, plan, registration, contacts, history, references
    }

    private func pf(_ key: String) -> String { Language.get("ProviderFile_" + key, alter: nil) }
    private func label(_ key: String) -> String { Language.get(key, alter: nil) }

    private var isOrganization: Bool { application.providerType == "organization" }
    private var canReadFile: Bool { PartnerReviewAccess.canReadFile(fileActor) }
    private var fileIsCurrent: Bool {
        guard canReadFile, let match = viewModel.applications.first(where: { $0.applicationID == application.applicationID })
        else { return false }
        return match.userId == application.userId && match.providerType == application.providerType
            && match.version == application.version && match.status == application.status
            && match.profileId == application.profileId && match.communityOrganizationId == application.communityOrganizationId
    }

    private var fileRevision: String {
        [application.applicationID, application.status, String(application.version),
         application.profileId, application.communityOrganizationId, String(accessRevision)].joined(separator: "|")
    }

    private var canOpenTerms: Bool {
        guard fileIsCurrent, application.status == "approved", !resolvedProfileId.isEmpty,
              !application.userId.isEmpty else { return false }
        return !isOrganization || (resolvedProfileId == application.applicationID &&
                                   resolvedProfileId == application.userId + "_organization")
    }

    private var canOpenLedger: Bool {
        fileIsCurrent && application.status == "approved" && !application.userId.isEmpty &&
        !resolvedProfileId.isEmpty && PPProviderService.canViewAccounting
    }

    public var body: some View {
        GeometryReader { geometry in
            let regular = geometry.size.width >= 760 && !dynamicTypeSize.isAccessibilitySize
            let docked = !regular && geometry.size.height >= 530 && !dynamicTypeSize.isAccessibilitySize
            ScrollViewReader { proxy in
                VStack(spacing: 0) {
                    fileNavigation(proxy)
                    if fileIsCurrent {
                        ScrollView {
                            if regular {
                                wideFile
                                    .frame(maxWidth: 1140, alignment: .leading)
                                    .padding(.horizontal, AdminSpacing.screenMargin)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 24)
                            } else {
                                narrowFile(docked: docked)
                                    .frame(maxWidth: 680, alignment: .leading)
                                    .padding(.horizontal, AdminSpacing.screenMargin)
                                    .frame(maxWidth: .infinity)
                                    .padding(.top, 14)
                                    .padding(.bottom, 26)
                            }
                        }
                        .scrollDismissesKeyboard(.interactively)
                        .safeAreaInset(edge: .bottom, spacing: 0) {
                            if docked && PartnerReviewAccess.canReview(application) { decisionDock }
                        }
                    } else {
                        VStack(spacing: 12) {
                            Text(label(canReadFile ? "Fin_ReviewStale" : "PartnerSub_Permission"))
                                .font(AdminType.body).multilineTextAlignment(.center)
                            if canReadFile {
                                Button(label("Refresh")) { viewModel.fetch() }
                                    .frame(minHeight: 44).disabled(viewModel.isRefreshing)
                            }
                        }
                        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .background(AdminSurface.background.ignoresSafeArea())
        .foregroundStyle(AdminSurface.primaryText)
        .tint(AdminSurface.primary)
        .privacySensitive()
        .task(id: fileRevision) { loadSubscription() }
        .task(id: copyTicket) {
            guard copiedField != nil else { return }
            let currentTicket = copyTicket
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard !Task.isCancelled, copyTicket == currentTicket else { return }
            copiedField = nil
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { showingBankNumber = false }
        }
        .onChange(of: application.version) { _, _ in
            showingBankNumber = false
            copiedField = nil
            selectedInspectionDoc = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("PPAdminCommandAuthorizationDidChangeNotification"))) { _ in
            refreshFileAccess()
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("UserManagerAuthStateDidChangeNotification"))) { _ in
            refreshFileAccess()
        }
        .onDisappear { showingBankNumber = false }
        .sheet(item: $reviewingApplication) { snapshot in
            if PartnerReviewAccess.permits(fileActor) {
                ProviderReviewDecisionSheet(application: snapshot, viewModel: viewModel)
                    .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
            } else { Text(label("Fin_ReviewAccess")) }
        }
        .sheet(item: $selectedInspectionDoc) { docItem in
            if fileIsCurrent, docItem.applicationVersion == application.version {
                PPDocumentInspectionSheet(application: application, documentItem: docItem, viewModel: viewModel)
                    .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
            } else { Text(label("Fin_ReviewAccess")) }
        }
        .sheet(isPresented: $showingFinance) {
            if canOpenLedger {
                AdminProviderAccountingView(initialProviderID: application.userId, initialProfile: resolvedProfileId,
                                            onDismiss: { showingFinance = false })
            } else { Text(label("Fin_Access")) }
        }
        .sheet(isPresented: $showingAdvancedSubscriptionDossier, onDismiss: {
            if isOrganization { organizationTermRefresh &+= 1 }
            else { loadSubscription() }
        }) {
            if canOpenTerms {
                PPSSubscriptionDetailWrapper(profileId: resolvedProfileId, actorUid: fileActor) {
                    showingAdvancedSubscriptionDossier = false
                }
                .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
            } else { Text(label("PartnerSub_Permission")) }
        }
        .navigationBarHidden(true)
        .navigationBarBackButtonHidden(true)
        .environment(\.locale, Locale(identifier: Language.isRTL() ? "ar_QA" : "en_QA"))
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .accessibilityIdentifier("admin.providers.file")
    }

    private func refreshFileAccess() {
        showingBankNumber = false
        copiedField = nil
        subscriptionRequestID = UUID()
        subscriptionWorkspace = nil
        if !canReadFile { selectedInspectionDoc = nil }
        if !PartnerReviewAccess.permits(fileActor) { reviewingApplication = nil }
        if !canOpenTerms { showingAdvancedSubscriptionDossier = false }
        if !canOpenLedger { showingFinance = false }
        accessRevision &+= 1
    }

    private func fileNavigation(_ proxy: ScrollViewProxy) -> some View {
        HStack(spacing: 10) {
            if isPushMode {
                AdminSquircleBackButton {
                    if let onBack { onBack() } else { dismiss() }
                }
            } else {
                Button {
                    if let onBack { onBack() } else { dismiss() }
                } label: {
                    Image(systemName: "xmark").font(.body.weight(.medium))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(ProviderPressStyle()).accessibilityLabel(label("Close"))
            }
            Text(label("Providers_Dossier_Breadcrumb"))
                .font(AdminType.headline).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            if fileIsCurrent {
                if canOpenLedger {
                    Button {
                        guard canOpenLedger else { return }
                        showingFinance = true
                    } label: { Image(systemName: "banknote").frame(width: 44, height: 44) }
                    .accessibilityLabel(label("Fin_Accounting"))
                }
                Menu {
                    jump(.identity, label("Overview"), proxy)
                    if isOrganization {
                        jump(.organization, orgText("title"), proxy)
                    } else {
                        jump(.documents, label("Providers_Documents_Title"), proxy)
                        if hasRegistration { jump(.registration, label("Providers_Commercial_Title"), proxy) }
                        jump(.contacts, label("Providers_Contact_Title"), proxy)
                    }
                    jump(.plan, isOrganization ? orgText("plan") : label("Providers_Plan_Title"), proxy)
                    jump(.history, label("Providers_ReviewHistory_Title"), proxy)
                    if !isOrganization { jump(.references, pf("References"), proxy) }
                    Divider()
                    Button {
                        guard canReadFile, !viewModel.isRefreshing else { return }
                        viewModel.fetch()
                        accessRevision &+= 1
                    } label: { Label(label("Refresh"), systemImage: "arrow.clockwise") }
                    .disabled(viewModel.isRefreshing)
                } label: {
                    Image(systemName: "list.bullet").font(.body.weight(.medium))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(pf("Jump"))
                .accessibilityIdentifier("admin.providers.sections")
            }
        }
        .padding(.horizontal, AdminSpacing.screenMargin).padding(.vertical, 5)
        .background(AdminSurface.background)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func jump(_ section: FileSection, _ title: String, _ proxy: ScrollViewProxy) -> some View {
        Button(title) {
            guard fileIsCurrent else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                proxy.scrollTo(section, anchor: .top)
            }
            focusedSection = section
        }
    }

    private func narrowFile(docked: Bool) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            identity
            if isOrganization {
                organizationPlan
                organizationReview
                reviewHistorySection.id(FileSection.history)
            } else {
                reviewContent
                if !docked && PartnerReviewAccess.canReview(application) { reviewButton }
                applicantAndBusinessSection
                reviewHistorySection.id(FileSection.history)
                identifiersMatrix
            }
        }
    }

    private var wideFile: some View {
        HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 24) {
                identity
                if isOrganization {
                    organizationPlan
                } else {
                    if PartnerReviewAccess.canReview(application) { reviewButton }
                    applicantAndBusinessSection
                    identifiersMatrix
                }
            }
            .frame(minWidth: 260, idealWidth: 310, maxWidth: 352, alignment: .leading)
            VStack(alignment: .leading, spacing: 24) {
                if isOrganization { organizationReview } else { reviewContent }
                reviewHistorySection.id(FileSection.history)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var reviewContent: some View {
        if isPending {
            documentsInspectionSection
            commercialSection
            planSection.id(FileSection.plan)
        } else {
            planSection.id(FileSection.plan)
            documentsInspectionSection
            commercialSection
        }
    }

    private func heading(_ title: String, _ section: FileSection) -> some View {
        Text(title).font(AdminType.title3).fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($focusedSection, equals: section)
    }

    private func surface<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14, content: content)
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var organizationPlan: some View {
        surface {
            heading(orgText("plan"), .plan)
            let terms = ProviderFileTerms(application.planSnapshot as? [String: Any] ?? [:])
            let title = localizedPlanName(application.planSnapshot["name"]) ?? application.planId
            Text(verbatim: title.isEmpty ? orgText("state_unknown") : title)
                .font(AdminType.bodyBold).fixedSize(horizontal: false, vertical: true)
            if terms.fee != "—" { fileFact(pf("Fee"), terms.fee) }
            if terms.period != "—" { fileFact(label("PartnerSub_Period"), terms.period) }
            if canOpenTerms {
                Divider()
                agreementLink(orgText("termAction"))
            }
        }
        .id(FileSection.plan)
        .accessibilityIdentifier("admin.providers.organization.plan")
    }

    private var organizationReview: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading(orgText("title"), .organization)
            surface {
                StaffAdoptionReviewSection(
                    destination: .organization(application.communityOrganizationId),
                    application: application,
                    onRefreshApplication: { if canReadFile && !viewModel.isRefreshing { viewModel.fetch() } }
                )
                .id(fileRevision + "|" + String(organizationTermRefresh))
            }
        }
        .id(FileSection.organization)
        .accessibilityIdentifier("admin.providers.organization.case")
    }

    private var reviewButton: some View {
        Button {
            guard fileIsCurrent, PartnerReviewAccess.canReview(application) else { return }
            reviewingApplication = application
        } label: {
            Text(label("Providers_TakeDecision_CTA"))
                .font(AdminType.headline).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14).padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 50)
                .foregroundStyle(.white)
                .background(AdminSurface.primary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(ProviderPressStyle())
        .accessibilityIdentifier("admin.providers.review")
    }

    private var identity: some View {
        let tone = ProviderTheme.tone(for: application.status)
        let known = ["pending", "submitted", "under_review", "resubmitted", "approved", "rejected", "changes_requested"].contains(application.status.lowercased())
        return VStack(alignment: .leading, spacing: 9) {
            Text(providerFileTypeName(application.providerType)).font(AdminType.calloutBold).foregroundStyle(AdminCommandInk.secondary)
            Text(verbatim: resolvedName).font(AdminType.title)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($focusedSection, equals: .identity)
            Label(known ? tone.text : orgText("state_unknown"), systemImage: known ? tone.symbol : "questionmark.circle")
                .font(AdminType.headline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(label("Providers_Applications_Tab") + ", " + (known ? tone.text : orgText("state_unknown")))
            if let submitted = application.submittedAt ?? application.createdAt {
                Text(label("OrgReview_submitted") + " · " + formatDate(submitted))
                    .font(AdminType.callout).foregroundStyle(AdminCommandInk.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !isOrganization {
                Text(nextMoveText).font(AdminType.body)
                    .foregroundStyle(AdminCommandInk.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if viewModel.isRefreshing {
                ProgressView(label("Refresh")).font(AdminType.callout)
            } else if viewModel.error != nil {
                Label(pf("LastLoaded"), systemImage: "exclamationmark.circle")
                    .font(AdminType.callout).fixedSize(horizontal: false, vertical: true)
                Button(label("Refresh")) { viewModel.fetch() }.frame(minHeight: 44)
            }
        }
        .padding(.horizontal, 2).frame(maxWidth: .infinity, alignment: .leading)
        .id(FileSection.identity)
        .accessibilityIdentifier("admin.providers.identity")
    }

    private var identifiersMatrix: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading(pf("References"), .references)
            surface {
                idRow(title: label("Providers_ApplicationID"), value: application.applicationID)
                if !application.userId.isEmpty {
                    Divider()
                    idRow(title: label("Providers_UserID"), value: application.userId)
                }
                if !application.profileId.isEmpty {
                    Divider()
                    idRow(title: label("Providers_ProfileID"), value: application.profileId)
                }
                if !application.deliveryCompanyId.isEmpty {
                    Divider()
                    idRow(title: label("Providers_DeliveryID"), value: application.deliveryCompanyId)
                }
            }
        }
        .id(FileSection.references)
    }

    private func idRow(title: String, value: String) -> some View {
        let copied = copiedField == title
        let actionTitle = label(copied ? "Copied" : "Copy")
        return HStack(spacing: 8) {
            detailValue(title, value, isolated: true)
            Button {
                guard fileIsCurrent, !value.isEmpty else { return }
                UIPasteboard.general.string = value
                copiedField = title
                copyTicket = UUID()
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                UIAccessibility.post(notification: .announcement, argument: label("Copied"))
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.body.weight(.medium)).foregroundStyle(AdminSurface.primary)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(ProviderPressStyle())
            .accessibilityLabel(actionTitle + " " + title)
            .disabled(value.isEmpty)
        }
    }

    private func detailValue(_ title: String, _ value: String, isolated: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(AdminType.footnote).foregroundStyle(AdminCommandInk.secondary)
            Text(verbatim: isolated ? "\u{2066}\(value)\u{2069}" : value)
                .font(AdminType.body).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func firstValue(_ values: Any?...) -> String {
        for case let text as String in values {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty && value != "—" { return value }
        }
        return ""
    }

    private var applicantAndBusinessSection: some View {
        let form = application.form
        let person = firstValue(form["fullName"], application.userSummary["displayName"])
        let phone = firstValue(form["phone"], application.userSummary["phone"])
        let email = firstValue(form["email"], application.userSummary["email"])
        let city = firstValue(form["city"])
        let address = firstValue(form["address"])
        return VStack(alignment: .leading, spacing: 10) {
            heading(label("Providers_Contact_Title"), .contacts)
            surface {
                if !person.isEmpty { detailValue(label("FullName"), person) }
                if !phone.isEmpty {
                    if !person.isEmpty { Divider() }
                    detailValue(label("PhoneNumber"), phone, isolated: true)
                    let digits = phone.compactMap { $0.wholeNumberValue }.map { String($0) }.joined()
                    let number = (phone.hasPrefix("+") ? "+" : "") + digits
                    if !digits.isEmpty {
                        let links = dynamicTypeSize.isAccessibilitySize
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                            : AnyLayout(HStackLayout(spacing: 18))
                        links {
                            if let url = URL(string: "tel:" + number) {
                                contactLink(label("Call"), "phone", url)
                            }
                            if let url = URL(string: "https://wa.me/" + digits) {
                                contactLink(label("V10_Provider_WhatsApp"), "message", url)
                            }
                        }
                    }
                }
                if !email.isEmpty {
                    if !person.isEmpty || !phone.isEmpty { Divider() }
                    detailValue(label("Email"), email, isolated: true)
                    if let url = emailURL(email) { contactLink(pf("Compose"), "envelope", url) }
                }
                if phone.isEmpty && email.isEmpty {
                    Text(pf("NoContact")).font(AdminType.callout).foregroundStyle(AdminCommandInk.secondary)
                }
                if !city.isEmpty { Divider(); detailValue(label("City"), city) }
                if !address.isEmpty { Divider(); detailValue(label("Address"), address) }
            }
        }
        .id(FileSection.contacts)
    }

    private func emailURL(_ email: String) -> URL? {
        guard email.contains("@"), email.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        var parts = URLComponents()
        parts.scheme = "mailto"
        parts.path = email
        return parts.url
    }

    private func contactLink(_ title: String, _ icon: String, _ url: URL) -> some View {
        Link(destination: url) {
            Label(title, systemImage: icon).font(AdminType.headline)
                .foregroundStyle(AdminSurface.primary).fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 44).contentShape(Rectangle())
        }
    }

    private var commercialValues: [(String, String)] {
        let form = application.form
        return [
            ("CommercialRegistrationNo", firstValue(form["commercialRegistrationNumber"], form["crNumber"])),
            ("LicenseNo", firstValue(form["licenseNumber"])),
            ("TaxNo", firstValue(form["taxNumber"])),
            ("BankIBAN", firstValue(form["bankIban"], form["iban"]))
        ]
    }

    private var hasRegistration: Bool { commercialValues.contains { !$0.1.isEmpty } }

    @ViewBuilder private var commercialSection: some View {
        let rows = commercialValues.filter { !$0.1.isEmpty }
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                heading(label("Providers_Commercial_Title"), .registration)
                surface {
                    ForEach(rows.indices, id: \.self) { index in
                        let row = rows[index]
                        if index > 0 { Divider() }
                        if row.0 == "BankIBAN" {
                            let masked = "•••• " + (row.1.count > 4 ? String(row.1.suffix(4)) : "")
                            detailValue(label(row.0), showingBankNumber ? row.1 : masked, isolated: true)
                            Button(pf(showingBankNumber ? "HideBank" : "ShowBank")) {
                                guard fileIsCurrent else { return }
                                showingBankNumber.toggle()
                            }
                            .font(AdminType.headline).frame(minHeight: 44)
                        } else {
                            detailValue(label(row.0), row.1, isolated: true)
                        }
                    }
                }
            }
            .id(FileSection.registration)
        }
    }

    private var documentsInspectionSection: some View {
        let items = documentItems
        let refs = (application.form["documentRefs"] as? [String])?.count ?? 0
        let expected = refs + ["commercialRegistrationDocumentURL", "licenseDocumentURL"].filter {
            !firstValue(application.form[$0]).isEmpty
        }.count
        let incomplete = application.documents.count != items.count || expected > items.count
        return VStack(alignment: .leading, spacing: 10) {
            heading(label("Providers_Documents_Title"), .documents)
            surface {
                if incomplete {
                    Label(pf("MissingRecords"), systemImage: "exclamationmark.triangle")
                        .font(AdminType.callout).fixedSize(horizontal: false, vertical: true)
                    Button(label("Refresh")) { viewModel.fetch() }
                        .frame(minHeight: 44).disabled(viewModel.isRefreshing)
                } else if items.isEmpty {
                    Text(label("Providers_NoDocs_Title")).font(AdminType.body)
                        .foregroundStyle(AdminCommandInk.secondary)
                }
                ForEach(items, id: \.type) { item in
                    if item.type != items.first?.type || incomplete { Divider() }
                    documentRowCard(for: item)
                }
            }
        }
        .id(FileSection.documents)
    }

    private func documentRowCard(for doc: PPDocumentInspectionItem) -> some View {
        let status = documentStatusTone(for: doc.status)
        return Button {
            guard fileIsCurrent, let live = documentItems.first(where: { $0.type == doc.type }),
                  live.documentID == doc.documentID, live.fileUrl == doc.fileUrl,
                  live.applicationVersion == doc.applicationVersion, live.status == doc.status else { return }
            selectedInspectionDoc = live
        } label: {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(doc.localizedTitle).font(AdminType.headline)
                    Label(status.text, systemImage: status.icon)
                        .font(AdminType.calloutBold).foregroundStyle(AdminSurface.primaryText)
                    if !doc.fileName.isEmpty {
                        Text(verbatim: doc.fileName).font(AdminType.footnote)
                            .foregroundStyle(AdminCommandInk.secondary)
                    }
                    if doc.status == "verified", let checksum = doc.checksum, !checksum.isEmpty {
                        let stamp = checksum.count > 24 ? String(checksum.prefix(16)) + "…" + String(checksum.suffix(8)) : checksum
                        Text(verbatim: "SHA-256  \u{2066}\(stamp)\u{2069}").font(AdminType.footnote.monospacedDigit())
                            .foregroundStyle(AdminCommandInk.secondary)
                    }
                    if let expiry = doc.expiryDate, !expiry.isEmpty {
                        Text(pf("Expiry") + " · \u{2066}" + String(expiry.prefix(10)) + "\u{2069}")
                            .font(AdminType.callout)
                    }
                    if let finding = doc.reviewFinding, !finding.isEmpty {
                        Text(verbatim: finding).font(AdminType.body)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
                    .foregroundStyle(AdminCommandInk.secondary).accessibilityHidden(true)
            }
            .frame(minHeight: 56).contentShape(Rectangle())
        }
        .buttonStyle(ProviderPressStyle())
        .accessibilityHint(label("Providers_Doc_InspectCTA"))
        .accessibilityIdentifier("admin.providers.document." + doc.type)
    }

    private func documentStatusTone(for status: String) -> (color: Color, text: String, icon: String) {
        switch status.lowercased() {
        case "verified":
            return (ProviderTheme.approved, Language.get("Doc_Status_Verified", alter: "موثّق ومعتمد"), "checkmark.shield.fill")
        case "changes_required":
            return (ProviderTheme.changesRequested, Language.get("Doc_Status_ChangesRequired", alter: "مطلوب تعديل"), "exclamationmark.triangle.fill")
        case "rejected":
            return (ProviderTheme.rejected, Language.get("Doc_Status_Rejected", alter: "مرفوض"), "xmark.seal.fill")
        case "under_review":
            return (Color.indigo, Language.get("Doc_Status_UnderReview", alter: "قيد الفحص"), "hourglass.circle.fill")
        case "uploaded":
            return (ProviderTheme.pending, Language.get("Doc_Status_Uploaded", alter: "مرفوع جديد"), "arrow.up.doc.fill")
        default:
            return (AdminCommandInk.secondary, Language.get("Doc_Status_Missing", alter: "غير مرفق"), "doc.questionmark.fill")
        }
    }
    
    private var documentItems: [PPDocumentInspectionItem] {
        guard let docs = application.documents as? [String: Any] else { return [] }
        return docs.keys.sorted().compactMap { type in
            guard let record = docs[type] as? [String: Any], let id = record["documentId"] as? String, !id.isEmpty,
                  let url = record["fileUrl"] as? String, !url.isEmpty, record["type"] as? String == type,
                  let name = record["fileName"] as? String, let status = record["status"] as? String else { return nil }
            let stamp = record["verificationStamp"] as? [String: Any]
            return PPDocumentInspectionItem(
                documentID: id, applicationVersion: application.version, type: type,
                localizedTitle: localizedDocTitle(for: type), fileUrl: url, fileName: name, status: status,
                reviewFinding: record["reviewFinding"] as? String, verifiedByUid: record["reviewedByUid"] as? String,
                verifiedAt: record["reviewedAt"] as? String, expiryDate: record["expiryDate"] as? String,
                checksum: stamp?["checksum"] as? String
            )
        }
    }

    private func localizedDocTitle(for type: String) -> String {
        switch type.lowercased() {
        case "commercial_registration":
            return Language.get("Doc_CR", alter: "السجل التجاري")
        case "license", "trade_license":
            return Language.get("Doc_License", alter: "رخصة المزاولة التجارية")
        case "pharmacy_license":
            return Language.get("Doc_PharmacyLicense", alter: "رخصة المنشأة الصيدلانية")
        case "veterinary_health_clearance":
            return Language.get("Doc_VetClearance", alter: "شهادة المنشأة البيطرية")
        case "transport_license":
            return Language.get("Doc_TransportLicense", alter: "ترخيص النقل والتوصيل")
        case "tax_certificate":
            return Language.get("Doc_TaxCert", alter: "البطاقة الضريبية")
        default:
            return Language.get("Doc_Attachment", alter: "مستند رسمي") + " (\(type))"
        }
    }
    
    // MARK: - Plan & Commercial Terms / Subscription Governance
    
    @ViewBuilder private var planSection: some View {
        if application.providerType == "marketplace", application.status == "approved" {
            // The receipt owns the workspace while open. Read it afresh when review closes.
            if reviewingApplication?.applicationID != application.applicationID,
               viewModel.reviewTargetApp?.applicationID != application.applicationID {
                MarketplaceSubscriptionHandoff(application: application, profileID: resolvedProfileId) { partner in
                    let sub = partner["subscription"] as? [String: Any]
                    if let snapshot = sub?["planSnapshot"] as? [String: Any] {
                        let terms = ProviderFileTerms(snapshot)
                        Text(terms.title).font(AdminType.title2).accessibilityAddTraits(.isHeader)
                        fileFact(Language.get("ProviderFile_Fee", alter: nil), terms.fee)
                        fileFact(Language.get("Fin_RulesPlanRate", alter: nil), terms.commission)
                        fileFact(Language.get("PartnerSub_Period", alter: nil), terms.period)
                        if let expiry = sub?["expiresAt"], !(expiry is NSNull) {
                            fileFact(Language.get("PartnerSub_TermEnds", alter: nil), formatSubscriptionDate(expiry))
                        }
                    } else {
                        let name = localizedPlanName(application.planSnapshot["name"]) ?? application.planId
                        if !name.isEmpty {
                            fileFact(Language.get("ProviderFile_ApplicationPlan", alter: nil), name)
                        }
                    }
                }
                .id(fileRevision)
                .accessibilityFocused($focusedSection, equals: .plan)
            }
        } else {
            standardPlanSection
        }
    }

    private func agreementLink(_ title: String) -> some View {
        Button {
            guard canOpenTerms else { return }
            showingAdvancedSubscriptionDossier = true
        } label: {
            HStack(spacing: 10) {
                Text(title).font(AdminType.headline).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward").accessibilityHidden(true)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .foregroundStyle(AdminSurface.primary)
        .buttonStyle(ProviderPressStyle())
        .accessibilityIdentifier("admin.providers.agreement")
    }

    private var standardPlanSection: some View {
        let partner = subscriptionWorkspace?["partner"] as? [String: Any]
        let sub = partner?["subscription"] as? [String: Any]
        let snapshot = sub?["planSnapshot"] as? [String: Any]
        let rawStatus = (partner?["status"] as? String) ?? (sub?["status"] as? String) ?? "unverified"
        let statusTone = subscriptionStatusTone(for: rawStatus)
        let verified = canOpenTerms && partner != nil && subscriptionError == nil && !isLoadingSubscription
        let recordedName = localizedPlanName(application.planSnapshot["name"]) ?? application.planId
        let approved = application.status == "approved"
        let managesTerms = verified && subscriptionWorkspace?["canManage"] as? Bool == true
        let managesRates = managesTerms && subscriptionWorkspace?["canManageCommission"] as? Bool == true
            && PPProviderService.canManagePartnerPayments
        let caption = managesRates ? "Fin_RulesManage" : managesTerms ? "Fin_RulesManageTerm" : "Fin_RulesTerms"
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                heading(approved ? label("Providers_Plan_Title") : pf("ApplicationPlan"), .plan)
                Spacer(minLength: 0)
                if canOpenTerms && !isLoadingSubscription {
                    Button { loadSubscription() } label: {
                        Image(systemName: "arrow.clockwise").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(label("Refresh"))
                }
            }
            surface {
                if isLoadingSubscription {
                    ProgressView(pf("CheckingTerm"))
                } else if verified, let snapshot {
                    let terms = ProviderFileTerms(snapshot)
                    Text(terms.title).font(AdminType.title2).accessibilityAddTraits(.isHeader)
                    Label(statusTone.text, systemImage: statusTone.symbol).font(AdminType.bodyBold)
                    Divider()
                    planFacts(terms)
                    if let expiry = sub?["expiresAt"], !(expiry is NSNull) {
                        fileFact(label("PartnerSub_TermEnds"), formatSubscriptionDate(expiry))
                    }
                } else {
                    if let subscriptionError {
                        Label(subscriptionError, systemImage: "exclamationmark.circle")
                            .font(AdminType.callout).fixedSize(horizontal: false, vertical: true)
                    }
                    if approved {
                        if !recordedName.isEmpty { fileFact(pf("ApplicationPlan"), recordedName) }
                        if subscriptionError == nil {
                            Label(verified ? statusTone.text : label("V10_Provider_Unverified"),
                                  systemImage: verified ? statusTone.symbol : "questionmark.circle")
                                .font(AdminType.bodyBold)
                        }
                    } else {
                        let terms = ProviderFileTerms(application.planSnapshot as? [String: Any] ?? [:])
                        Text(verbatim: recordedName.isEmpty ? orgText("state_unknown") : recordedName)
                            .font(AdminType.bodyBold).fixedSize(horizontal: false, vertical: true)
                        planFacts(terms)
                    }
                }
                if canOpenTerms {
                    Divider()
                    agreementLink(label(caption))
                }
            }
        }
    }

    @ViewBuilder private func planFacts(_ terms: ProviderFileTerms) -> some View {
        fileFact(pf("Fee"), terms.fee)
        fileFact(label("Fin_RulesPlanRate"), terms.commission)
        fileFact(label("PartnerSub_Period"), terms.period)
    }

    private func fileFact(_ title: String, _ value: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(title).font(AdminType.callout).foregroundStyle(AdminCommandInk.secondary).fixedSize()
                Spacer(minLength: 0)
                Text(verbatim: value).font(AdminType.bodyBold).monospacedDigit().fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(AdminType.callout).foregroundStyle(AdminCommandInk.secondary)
                Text(verbatim: value).font(AdminType.bodyBold).monospacedDigit()
            }.fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var reviewHistorySection: some View {
        let events = providerEvents
        return VStack(alignment: .leading, spacing: 10) {
            heading(label("Providers_ReviewHistory_Title"), .history)
            surface {
                ForEach(events) { event in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Image(systemName: event.symbol).font(.body)
                            .foregroundStyle(AdminCommandInk.secondary)
                            .frame(width: 22).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(event.title).font(AdminType.headline)
                            Text(formatDate(event.date)).font(AdminType.callout).foregroundStyle(AdminCommandInk.secondary)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                }
                if !isOrganization {
                    if !application.reviewedBy.isEmpty {
                        historyNote(label("ReviewedBy"), application.reviewedBy)
                    }
                    if !application.reviewNotes.isEmpty {
                        historyNote(label("Providers_ReviewNotes"), application.reviewNotes)
                    }
                    if !application.rejectionReason.isEmpty && application.rejectionReason != application.reviewNotes {
                        historyNote(pf("RejectionReason"), application.rejectionReason)
                    }
                }
                if events.isEmpty && (isOrganization || (application.reviewNotes.isEmpty &&
                    application.reviewedBy.isEmpty && application.rejectionReason.isEmpty)) {
                    Text(pf("NoHistory")).font(AdminType.callout).foregroundStyle(AdminCommandInk.secondary)
                }
            }
        }
    }

    private struct FileEvent: Identifiable {
        let id: String
        let title: String
        let date: Date
        let symbol: String
    }

    private var providerEvents: [FileEvent] {
        var events = [FileEvent]()
        if let date = application.reviewedAt {
            events.append(FileEvent(id: "review", title: Language.get("ProviderFile_Reviewed", alter: "تمت المراجعة"), date: date, symbol: "doc.text.magnifyingglass"))
        }
        if let date = application.submittedAt {
            events.append(FileEvent(id: "submission", title: Language.get("ProviderFile_Submitted", alter: "تقديم الطلب"), date: date, symbol: "tray.and.arrow.down"))
        }
        if let date = application.createdAt, date != application.submittedAt {
            events.append(FileEvent(id: "creation", title: Language.get("ProviderFile_Created", alter: "إنشاء الطلب"), date: date, symbol: "doc.badge.plus"))
        }
        return events.sorted { $0.date > $1.date }
    }

    private func historyNote(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Divider()
            Text(title).font(AdminType.footnoteBold).foregroundStyle(AdminCommandInk.secondary)
            Text(verbatim: text).font(AdminType.body).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var decisionDock: some View {
        reviewButton
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(AdminSurface.surface)
            .overlay(alignment: .top) { Divider() }
    }

    private var isPending: Bool {
        let s = application.status.lowercased()
        return s == "pending" || s == "under_review" || s == "submitted" || s == "changes_requested" || s == "resubmitted" || s.isEmpty
    }
    
    private var resolvedName: String {
        ProviderApplicationsViewModel.resolveDisplayName(for: application)
    }
    
    private var nextMoveText: String {
        switch application.status.lowercased() {
        case "approved": return label("V10_Provider_ApprovedGuidance")
        case "rejected": return pf("Declined")
        case "changes_requested": return label("Fin_ReviewHold")
        case "pending", "submitted", "under_review", "resubmitted":
            guard PartnerReviewAccess.canReview(application) else {
                return label("Providers_ApplicationDetail_NextMove_AwaitingManager")
            }
            if !PartnerReviewAccess.evidenceReady(application) { return label("Fin_EvidenceCheck") }
            if application.status == "resubmitted" { return pf("Resubmission") }
            return label("Providers_ApplicationDetail_NextMove_StartReview")
        default:
            return label("Providers_ApplicationDetail_NextMove_VerifyStatus")
        }
    }

    private func formatDate(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened)
            .locale(Locale(identifier: Language.isRTL() ? "ar_QA" : "en_QA")))
    }

    // MARK: - Subscription Lifecycle & Action Helpers
    
    private var resolvedProfileId: String { application.profileId }

    private func loadSubscription() {
        // Organizations use their dedicated access-controlled dossier. Applications
        // without an approved profile display their submitted terms only.
        let ticket = UUID()
        subscriptionRequestID = ticket
        isLoadingSubscription = false
        subscriptionError = nil
        subscriptionWorkspace = nil
        // Marketplace has its own approval handoff. Never start a second workspace read.
        guard fileIsCurrent, application.providerType != "organization", application.providerType != "marketplace",
              application.status == "approved" else { return }
        let profile = resolvedProfileId
        guard !profile.isEmpty else {
            subscriptionError = Language.get("Fin_RulesUnknown", alter: nil)
            return
        }
        guard canOpenTerms else {
            subscriptionError = label("PartnerSub_Permission")
            return
        }
        isLoadingSubscription = true
        PPProviderService.shared().fetchSubscriptionWorkspace(["profileId": profile]) { reply, failure in
            deliverPartnerReply(reply, failure) { @MainActor workspace, error in
                guard ticket == subscriptionRequestID else { return }
                isLoadingSubscription = false
                guard canOpenTerms, error == nil, let workspace, let partner = workspace["partner"] as? [String: Any],
                      partner["profileId"] as? String == profile, partner["userId"] as? String == application.userId,
                      partner["providerType"] as? String == application.providerType else {
                    subscriptionError = Language.get("PartnerSub_LoadFailed", alter: nil)
                    return
                }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                    subscriptionWorkspace = workspace
                }
            }
        }
    }

    private func subscriptionStatusTone(for status: String) -> (text: String, color: Color, symbol: String) {
        switch status.lowercased() {
        case "active":
            return (Language.get("PartnerSub_Status_active", alter: "نشط"), ProviderTheme.approved, "checkmark.circle.fill")
        case "paused":
            return (Language.get("PartnerSub_Status_paused", alter: "متوقف مؤقتًا"), ProviderTheme.pending, "pause.circle.fill")
        case "expired":
            return (Language.get("PartnerSub_Status_expired", alter: "منتهي الصلاحية"), ProviderTheme.rejected, "exclamationmark.circle.fill")
        case "cancelled":
            return (Language.get("PartnerSub_Status_cancelled", alter: "ملغي"), AdminCommandInk.secondary, "xmark.circle.fill")
        case "unverified":
            return (Language.get("V10_Provider_Unverified", alter: "غير متحقق"), AdminCommandInk.secondary, "questionmark.circle")
        case "unmanaged":
            return (Language.get("PartnerSub_Status_unmanaged", alter: "غير مدار"), Color.purple, "questionmark.circle.fill")
        default:
            return (status, AdminCommandInk.secondary, "circle.fill")
        }
    }
    
    private func formatSubscriptionDate(_ raw: Any) -> String {
        if let ts = raw as? Double {
            let date = Date(timeIntervalSince1970: ts > 1_000_000_000_000 ? ts / 1000 : ts)
            return formatDate(date)
        }
        if let num = raw as? NSNumber {
            let ts = num.doubleValue
            let date = Date(timeIntervalSince1970: ts > 1_000_000_000_000 ? ts / 1000 : ts)
            return formatDate(date)
        }
        if let dict = raw as? [String: Any], let seconds = dict["_seconds"] as? Double ?? dict["seconds"] as? Double {
            let date = Date(timeIntervalSince1970: seconds)
            return formatDate(date)
        }
        return "\(raw)"
    }
    
    private func localizedPlanName(_ rawName: Any?) -> String? {
        if let dict = rawName as? [String: Any] {
            if Language.isRTL(), let ar = dict["ar"] as? String, !ar.isEmpty {
                return ar
            }
            if let en = dict["en"] as? String, !en.isEmpty {
                return en
            }
            return (dict.values.first as? String)
        }
        if let str = rawName as? String, !str.isEmpty {
            return str
        }
        return nil
    }
}

private func providerLocalizedBillingInterval(_ rawInterval: String) -> String {
    switch rawInterval.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "monthly":
        return Language.get("Providers_Billing_Monthly", alter: "شهري")
    case "quarterly":
        return Language.get("Quarterly", alter: "ربع سنوي")
    case "semiannual":
        return Language.get("Semiannual", alter: "نصف سنوي")
    case "annual", "yearly":
        return Language.get("Providers_Billing_Yearly", alter: "سنوي")
    case "one_time":
        return Language.get("Providers_Billing_OneTime", alter: "مرة واحدة")
    default:
        return rawInterval
    }
}

// MARK: - UIKit PPSubscriptionDetailController Wrapper

struct PPSSubscriptionDetailWrapper: UIViewControllerRepresentable {
    let profileId: String
    var actorUid: String = ""
    let onDismiss: () -> Void
    
    func makeUIViewController(context: Context) -> UINavigationController {
        let semantic: UISemanticContentAttribute = Language.isRTL() ? .forceRightToLeft : .forceLeftToRight
        let vc = PPSSubscriptionDetailController()
        vc.profileID = profileId
        vc.actorUID = actorUid
        vc.didClose = {
            onDismiss()
        }
        vc.view.semanticContentAttribute = semantic
        let nav = UINavigationController(rootViewController: vc)
        nav.view.semanticContentAttribute = semantic
        nav.navigationBar.semanticContentAttribute = semantic
        nav.modalPresentationStyle = .pageSheet
        return nav
    }
    
    func updateUIViewController(_ uiViewController: UINavigationController, context: Context) {
        let semantic: UISemanticContentAttribute = Language.isRTL() ? .forceRightToLeft : .forceLeftToRight
        uiViewController.view.semanticContentAttribute = semantic
        uiViewController.navigationBar.semanticContentAttribute = semantic
        uiViewController.topViewController?.view.semanticContentAttribute = semantic
    }
}

private func providerFileTypeName(_ type: String) -> String {
    switch type {
    case "pharmacy": return Language.get("Providers_Type_pharmacy", alter: nil)
    case "service": return Language.get("Providers_Type_service", alter: nil)
    case "vet": return Language.get("Providers_Type_vet", alter: nil)
    default: return ProviderTheme.localizedType(type).text
    }
}

// MARK: - Saved agreement summary

// Keep absent numbers distinct from a confirmed zero. Never price an agreement from a live catalog entry.
private struct ProviderFileTerms {
    let title: String
    let fee: String
    let commission: String
    let period: String

    init(_ plan: [String: Any]) {
        let names = plan["name"] as? [String: Any]
        let primary = Language.isRTL() ? "ar" : "en"
        let fallback = Language.isRTL() ? "en" : "ar"
        let options: [String?] = [names?[primary] as? String, names?[fallback] as? String,
                                  plan["name"] as? String, plan["id"] as? String, plan["planId"] as? String]
        title = options.compactMap { $0 }.first { !$0.isEmpty } ?? "—"
        let interval = plan["billingInterval"] as? String ?? ""
        period = interval.isEmpty ? "—" : providerLocalizedBillingInterval(interval)
        func number(_ keys: [String]) -> NSNumber? {
            for key in keys {
                if let value = plan[key] as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
                   value.doubleValue.isFinite, value.doubleValue >= 0 { return value }
            }
            return nil
        }
        func isolated(_ value: String) -> String { "\u{2068}\(value)\u{2069}" }
        if let rate = number(["platformCommissionRate"]), rate.doubleValue <= 100 {
            commission = isolated(rate.stringValue + "%")
        } else { commission = "—" }
        if (plan["costType"] as? String)?.lowercased() == "percentage" {
            fee = number(["costValue"]).map { isolated($0.stringValue + "%") } ?? "—"
        } else if let amount = number(["priceAmount", "costValue"]),
                  let code = plan["currency"] as? String, !code.isEmpty {
            let currency = code.uppercased()
            let formatter = NumberFormatter()
            formatter.locale = Locale(identifier: Language.isRTL() ? "ar_QA" : "en_QA")
            formatter.numberStyle = .currencyISOCode
            formatter.currencyCode = currency
            formatter.maximumFractionDigits = max(formatter.maximumFractionDigits, 3)
            fee = isolated(formatter.string(from: amount) ?? currency + " " + amount.stringValue)
        } else { fee = "—" }
    }
}

// MARK: - Structured Findings & Rejection Taxonomy Models

private struct QuickFindingTemplate: Identifiable {
    let id: String
    let targetType: String
    let targetKey: String
    let titleAr: String
    let titleEn: String
    let descriptionAr: String
    let descriptionEn: String
    let remedyAr: String
    let remedyEn: String
    
    var localizedTitle: String {
        Language.isRTL() ? titleAr : titleEn
    }
    
    var localizedDescription: String {
        Language.isRTL() ? descriptionAr : descriptionEn
    }
    
    var localizedRemedy: String {
        Language.isRTL() ? remedyAr : remedyEn
    }
}

private struct RejectionTaxonomyItem: Identifiable {
    let code: String
    let titleAr: String
    let titleEn: String
    let descriptionAr: String
    let descriptionEn: String
    
    var id: String { code }
    
    var localizedTitle: String {
        Language.isRTL() ? titleAr : titleEn
    }
    
    var localizedDescription: String {
        Language.isRTL() ? descriptionAr : descriptionEn
    }
}

private let standardFindingTemplates: [QuickFindingTemplate] = [
    QuickFindingTemplate(
        id: "CLARITY_BLURRY_SCAN",
        targetType: "document",
        targetKey: "commercial_registration",
        titleAr: "المستند غير واضح أو مطموس",
        titleEn: "Document scan is blurry",
        descriptionAr: "المستند المرفوع غير واضح أو تظهر فيه أختام غير مقروءة تعذر التحقق منها رسميًا.",
        descriptionEn: "The uploaded document is blurry, cut off, or contains unreadable official stamps.",
        remedyAr: "يرجى إعادة رفع نسخة ممسوحة ضوئيًا واضحة لكامل الصفحة والأختام.",
        remedyEn: "Please upload a high-resolution scan showing full page and stamps clearly."
    ),
    QuickFindingTemplate(
        id: "EXPIRY_EXPIRED_DOCUMENT",
        targetType: "document",
        targetKey: "license",
        titleAr: "انتهاء صلاحية الرخصة أو السجل",
        titleEn: "Document or license has expired",
        descriptionAr: "تاريخ صلاحية المستند المرفوع منتهي ولا يمكن اعتماده لتفعيل المنشأة.",
        descriptionEn: "The validity date of the submitted document has passed and cannot be approved.",
        remedyAr: "يرجى تجديد الرخصة ورفع وثيقة التجديد سارية المفعول.",
        remedyEn: "Please renew the license with competent authority and upload the valid document."
    ),
    QuickFindingTemplate(
        id: "MISMATCH_NAME_OR_CR",
        targetType: "document",
        targetKey: "commercial_registration",
        titleAr: "عدم تطابق الاسم التجاري أو رقم السجل",
        titleEn: "Trade name or CR number mismatch",
        descriptionAr: "الاسم أو رقم السجل التجاري المدخل في بيانات الطلب لا يتطابق تمامًا مع الوثيقة الرسمية المرفقة.",
        descriptionEn: "The business trade name or CR number does not match the official document.",
        remedyAr: "يرجى تصحيح الاسم التجاري ورقم السجل ليتطابق مع السجل التجاري الرسمي.",
        remedyEn: "Please correct trade name and CR number to match your official registration."
    ),
    QuickFindingTemplate(
        id: "REGULATORY_MISSING_VET_CLEARANCE",
        targetType: "document",
        targetKey: "veterinary_health_clearance",
        titleAr: "شهادة المنشأة البيطرية غير مرفقة",
        titleEn: "Veterinary clearance missing",
        descriptionAr: "تتطلب خدمات الرعاية والعيادات البيطرية إرفاق ترخيص المنشأة البيطرية المعتمد من وزارة البلدية والبيئة.",
        descriptionEn: "Veterinary care services require a certified facility clearance from the Ministry.",
        remedyAr: "يرجى إرفاق ترخيص المنشأة البيطرية ساري المفعول لإتمام اعتماد القدرة البيطرية.",
        remedyEn: "Please upload your valid veterinary facility license to enable vet capabilities."
    ),
    QuickFindingTemplate(
        id: "REGULATORY_MISSING_PHARMACY_LICENSE",
        targetType: "document",
        targetKey: "pharmacy_license",
        titleAr: "ترخيص الصيدلية البيطرية مطلوب",
        titleEn: "Veterinary pharmacy license required",
        descriptionAr: "بيع وصرف الأدوية البيطرية يستلزم ترخيص صيدلية بيطرية معتمد من وزارة الصحة العامة.",
        descriptionEn: "Dispensing veterinary medicines requires a certified pharmacy license from MoPH.",
        remedyAr: "يرجى إرفاق رخصة الصيدلية البيطرية الصادرة من الجهة المختصة.",
        remedyEn: "Please attach the official veterinary pharmacy license issued by health authority."
    ),
    QuickFindingTemplate(
        id: "FINANCIAL_INVALID_IBAN",
        targetType: "field",
        targetKey: "bankIban",
        titleAr: "الحساب البنكي (IBAN) غير مطابق",
        titleEn: "Bank IBAN does not match",
        descriptionAr: "يجب أن يكون الحساب البنكي المخصص للتسويات باسم المنشأة أو المالك المسجل في السجل التجاري.",
        descriptionEn: "Bank account for settlements must be under company or registered owner's name.",
        remedyAr: "يرجى تحديث الآيبان البنكي أو إرفاق شهادة الحساب البنكي الرسمية.",
        remedyEn: "Please update the IBAN or provide an official bank certificate."
    ),
    QuickFindingTemplate(
        id: "IDENTITY_SIGNATORY_AUTHORITY",
        targetType: "document",
        targetKey: "establishment_card",
        titleAr: "بطاقة قيد المنشأة مطلوبة",
        titleEn: "Establishment card required",
        descriptionAr: "يرجى تقديم بطاقة قيد المنشأة للتأكد من صلاحية المفوض بالتوقيع والتعاقد.",
        descriptionEn: "Please provide establishment card to verify authorized signatory authority.",
        remedyAr: "يرجى رفع صورة من بطاقة قيد المنشأة سارية المفعول.",
        remedyEn: "Please upload a clear copy of valid establishment card."
    ),
]

private let standardRejectionTaxonomy: [RejectionTaxonomyItem] = [
    RejectionTaxonomyItem(
        code: "REGULATORY_NON_COMPLIANCE",
        titleAr: "مخالفة للاشتراطات التنظيمية",
        titleEn: "Regulatory non-compliance",
        descriptionAr: "الطلب أو النشاط المقدم لا يستوفي الشروط القانونية المنظمة لوزارة التجارة أو وزارة الصحة.",
        descriptionEn: "The application or activity does not meet statutory regulations of the relevant ministries."
    ),
    RejectionTaxonomyItem(
        code: "DOCUMENT_FRAUD_OR_ALTERATION",
        titleAr: "اشتباه في صحة المستندات",
        titleEn: "Document authenticity concern",
        descriptionAr: "تعذر التحقق من مصداقية الوثائق المرفقة أو ثبوت تعديل وتلاعب رقمي في الأختام.",
        descriptionEn: "Document authenticity could not be verified or digital tampering was detected."
    ),
    RejectionTaxonomyItem(
        code: "INELIGIBLE_BUSINESS_ACTIVITY",
        titleAr: "نشاط تجاري غير مؤهل",
        titleEn: "Ineligible business activity",
        descriptionAr: "طبيعة السلع أو الخدمات الممارسة خارج نطاق وأهلية منظومة بيور بيتس.",
        descriptionEn: "The business operations fall outside the eligibility scope of PurePets."
    ),
    RejectionTaxonomyItem(
        code: "PROHIBITED_GOODS_OR_SERVICES",
        titleAr: "سلع أو خدمات غير مصرح بها",
        titleEn: "Prohibited goods or services",
        descriptionAr: "يتضمن المتجر بيع حيوانات برية محظورة أو أدوية مقيدة دون ترخيص صيدلي معتمد.",
        descriptionEn: "Offering prohibited wildlife or restricted pharmaceuticals without proper licensing."
    ),
    RejectionTaxonomyItem(
        code: "IDENTITY_MISMATCH",
        titleAr: "عدم تطابق الهوية أو الملكية",
        titleEn: "Identity mismatch",
        descriptionAr: "بيانات مقدم الطلب لا تتوافق مع هوية المالك أو المفوض بالتوقيع في السجل الرسمي.",
        descriptionEn: "Applicant details do not match the registered owner or authorized signatory."
    ),
    RejectionTaxonomyItem(
        code: "POLICY_VIOLATION",
        titleAr: "مخالفة سياسات وقواعد المنصة",
        titleEn: "Platform policy violation",
        descriptionAr: "الطلب يخالف شروط الاستخدام أو سياسات النزاهة وحماية المستهلك المعتمدة.",
        descriptionEn: "The application violates PurePets terms of service or consumer protection standards."
    ),
    RejectionTaxonomyItem(
        code: "OTHER",
        titleAr: "أسباب أخرى",
        titleEn: "Other reasons",
        descriptionAr: "عدم استيفاء المعايير الفنية أو التشغيلية المطلوبة لاعتماد الشراكة.",
        descriptionEn: "Does not meet operational or technical standards required for partnership."
    ),
]

// An approval is a receipt, never a subscription command. Both review entry points and
// reopened files resolve the same profile before presenting the existing audited editor.
private struct MarketplaceSubscriptionHandoff<Details: View>: View {
    let application: PPProviderApplication
    let profileID: String
    var reviewerUID: String? = nil
    @ViewBuilder var details: ([String: Any]) -> Details
    @State private var actorUID = Auth.auth().currentUser?.uid ?? ""
    @State private var workspace: [String: Any]?
    @State private var loading = true
    @State private var requestID = UUID()
    @State private var showingDetail = false

    private var correctProfile: Bool {
        application.providerType == "marketplace" && !application.userId.isEmpty &&
            !application.userId.contains("/") && profileID == application.userId + "_marketplace" &&
            (application.profileId.isEmpty || application.profileId == profileID)
    }

    private var canRead: Bool {
        guard !actorUID.isEmpty, actorUID == Auth.auth().currentUser?.uid,
              reviewerUID == nil || reviewerUID == actorUID,
              let staff = PPStaffAuth.shared().cachedCurrentStaff else { return false }
        return staff.uid == actorUID && staff.isActive() && staff.hasGlobalScope() &&
            (staff.hasPermission("providers.view") || staff.hasPermission("providers.manage"))
    }

    private var partner: [String: Any]? {
        guard canRead, correctProfile, let partner = workspace?["partner"] as? [String: Any],
              partner["profileId"] as? String == profileID,
              partner["userId"] as? String == application.userId,
              partner["providerType"] as? String == "marketplace" else { return nil }
        return partner
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(Language.get("MarketReview_Title", alter: nil))
                    .font(AdminType.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                if correctProfile && canRead && !loading {
                    Button(action: refresh) {
                        Image(systemName: "arrow.clockwise").frame(width: 44, height: 44)
                    }.accessibilityLabel(Language.get("Refresh", alter: nil))
                }
            }
            if !correctProfile {
                Text(Language.get("Fin_RulesUnknown", alter: nil))
            } else if !canRead {
                Text(Language.get("PartnerSub_Permission", alter: nil))
            } else if loading {
                ProgressView().frame(maxWidth: .infinity)
                    .accessibilityLabel(Language.get("MarketReview_Loading", alter: nil))
            } else if let partner {
                details(partner)
                progress(partner)
                Divider()
                Button {
                    guard !showingDetail else { return }
                    guard self.partner != nil else { refresh(); return }
                    showingDetail = true
                } label: {
                    HStack(spacing: 12) {
                        Text(Language.get("MarketReview_Open", alter: nil))
                            .font(AdminType.calloutBold).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.forward").accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                }
                .buttonStyle(ProviderPressStyle())
                .accessibilityIdentifier("admin.providers.agreement")
            } else {
                Text(Language.get("MarketReview_LoadFailed", alter: nil))
            }
        }
        .font(AdminType.callout)
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .task(id: profileID) { if !showingDetail { refresh() } }
        .sheet(isPresented: $showingDetail, onDismiss: refresh) {
            if partner != nil {
                PPSSubscriptionDetailWrapper(profileId: profileID, actorUid: actorUID) { showingDetail = false }
                    .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
            } else {
                Text(Language.get("PartnerSub_Permission", alter: nil))
            }
        }
    }

    private func progress(_ partner: [String: Any]) -> some View {
        let status = partner["status"] as? String ?? ""
        let operation = partner["operationalStatus"] as? String ?? ""
        let statuses = ["active", "paused", "expired", "cancelled", "unmanaged"]
        let operations = ["active", "warning", "setup_required", "restricted", "suspended",
                          "reactivation_review", "offboarded", "paused", "disabled", "inactive"]
        let termKey = "PartnerSub_Status_" + (statuses.contains(status) ? status : "unavailable")
        let operationKey = "PartnerSub_Op_" + (operations.contains(operation) ? operation : "unknown")
        return VStack(alignment: .leading, spacing: 10) {
            statusRow("PartnerSub_Status", termKey)
            statusRow("PartnerSub_Operations", operationKey)
            if let hint = guidance(partner, status, operation) {
                Text(Language.get(hint, alter: nil)).font(AdminType.footnote)
                    .foregroundStyle(AdminCommandInk.secondary)
            }
        }
        .accessibilityIdentifier("admin.providers.marketplace.progress")
    }

    private func statusRow(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(Language.get(title, alter: nil)).font(AdminType.footnote).foregroundStyle(AdminCommandInk.secondary)
            Text(Language.get(value, alter: nil)).font(AdminType.calloutBold)
        }
        .accessibilityElement(children: .combine)
    }

    private func guidance(_ partner: [String: Any], _ status: String, _ operation: String) -> String? {
        switch partner["subscriptionEligibility"] as? String {
        case "account_ineligible": return "PartnerSub_AccountIneligible"
        case "account_unavailable": return "PartnerSub_PartnerUnavailable"
        case "approval_required": return "PartnerSub_ApprovalRequired"
        case "eligible": break
        default: return "MarketReview_Unverified"
        }
        let request = workspace?["subscriptionRequest"] as? [String: Any]
        let summary = partner["subscriptionRequest"] as? [String: Any]
        if request?["status"] as? String == "pending" || summary?["status"] as? String == "pending" {
            return "PartnerReq_Status_pending"
        }
        if status == "active" {
            return operation == "setup_required" ? "MarketReview_Setup" : nil
        }
        if ["unmanaged", "expired", "cancelled", "paused"].contains(status) {
            return "MarketReview_Inactive"
        }
        return "MarketReview_Unverified"
    }

    private func refresh() {
        let ticket = UUID()
        requestID = ticket
        workspace = nil
        guard correctProfile, canRead else { loading = false; return }
        loading = true
        PPProviderService.shared().fetchSubscriptionWorkspace(["profileId": profileID]) { reply, failure in
            deliverPartnerReply(reply, failure) { @MainActor response, error in
                guard ticket == requestID else { return }
                loading = false
                if error == nil, canRead { workspace = response }
            }
        }
    }
}

// MARK: - Provider Review Decision Modal Sheet

private struct ProviderReviewDecisionSheet: View {
    let application: PPProviderApplication
    @ObservedObject var viewModel: ProviderApplicationsViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var selectedDecision: String = ""
    @State private var notesText: String = ""
    @State private var selectedRejectionCode: String = "REGULATORY_NON_COMPLIANCE"
    @State private var selectedTemplateIds: Set<String> = []
    @State private var structuredFindings: [[String: Any]] = []
    @State private var isSubmitting = false
    @State private var reviewerUID = Auth.auth().currentUser?.uid ?? ""
    @State private var notesByDecision = [String: String]()
    @State private var lastReview: Data?
    @State private var requestID = UUID().uuidString.lowercased()
    @State private var retryNeeded = false
    @State private var marketplaceReceipt: String?

    private var unavailable: String? {
        guard PartnerReviewAccess.permits(reviewerUID) else { return Language.get("Fin_ReviewAccess", alter: nil) }
        guard let current = viewModel.applications.first(where: { $0.applicationID == application.applicationID }),
              current.version == application.version, current.status == application.status,
              current.userId == application.userId, current.providerType == application.providerType,
              PartnerReviewAccess.eligible(current) else { return Language.get("Fin_ReviewStale", alter: nil) }
        if selectedDecision == "approved" && !PartnerReviewAccess.evidenceReady(current) {
            return Language.get("Fin_EvidenceCheck", alter: nil)
        }
        return nil
    }

    private var tooLong: Bool { notesText.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count > 1000 }
    
    var body: some View {
        reviewContent
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("PPAdminCommandAuthorizationDidChangeNotification"))) { _ in
                if !PartnerReviewAccess.permits(reviewerUID) { dismiss() }
            }
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("UserManagerAuthStateDidChangeNotification"))) { _ in
                if !PartnerReviewAccess.permits(reviewerUID) { dismiss() }
            }
    }

    @ViewBuilder private var reviewContent: some View {
        if !PartnerReviewAccess.permits(reviewerUID) {
            Text(Language.get("Fin_ReviewAccess", alter: nil))
        } else if let marketplaceReceipt {
            VStack(spacing: 0) {
                AdminSovereignNavigationBar(
                    title: Language.get("MarketReview_Approved", alter: nil),
                    isModal: true, showsTopFade: false, onBack: { dismiss() }
                ) { EmptyView() }
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(ProviderApplicationsViewModel.resolveDisplayName(for: application))
                            .font(AdminType.title2).accessibilityAddTraits(.isHeader)
                        MarketplaceSubscriptionHandoff(application: application, profileID: marketplaceReceipt,
                                                       reviewerUID: reviewerUID) { _ in EmptyView() }
                    }
                    .padding(AdminSpacing.screenMargin)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                }
            }
            .background(AdminSurface.background)
            .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
            .environment(\.locale, Locale(identifier: Language.isRTL() ? "ar_QA" : "en_QA"))
        } else {
            decisionForm
        }
    }

    private var decisionForm: some View {
        VStack(spacing: 0) {
            AdminSovereignNavigationBar(
                title: Language.get("Providers_Decision_NavTitle", alter: nil),
                isModal: true, showsTopFade: false,
                onBack: { if !isSubmitting { dismiss() } }
            ) { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(ProviderApplicationsViewModel.resolveDisplayName(for: application))
                            .font(AdminType.title2)
                            .accessibilityAddTraits(.isHeader)
                        Text(providerFileTypeName(application.providerType) + " · " + ProviderTheme.tone(for: application.status).text)
                            .font(AdminType.callout).foregroundStyle(AdminCommandInk.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    decisionOptions
                    selectionDetails
                    reviewNotes
                    if let unavailable {
                        Text(unavailable).font(AdminType.callout).accessibilityAddTraits(.isHeader)
                    } else if tooLong {
                        Text(Language.get("Fin_ReviewLength", alter: nil))
                            .font(AdminType.callout).foregroundStyle(AdminSurface.crimson)
                    } else if retryNeeded {
                        Text(Language.get("Fin_ReviewRetry", alter: nil))
                            .font(AdminType.callout).accessibilityAddTraits(.isHeader)
                    }
                    if dynamicTypeSize.isAccessibilitySize { confirmReview }
                }
                .disabled(isSubmitting)
                .padding(AdminSpacing.screenMargin)
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !dynamicTypeSize.isAccessibilitySize {
                    confirmReview
                        .padding(.horizontal, AdminSpacing.screenMargin)
                        .padding(.vertical, 12)
                        .frame(maxWidth: 640)
                        .frame(maxWidth: .infinity)
                        .background(AdminSurface.surface)
                        .overlay(alignment: .top) { Divider() }
                }
            }
        }
        .foregroundStyle(AdminSurface.primaryText)
        .background(AdminSurface.background.ignoresSafeArea())
        .privacySensitive()
        .interactiveDismissDisabled(isSubmitting)
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .environment(\.locale, Locale(identifier: Language.isRTL() ? "ar_QA" : "en_QA"))
    }

    private var decisionOptions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Language.get("Providers_Decision_Title", alter: nil))
                .font(AdminType.headline).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                decisionOption("approved", key: "Approve")
                Divider()
                decisionOption("under_review", key: "UnderReview")
                Divider()
                decisionOption("changes_requested", key: "ChangesRequested")
                Divider()
                decisionOption("rejected", key: "Reject")
            }
            .padding(.horizontal, 16)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private func decisionOption(_ id: String, key: String) -> some View {
        let selected = selectedDecision == id
        let title = Language.get("Providers_\(key)_Option", alter: nil)
        let detail = Language.get("Providers_\(key)_Desc", alter: nil)
        return Button {
            guard !selected, !isSubmitting else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                if !selectedDecision.isEmpty {
                    notesByDecision[selectedDecision] = notesText
                    notesText = notesByDecision[id] ?? ""
                }
                selectedDecision = id
                retryNeeded = false
            }
        } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(AdminType.calloutBold)
                    Text(detail).font(AdminType.footnote).foregroundStyle(AdminCommandInk.secondary)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? AdminSurface.primary : AdminCommandInk.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 12)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(ProviderPressStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("admin.providers.review.\(id)")
    }

    @ViewBuilder private var selectionDetails: some View {
        if selectedDecision == "changes_requested" || selectedDecision == "rejected" {
            let needsChanges = selectedDecision == "changes_requested"
            VStack(alignment: .leading, spacing: 10) {
                Text(Language.get(needsChanges ? "Providers_QuickFindings_Title" : "Providers_RejectionTaxonomy_Title", alter: nil))
                    .font(AdminType.headline).accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) {
                    if needsChanges {
                        ForEach(standardFindingTemplates) { item in
                            if item.id != standardFindingTemplates.first?.id { Divider() }
                            reason(item.localizedTitle, selected: selectedTemplateIds.contains(item.id)) {
                                applyFindingTemplate(item)
                            }
                        }
                    } else {
                        ForEach(standardRejectionTaxonomy) { item in
                            if item.id != standardRejectionTaxonomy.first?.id { Divider() }
                            reason(item.localizedTitle, selected: selectedRejectionCode == item.code) {
                                applyRejectionTaxonomy(item)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16))
            }
        }
    }

    private func reason(_ label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(label).font(AdminType.callout)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if selected {
                    Image(systemName: "checkmark").foregroundStyle(AdminSurface.primary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, 9).frame(minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(ProviderPressStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var reviewNotes: some View {
        let required = selectedDecision == "rejected" || selectedDecision == "changes_requested"
        let label = Language.get(required ? "ProviderFile_ReasonRequired" : "ReviewNotes", alter: nil)
        let count = notesText.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count
        return VStack(alignment: .leading, spacing: 8) {
            Text(label).font(AdminType.headline).accessibilityAddTraits(.isHeader)
            TextEditor(text: $notesText)
                .font(AdminType.callout)
                .scrollContentBackground(.hidden)
                .accessibilityLabel(label)
                .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 200 : 116)
                .padding(10)
                .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 14))
            Text(verbatim: "\(count.formatted()) / \(1000.formatted())")
                .font(AdminType.footnote).monospacedDigit()
                .foregroundStyle(tooLong ? AdminSurface.crimson : AdminCommandInk.secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private var confirmReview: some View {
        let allowed = !selectedDecision.isEmpty && unavailable == nil && !tooLong
        return Button {
            guard allowed, !isSubmitting else { return }
            submitDecision()
        } label: {
            HStack(spacing: 8) {
                if isSubmitting { ProgressView().tint(.white).accessibilityHidden(true) }
                Text(Language.get(isSubmitting ? "Providers_ApplicationDetail_Saving" : "ConfirmDecision", alter: nil))
                    .font(AdminType.headline).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(allowed || isSubmitting ? Color.white : AdminCommandInk.secondary)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(allowed || isSubmitting ? (selectedDecision == "rejected" ? AdminSurface.crimson : AdminSurface.primary) : AdminSurface.control,
                        in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(ProviderPressStyle())
        .disabled(!allowed || isSubmitting)
        .accessibilityIdentifier("admin.providers.confirmReview")
    }

    private func applyFindingTemplate(_ template: QuickFindingTemplate) {
        UISelectionFeedbackGenerator().selectionChanged()
        if selectedTemplateIds.contains(template.id) {
            selectedTemplateIds.remove(template.id)
            structuredFindings.removeAll { ($0["id"] as? String) == template.id }
            // Only remove our own untouched paragraph. Edited text belongs to the reviewer.
            let block = "\(template.localizedTitle):\n- \(template.localizedDescription)\n- \(template.localizedRemedy)"
            var paragraphs = notesText.components(separatedBy: "\n\n")
            if let index = paragraphs.lastIndex(of: block) {
                paragraphs.remove(at: index)
                notesText = paragraphs.joined(separator: "\n\n")
            }
        } else {
            selectedTemplateIds.insert(template.id)
            let findingDict: [String: Any] = [
                "id": template.id,
                "targetType": template.targetType,
                "targetKey": template.targetKey,
                "severity": "blocking",
                "title": template.localizedTitle,
                "description": template.localizedDescription,
                "suggestedRemedy": template.localizedRemedy,
                "resolved": false,
                "createdAt": ISO8601DateFormatter().string(from: Date())
            ]
            structuredFindings.append(findingDict)
            let bullet = "\(template.localizedTitle):\n- \(template.localizedDescription)\n- \(template.localizedRemedy)"
            if notesText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                notesText = bullet
            } else {
                notesText += "\n\n\(bullet)"
            }
        }
    }
    
    private func applyRejectionTaxonomy(_ item: RejectionTaxonomyItem) {
        UISelectionFeedbackGenerator().selectionChanged()
        selectedRejectionCode = item.code
        let textToSet = "\(item.localizedTitle): \(item.localizedDescription)"
        var paragraphs = notesText.components(separatedBy: "\n\n")
        if notesText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            notesText = textToSet
        } else if let first = paragraphs.first, standardRejectionTaxonomy.contains(where: {
            first == "\($0.localizedTitle): \($0.localizedDescription)"
        }) {
            paragraphs[0] = textToSet
            notesText = paragraphs.joined(separator: "\n\n")
        }
    }
    
    private func submitDecision() {
        guard !isSubmitting, unavailable == nil, !tooLong,
              ["approved", "under_review", "changes_requested", "rejected"].contains(selectedDecision) else { return }
        let trimmed = notesText.trimmingCharacters(in: .whitespacesAndNewlines)
        if selectedDecision == "rejected" && trimmed.isEmpty {
            PPAlertHelper.showWarning(in: nil, title: Language.get("Attention", alter: "تنبيه"), subtitle: Language.get("Providers_RejectReasonRequired", alter: "يرجى كتابة سبب الرفض لتوضيحه لمقدم الطلب."))
            return
        }
        if selectedDecision == "changes_requested" && trimmed.isEmpty {
            PPAlertHelper.showWarning(in: nil, title: Language.get("Attention", alter: "تنبيه"), subtitle: Language.get("Providers_ChangesReasonRequired", alter: "يرجى كتابة الملاحظات والتعديلات المطلوبة لمقدم الطلب."))
            return
        }
        
        let currentVersion = NSNumber(value: application.version)
        let code = selectedDecision == "rejected" ? selectedRejectionCode : nil
        let findings = selectedDecision == "changes_requested" && !structuredFindings.isEmpty ? structuredFindings : nil
        let intent: [String: Any] = ["actor": reviewerUID, "applicationId": application.applicationID,
            "version": currentVersion, "decision": selectedDecision, "notes": trimmed,
            "code": code ?? "", "findings": findings ?? []]
        guard let fingerprint = try? JSONSerialization.data(withJSONObject: intent, options: [.sortedKeys]) else {
            retryNeeded = true
            return
        }
        if lastReview != fingerprint {
            requestID = UUID().uuidString.lowercased()
            lastReview = fingerprint
        }
        retryNeeded = false
        isSubmitting = true
        let approvingMarketplace = selectedDecision == "approved" && application.providerType == "marketplace"
        viewModel.submitReview(
            appID: application.applicationID, decision: selectedDecision, notes: trimmed,
            rejectionCode: code, reviewFindings: findings, expectedVersion: currentVersion, idempotencyKey: requestID
        ) { success, confirmedProfile in
            isSubmitting = false
            guard success else { retryNeeded = true; return }
            guard approvingMarketplace else { dismiss(); return }
            // A confirmed decision must never be submitted again to repair a missing profile.
            marketplaceReceipt = confirmedProfile ?? ""
        }
    }
}

// MARK: - Document Inspection & Verification Sheet

private struct PPDocumentInspectionSheet: View {
    let application: PPProviderApplication
    let documentItem: PPDocumentInspectionItem
    @ObservedObject var viewModel: ProviderApplicationsViewModel
    @Environment(\.dismiss) private var dismiss
    
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var currentZoom: CGFloat = 1.0
    @State private var pinchStart: CGFloat?
    @State private var rotationAngle: Double = 0.0
    @State private var activeDecisionMode: DecisionMode? = nil
    @State private var findingText: String = ""
    @State private var changesDraft = ""
    @State private var rejectionDraft = ""
    @State private var expiryDate = Date()
    @State private var hasExpiry = false
    @State private var reviewerUID = Auth.auth().currentUser?.uid ?? ""

    private var canDecide: Bool {
        guard PartnerReviewAccess.permits(reviewerUID), PartnerReviewAccess.eligible(application),
              let current = viewModel.applications.first(where: { $0.applicationID == application.applicationID }),
              PartnerReviewAccess.eligible(current), current.status == application.status,
              current.providerType == application.providerType, current.userId == application.userId,
              current.version == documentItem.applicationVersion, current.profileId == application.profileId,
              let record = current.documents[documentItem.type] as? [String: Any] else { return false }
        return record["documentId"] as? String == documentItem.documentID &&
            record["type"] as? String == documentItem.type && record["status"] as? String == documentItem.status &&
            record["fileUrl"] as? String == documentItem.fileUrl &&
            ["uploaded", "under_review", "verified"].contains(documentItem.status)
    }
    @State private var isSubmitting = false
    @State private var errorMessage: String? = nil
    
    private enum DecisionMode: Equatable {
        case verify
        case requestChanges
        case reject
    }
    
    var body: some View {
        NavigationView {
            ZStack {
                AdminSurface.background.ignoresSafeArea()
                
                GeometryReader { bounds in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(ProviderApplicationsViewModel.resolveDisplayName(for: application))
                                    .font(AdminType.headline)
                                    .accessibilityAddTraits(.isHeader)
                                if !documentItem.fileName.isEmpty {
                                    Text(verbatim: documentItem.fileName)
                                        .font(AdminType.footnote)
                                        .foregroundStyle(AdminCommandInk.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .padding(.horizontal, 16)
                            if isImageURL(documentItem.fileUrl) {
                                documentPreview(height: max(280, min(520, bounds.size.height * 0.50)))
                                inspectionToolbar
                            } else {
                                documentFallbackPreview
                                    .padding(.horizontal, AdminSpacing.screenMargin)
                            }
                            documentMetadataCallout
                            if canDecide || isSubmitting {
                                decisionActionDock.disabled(isSubmitting)
                            } else if activeDecisionMode != nil || !["changes_required", "rejected", "verified"].contains(documentItem.status) {
                                Text(Language.get(PartnerReviewAccess.permits(reviewerUID) ? "Fin_ReviewStale" : "Fin_ReviewAccess", alter: nil))
                                    .font(AdminType.footnote).padding(.horizontal)
                            }
                        }
                        .padding(.vertical, 14)
                        .frame(maxWidth: 760, alignment: .leading)
                        .frame(maxWidth: .infinity)
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
            }
            .navigationTitle(documentItem.localizedTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Language.get("Close", alter: "إغلاق")) {
                        dismiss()
                    }
                    .disabled(isSubmitting)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if let url = originalURL, isImageURL(documentItem.fileUrl) {
                        Link(destination: url) {
                            Image(systemName: "arrow.up.right.square")
                                .accessibilityLabel(Language.get("Providers_Doc_OpenExternal", alter: "فتح المستند"))
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(AdminSurface.primary)
                        }
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
        .privacySensitive()
        .interactiveDismissDisabled(isSubmitting)
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .environment(\.locale, Locale(identifier: Language.isRTL() ? "ar_QA" : "en_QA"))
        .alert(isPresented: Binding(get: { errorMessage != nil }, set: { _ in errorMessage = nil })) {
            Alert(
                title: Text(Language.get("Notice", alter: "تنبيه")),
                message: Text(errorMessage ?? ""),
                dismissButton: .default(Text(Language.get("OK", alter: "حسنًا")))
            )
        }
    }
    
    private var originalURL: URL? {
        guard PartnerReviewAccess.canReadFile(reviewerUID),
              let url = URL(string: documentItem.fileUrl), url.host != nil,
              ["https", "http"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }

    private func documentPreview(height: CGFloat) -> some View {
        GeometryReader { size in
            let turned = rotationAngle == 90 || rotationAngle == 270
            let width = size.size.width * currentZoom
            let extent = height * currentZoom
            ScrollView([.horizontal, .vertical]) {
                AdminRemoteImage(url: originalURL, contentMode: .fit) {
                    documentFallbackPreview
                }
                .frame(width: turned ? extent : width, height: turned ? width : extent)
                .rotationEffect(.degrees(rotationAngle))
                .frame(width: width, height: extent)
                .frame(minWidth: size.size.width, minHeight: height)
                .simultaneousGesture(MagnificationGesture()
                    .onChanged { factor in
                        if pinchStart == nil { pinchStart = currentZoom }
                        currentZoom = min(4, max(1, (pinchStart ?? 1) * factor))
                    }
                    .onEnded { _ in pinchStart = nil })
            }
        }
        .frame(height: height)
        .background(AdminSurface.surface)
    }

    private var inspectionToolbar: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                    rotationAngle = (rotationAngle + 90).truncatingRemainder(dividingBy: 360)
                }
            } label: {
                Label(Language.get("Rotate", alter: nil), systemImage: "rotate.right")
                    .frame(minHeight: 44)
            }
            .accessibilityValue(Text(verbatim: "\(Int(rotationAngle))°"))
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                    currentZoom = currentZoom == 1 ? 2 : 1
                }
            } label: {
                Label(Language.get(currentZoom > 1 ? "ResetZoom" : "Zoom", alter: nil),
                      systemImage: currentZoom > 1 ? "minus.magnifyingglass" : "plus.magnifyingglass")
                    .frame(minHeight: 44)
            }
            .accessibilityValue(Text(verbatim: "\(Int(currentZoom * 100))%"))
        }
        .font(AdminType.calloutBold)
        .foregroundStyle(AdminSurface.primary)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, AdminSpacing.screenMargin)
    }

    private var documentFallbackPreview: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let url = originalURL {
                Text(Language.get("ProviderFile_DocUnavailable", alter: nil))
                    .font(AdminType.callout)
                    .foregroundStyle(AdminCommandInk.secondary)
                Link(destination: url) {
                    Label(Language.get("Providers_Doc_OpenExternal", alter: nil), systemImage: "arrow.up.right.square")
                        .font(AdminType.calloutBold)
                        .frame(minHeight: 44)
                }
                .foregroundStyle(AdminSurface.primary)
            } else {
                Text(Language.get("Providers_Doc_NoUrl", alter: nil)).font(AdminType.callout)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder private var documentMetadataCallout: some View {
        let status = documentItem.status.lowercased()
        if ["verified", "changes_required", "rejected"].contains(status) {
            let key = status == "verified" ? "Providers_Doc_VerifiedBanner"
                : status == "changes_required" ? "Providers_Doc_ChangesBanner" : "Providers_Doc_RejectedBanner"
            VStack(alignment: .leading, spacing: 6) {
                Text(Language.get(key, alter: nil)).font(AdminType.headline).accessibilityAddTraits(.isHeader)
                if status == "verified" {
                    if let expiry = documentItem.expiryDate, !expiry.isEmpty {
                        Text(Language.get("Expires", alter: nil) + " " + String(expiry.prefix(10)))
                            .font(AdminType.callout)
                    }
                    if let stamp = documentItem.checksum, !stamp.isEmpty {
                        DisclosureGroup(Language.get("Providers_Doc_StampLabel", alter: nil)) {
                            Text(verbatim: stamp)
                                .font(.system(.footnote, design: .monospaced))
                                .textSelection(.enabled)
                                .environment(\.layoutDirection, .leftToRight)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(AdminType.callout).frame(minHeight: 44)
                    }
                } else if let finding = documentItem.reviewFinding, !finding.isEmpty {
                    Text(finding).font(AdminType.callout)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, AdminSpacing.screenMargin)
        }
    }

    private func actionTitle(_ mode: DecisionMode) -> String {
        switch mode {
        case .verify: return Language.get("ProviderFile_VerifyDocument", alter: nil)
        case .requestChanges: return Language.get("RequestChanges", alter: nil)
        case .reject: return Language.get("Reject", alter: nil)
        }
    }

    private func documentAction(_ mode: DecisionMode) -> some View {
        Button {
            guard canDecide, !isSubmitting else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            findingText = mode == .reject ? rejectionDraft : changesDraft
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) { activeDecisionMode = mode }
        } label: {
            HStack(spacing: 10) {
                Text(actionTitle(mode))
                    .font(AdminType.calloutBold)
                    .foregroundStyle(mode == .reject ? AdminSurface.crimson : AdminSurface.primaryText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward").font(.footnote)
                    .foregroundStyle(AdminCommandInk.secondary).accessibilityHidden(true)
            }
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(ProviderPressStyle())
    }

    private func findingEditor(_ mode: DecisionMode) -> some View {
        let rejecting = mode == .reject
        let label = Language.get(rejecting ? "Providers_Doc_RejectionRequired" : "Providers_Doc_FindingRequired", alter: nil)
        let reasons = rejecting ? quickDocRejectionChips : quickDocFindingChips
        return VStack(alignment: .leading, spacing: 8) {
            Text(label).font(AdminType.calloutBold)
            TextField(Language.get(rejecting ? "Providers_Doc_RejectionPlaceholder" : "Providers_Doc_FindingPlaceholder", alter: nil),
                      text: $findingText, axis: .vertical)
                .lineLimit(2...8)
                .font(AdminType.callout)
                .accessibilityLabel(label)
                .padding(12)
                .background(AdminSurface.background, in: RoundedRectangle(cornerRadius: 12))
            Menu {
                ForEach(reasons, id: \.self) { suggestion in
                    Button(suggestion) {
                        if findingText.isEmpty || reasons.contains(findingText) {
                            findingText = suggestion
                        } else if !findingText.components(separatedBy: "\n").contains(suggestion) {
                            findingText += "\n" + suggestion
                        }
                    }
                }
            } label: {
                Label(Language.get("Providers_QuickFindings_Title", alter: nil), systemImage: "text.badge.plus")
                    .font(AdminType.calloutBold)
                    .frame(minHeight: 44)
            }
            if findingText.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count > 1000 {
                Text(Language.get("Fin_ReviewLength", alter: nil))
                    .font(AdminType.footnote).foregroundStyle(AdminSurface.crimson)
            }
        }
    }

    private var decisionActionDock: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let mode = activeDecisionMode {
                VStack(alignment: .leading, spacing: 12) {
                    if mode == .verify {
                        Toggle(Language.get("Fin_EvidenceExpiry", alter: nil), isOn: $hasExpiry)
                        if hasExpiry {
                            DatePicker(Language.get("Providers_Doc_ExpiryTitle", alter: nil), selection: $expiryDate,
                                       in: Calendar.current.startOfDay(for: Date())..., displayedComponents: .date)
                                .datePickerStyle(.compact)
                        }
                    } else {
                        findingEditor(mode)
                    }
                    Button { submitDecision(for: mode) } label: {
                        HStack(spacing: 8) {
                            if isSubmitting { ProgressView().tint(.white).accessibilityHidden(true) }
                            Text(isSubmitting ? Language.get("Providers_ApplicationDetail_Saving", alter: nil) : actionTitle(mode))
                                .font(AdminType.headline).fixedSize(horizontal: false, vertical: true)
                        }
                        .foregroundStyle(Color.white)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(mode == .reject ? AdminSurface.crimson : AdminSurface.primary,
                                    in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(ProviderPressStyle())
                    .accessibilityIdentifier("admin.providers.document.confirm")
                    Button {
                        if mode == .reject { rejectionDraft = findingText }
                        if mode == .requestChanges { changesDraft = findingText }
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) { activeDecisionMode = nil }
                    } label: {
                        Text(Language.get("Cancel", alter: nil)).frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
                .padding(.top, 16)
                .padding(.bottom, 6)
            } else {
                if documentItem.status != "verified" {
                    documentAction(.verify)
                    Divider()
                }
                documentAction(.requestChanges)
                if documentItem.status != "verified" {
                    Divider()
                    documentAction(.reject)
                }
            }
        }
        .padding(.horizontal, 16)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, AdminSpacing.screenMargin)
    }

    private func isImageURL(_ urlString: String) -> Bool {
        let lower = urlString.lowercased()
        return lower.contains(".png") || lower.contains(".jpg") || lower.contains(".jpeg") || lower.contains(".webp")
    }
    
    private var quickDocFindingChips: [String] {
        [
            Language.get("Providers_DocChip_Blurry", alter: "الصورة غير واضحة أو مطموسة الأختام"),
            Language.get("Providers_DocChip_Expired", alter: "صلاحية الترخيص منتهية ويلزم تجديدها"),
            Language.get("Providers_DocChip_Mismatch", alter: "الاسم أو رقم السجل لا يطابق بيانات النموذج"),
            Language.get("Providers_DocChip_Incomplete", alter: "الملف ناقص صفحات أو توقيعات رسمية")
        ]
    }
    
    private var quickDocRejectionChips: [String] {
        [
            Language.get("Providers_DocRejectChip_Tampered", alter: "اشتباه في صحة أو تزوير المستند والأختام"),
            Language.get("Providers_DocRejectChip_Ineligible", alter: "ترخيص غير صالح أو غير معتمد لنشاط المنصة"),
            Language.get("Providers_DocRejectChip_IdentityMismatch", alter: "عدم تطابق هوية المالك أو المفوض بالتوقيع"),
            Language.get("Providers_DocRejectChip_InvalidAuthority", alter: "جهة إصدار الترخيص غير معترف بها رسميًا")
        ]
    }
    
    private func submitDecision(for mode: DecisionMode) {
        let decision: String
        var finding: String? = nil
        var expiryISO: String? = nil
        
        switch mode {
        case .verify:
            decision = "verified"
            if hasExpiry {
                guard let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: expiryDate)) else { return }
                expiryISO = ISO8601DateFormatter().string(from: tomorrow)
            }
        case .requestChanges:
            decision = "changes_required"
            let cleanFinding = findingText.trimmingCharacters(in: .whitespacesAndNewlines)
            if cleanFinding.isEmpty {
                errorMessage = Language.get("Providers_Doc_FindingError", alter: "يجب كتابة سبب أو ملاحظة طلب التعديل للمزود.")
                return
            }
            finding = cleanFinding
        case .reject:
            decision = "rejected"
            let cleanFinding = findingText.trimmingCharacters(in: .whitespacesAndNewlines)
            if cleanFinding.isEmpty {
                errorMessage = Language.get("Providers_Doc_RejectError", alter: "يجب كتابة سبب رفض المستند للمزود.")
                return
            }
            finding = cleanFinding
        }
        
        guard canDecide, !isSubmitting, activeDecisionMode == mode,
              documentItem.status != "verified" || mode == .requestChanges,
              !application.applicationID.isEmpty else { return }
        guard (finding?.utf16.count ?? 0) <= 1000 else {
            errorMessage = Language.get("Fin_ReviewLength", alter: nil)
            return
        }
        isSubmitting = true
        let appId = application.applicationID
        let version = documentItem.applicationVersion
        let documentID = documentItem.documentID
        let type = documentItem.type
        PPProviderService.shared().reviewApplicationDocument(
            appId,
            documentType: type,
            documentID: documentID,
            expectedVersion: NSNumber(value: version),
            decision: decision,
            finding: finding,
            expiryDate: expiryISO
        ) { result, error in
            let confirmed = error == nil && result?["ok"] as? Bool == true &&
                result?["applicationId"] as? String == appId && result?["documentId"] as? String == documentID &&
                result?["documentType"] as? String == type && result?["decision"] as? String == decision &&
                result?["version"] as? Int == version + 1
            DispatchQueue.main.async {
                isSubmitting = false
                guard PartnerReviewAccess.permits(reviewerUID) else { dismiss(); return }
                viewModel.fetch()
                guard confirmed else {
                    errorMessage = Language.get("Fin_EvidenceRetry", alter: nil)
                    return
                }
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                dismiss()
            }
        }
    }
}

// MARK: - Press Style

private struct ProviderPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1.0)
            .opacity(configuration.isPressed ? 0.85 : 1.0)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: configuration.isPressed)
    }
}

// MARK: - Hosting Controller Bridges

@objc public final class PPProviderApplicationsHostingController: UIViewController {
    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppBackground
        extendedLayoutIncludesOpaqueBars = true
        edgesForExtendedLayout = .all
        
        let host = UIHostingController(rootView: AdminProvidersView(initialTab: .applications) { [weak self] in
            guard let self = self else {
                PPAdminNavigationFallback.popOrDismiss()
                return
            }
            PPAdminNavigationFallback.popOrDismiss(from: self)
        })
        host.view.backgroundColor = .clear
        host.extendedLayoutIncludesOpaqueBars = true
        host.edgesForExtendedLayout = .all
        
        addChild(host)
        view.addSubview(host.view)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        host.didMove(toParent: self)
    }
    
    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
    }
}

@objc public final class PPProviderFeaturesHostingController: UIViewController {
    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppBackground
        extendedLayoutIncludesOpaqueBars = true
        edgesForExtendedLayout = .all

        let host = UIHostingController(rootView: AdminProvidersView(initialTab: .features) { [weak self] in
            guard let self = self else {
                PPAdminNavigationFallback.popOrDismiss()
                return
            }
            PPAdminNavigationFallback.popOrDismiss(from: self)
        })
        host.view.backgroundColor = .clear
        host.extendedLayoutIncludesOpaqueBars = true
        host.edgesForExtendedLayout = .all

        addChild(host)
        view.addSubview(host.view)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        host.didMove(toParent: self)
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
    }
}

// MARK: - Official delivery access review (server-authoritative)
private struct AccessReviewSendablePayload: @unchecked Sendable {
    let dict: [String: Any]
}
private struct AdminDeliveryReviewerPresentation: Identifiable { let id: String }

// Classify errors without exposing applicant identifiers, tokens, or raw server messages.
private enum AccessReviewFailure {
    static let domain = "AccessReview"
    static let session = NSError(domain: domain, code: 10, userInfo: nil)
    static let permission = NSError(domain: domain, code: 11, userInfo: nil)

    static func isUnauthenticated(_ error: NSError) -> Bool {
        (error.domain == FunctionsErrorDomain || error.domain == "com.firebase.functions")
            && error.code == FunctionsErrorCode.unauthenticated.rawValue
    }

    static func key(for error: NSError, decision: Bool = false) -> String {
        if error.domain == domain {
            switch error.code {
            case 10: return "sessionError"
            case 11: return "permissionError"
            case 1, 3, 4: return decision ? "decisionError" : "responseError"
            case 5: return "staleError"
            case 12: return "approvalFleetError"
            default: return "responseError"
            }
        }
        if error.domain == "PPStaffSessionVerificationError" {
            return error.code == 1 ? "appCheckError" : "sessionError"
        }
        if error.domain == "FIRAuthErrorDomain" {
            return error.code == 17020 ? "connectionError" : "sessionError"
        }
        if error.domain == NSURLErrorDomain { return decision ? "decisionError" : "connectionError" }
        if error.domain == FunctionsErrorDomain || error.domain == "com.firebase.functions" || error.domain == "FIRFirestoreErrorDomain" {
            switch error.code {
            case FunctionsErrorCode.unauthenticated.rawValue: return "sessionError"
            case FunctionsErrorCode.permissionDenied.rawValue: return "permissionError"
            case FunctionsErrorCode.notFound.rawValue: return decision ? "staleError" : "serviceError"
            case FunctionsErrorCode.aborted.rawValue:
                return decision ? "decisionConflictError" : "serviceError"
            case FunctionsErrorCode.failedPrecondition.rawValue:
                guard decision else { return "serviceError" }
                let details = error.userInfo[FunctionsErrorDetailsKey] as? [String: Any]
                switch details?["domainCode"] as? String {
                case "DELIVERY_DRIVER_TARGET_REGISTRATION_REQUIRED": return "approvalRegistrationError"
                case "DELIVERY_DRIVER_TARGET_ACCOUNT_INACTIVE": return "approvalEligibilityError"
                case "PRO_ACCESS_APPLICANT_INACTIVE": return "approvalApplicantError"
                case "PRO_ACCESS_OFFICIAL_FLEET_UNAVAILABLE": return "approvalFleetError"
                case "DELIVERY_WORKFORCE_GRANT_REQUIRED": return "approvalStaffGrantError"
                default: break
                }
                // Match only known contract messages; never display arbitrary server text.
                switch error.localizedDescription {
                case "Active applicant and fleet required.": return "approvalEligibilityError"
                case "Delivery company is not active.", "Delivery company is deleted.", "Delivery company is not available.", "Use the canonical official fleet for workforce drivers.": return "approvalFleetError"
                default: return "decisionPreconditionError"
                }
            case FunctionsErrorCode.unavailable.rawValue, FunctionsErrorCode.deadlineExceeded.rawValue,
                 FunctionsErrorCode.resourceExhausted.rawValue:
                return decision ? "decisionError" : "connectionError"
            default: break
            }
        }
        return decision ? "decisionError" : "error"
    }
}
private struct AdminDeliveryAccessRow: Identifiable {
    let id: String, status: String, country: String, city: String, transport: String, reason: String, responseNote: String
    let revision: Int
    let companyId: String?, approvalRevision: Int?
    let canResumeApproval: Bool
    init(_ row: [String: Any]) throws {
        guard let uid = row["uid"] as? String, !uid.isEmpty, let state = row["status"] as? String,
              ["SUBMITTED","UNDER_REVIEW","INFORMATION_REQUIRED","PROVISIONING","ACTIVE","REJECTED"].contains(state),
              let rev = row["revision"] as? Int, rev > 0, let form = row["form"] as? [String: Any],
              let c = form["country"] as? String, let town = form["city"] as? String, let mode = form["transport"] as? String else { throw NSError(domain: "AccessReview", code: 1) }
        let coverage: [String]
        if let raw = form["cities"] {
            guard let cities = raw as? [String], (1...10).contains(cities.count), cities.first == town,
                  cities.allSatisfy({ !$0.isEmpty && $0.count <= 100 }) else { throw NSError(domain: "AccessReview", code: 3) }
            coverage = cities
        } else { coverage = [town] }
        id = uid; status = state; revision = rev; country = c; city = coverage.joined(separator: " · "); transport = mode; reason = row["reason"] as? String ?? ""
        responseNote = row["responseNote"] as? String ?? ""
        companyId = row["companyId"] as? String; approvalRevision = row["approvalRevision"] as? Int; canResumeApproval = row["canResumeApproval"] as? Bool ?? false
    }
    var actions: [String] {
        switch status {
        case "SUBMITTED": return ["START_REVIEW","REQUEST_INFO","REJECT","APPROVE"]
        case "UNDER_REVIEW": return ["REQUEST_INFO","REJECT","APPROVE"]
        case "INFORMATION_REQUIRED": return ["START_REVIEW","REQUEST_INFO","REJECT","APPROVE"]
        case "PROVISIONING": return canResumeApproval && approvalRevision != nil && companyId != nil ? ["APPROVE"] : []
        default: return []
        }
    }
    func command(_ action: String, reason: String) throws -> [String: Any] {
        guard actions.contains(action), reason.count <= 500, !["REQUEST_INFO","REJECT"].contains(action) || !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw NSError(domain: "AccessReview", code: 2) }
        var payload: [String: Any] = ["uid": id, "action": action, "expectedRevision": status == "PROVISIONING" ? (approvalRevision ?? 0) : revision]
        if !reason.isEmpty { payload["reason"] = reason }
        // New approvals obtain the existing fleet ID from the server before the decision write.
        if action == "APPROVE", status == "PROVISIONING" { payload["companyId"] = companyId }
        return payload
    }
}

// AION — decision desk. Presentation and mutation share a single immutable intent.
private struct AdminDeliveryReviewDecision: Identifiable {
    let id = UUID()
    let row: AdminDeliveryAccessRow
    let action: String
    var requiresReason: Bool { ["REQUEST_INFO", "REJECT"].contains(action) }
    var titleKey: String {
        if action == "START_REVIEW" && row.status == "INFORMATION_REQUIRED" { return "resumeReview" }
        return action == "APPROVE" && row.status == "PROVISIONING" ? "resume" : action
    }
    var noticeKey: String {
        switch action {
        case "APPROVE": return "approvalNotice"
        case "REJECT": return "rejectNotice"
        case "REQUEST_INFO": return "infoNotice"
        default: return "reviewNotice"
        }
    }
    var symbol: String {
        switch action {
        case "APPROVE": return "checkmark.shield"
        case "REJECT": return "xmark.circle"
        case "REQUEST_INFO": return "text.bubble"
        default: return "doc.text.magnifyingglass"
        }
    }
    var tone: Color { action == "REJECT" ? AdminSurface.crimson : AdminSurface.primary }
}

private func accessReviewText(_ key: String) -> String { Language.get("AccessReview_" + key, alter: nil) }

private extension AdminDeliveryAccessRow {
    var statusSymbol: String {
        switch status {
        case "ACTIVE": return "checkmark.seal.fill"
        case "REJECTED": return "xmark.circle.fill"
        case "UNDER_REVIEW": return "doc.text.magnifyingglass"
        case "INFORMATION_REQUIRED": return "text.bubble"
        case "PROVISIONING": return "gearshape"
        default: return "tray.and.arrow.down"
        }
    }
    var statusTone: Color {
        switch status {
        case "ACTIVE": return AdminSurface.emerald
        case "REJECTED": return AdminSurface.crimson
        case "INFORMATION_REQUIRED", "SUBMITTED": return AdminSurface.amber
        default: return AdminSurface.primary
        }
    }
    var transportTitle: String {
        accessReviewText(["car", "motorcycle", "bicycle", "other"].contains(transport) ? transport : "unsupportedTransport")
    }
    var transportSymbol: String {
        switch transport {
        case "car": return "car.side"
        case "motorcycle": return "motorcycle"
        case "bicycle": return "bicycle"
        default: return "shippingbox"
        }
    }
}

private struct AdminAccessReviewHeader: View {
    let title: String
    let close: () -> Void
    var refresh: (() -> Void)? = nil
    var busy = false

    var body: some View {
        HStack(spacing: 12) {
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(ProviderPressStyle())
            .accessibilityLabel(accessReviewText("close"))
            Text(title)
                .font(PPBrandFont.bold(size: 23, relativeTo: .title2))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            if let refresh {
                Button(action: refresh) {
                    Group {
                        if busy { ProgressView().tint(AdminSurface.primary) }
                        else { Image(systemName: "arrow.clockwise").font(.system(size: 18, weight: .semibold)) }
                    }
                    .frame(width: 44, height: 44)
                    .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(ProviderPressStyle())
                .accessibilityLabel(accessReviewText("refresh"))
                .disabled(busy)
            }
        }
        .foregroundStyle(AdminSurface.primaryText)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(AdminSurface.background)
    }
}

private struct AdminAccessReviewIdentity: View {
    let row: AdminDeliveryAccessRow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(accessReviewText("applicant"))
                    .font(AdminType.captionBold)
                    .foregroundStyle(AdminSurface.secondaryText)
                Text(verbatim: "\u{2068}\(row.id)\u{2069}")
                    .font(PPBrandFont.bold(size: 19, relativeTo: .headline))
                    .foregroundStyle(AdminSurface.primaryText)
                    .accessibilityAddTraits(.isHeader)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Label(accessReviewText(row.status), systemImage: row.statusSymbol)
                    .font(AdminType.calloutBold)
                    .foregroundStyle(AdminSurface.primaryText)
                Text(accessReviewText("revision") + " " + String(row.revision))
                    .font(AdminType.caption)
                    .foregroundStyle(AdminSurface.secondaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 18) { location; transport }
                VStack(alignment: .leading, spacing: 10) { location; transport }
            }
            if !row.responseNote.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text(accessReviewText("applicantResponse")).font(PPBrandFont.bold(size: 14, relativeTo: .caption))
                    Text(row.responseNote).font(PPBrandFont.regular(size: 16, relativeTo: .body))
                        .textSelection(.enabled)
                }
                .foregroundStyle(AdminSurface.primaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 13))
            }
            if !row.reason.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text(accessReviewText("reason")).font(PPBrandFont.medium(size: 13, relativeTo: .caption))
                    Text(row.reason).font(PPBrandFont.regular(size: 16, relativeTo: .body))
                        .foregroundStyle(AdminSurface.primaryText)
                }
                .foregroundStyle(AdminSurface.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var location: some View {
        detail(symbol: "mappin.and.ellipse", title: accessReviewText("location"), value: "\(row.city) · \(row.country)")
    }
    private var transport: some View {
        detail(symbol: row.transportSymbol, title: accessReviewText("transport"), value: row.transportTitle)
    }
    private func detail(symbol: String, title: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: symbol).font(.system(size: 16, weight: .medium))
                .foregroundStyle(AdminSurface.primary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(PPBrandFont.medium(size: 12, relativeTo: .caption))
                    .foregroundStyle(AdminSurface.secondaryText)
                Text(value).font(PPBrandFont.bold(size: 16, relativeTo: .body))
                    .foregroundStyle(AdminSurface.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct AdminAccessReviewActionButton: View {
    let title: String
    let symbol: String
    var tone: Color = AdminSurface.primary
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tone)
                    .accessibilityHidden(true)
                Text(title)
                    .font(PPBrandFont.bold(size: 16, relativeTo: .body))
                    .foregroundStyle(AdminSurface.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AdminSurface.secondaryText).accessibilityHidden(true)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 11)
            .frame(minHeight: 48)
            .background(prominent ? tone.opacity(0.13) : AdminSurface.control,
                        in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(ProviderPressStyle())
    }
}

@MainActor
private struct AdminDeliveryAccessReviewSheet: View {
    let uid: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var rows: [AdminDeliveryAccessRow] = []
    @State private var cursor: String? = nil
    @State private var verified = false
    @State private var busy = false
    @State private var failed = false
    @State private var failureKey = "error"
    @State private var decisionFailureKey: String? = nil
    @State private var decision: AdminDeliveryReviewDecision? = nil
    @State private var authListener: AuthStateDidChangeListenerHandle? = nil
    @State private var visible = false
    @State private var loadEpoch = UUID()
    private func l(_ key: String) -> String { accessReviewText(key) }
    private var isCurrentReviewer: Bool {
        guard Auth.auth().currentUser?.uid == uid,
              let staff = PPStaffAuth.shared().cachedCurrentStaff,
              staff.uid == uid else { return false }
        return AdminDeliveryAccessReviewerPolicy.allows(uid: uid, staff: staff)
    }

    var body: some View {
        VStack(spacing: 0) {
            AdminAccessReviewHeader(title: l("title"), close: { dismiss() }, refresh: { Task { await load() } }, busy: busy)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    overview
                    if busy { statePanel("loading", symbol: "hourglass", tone: AdminSurface.primary) }
                    if failed {
                        statePanel(failureKey, symbol: "exclamationmark.triangle", tone: AdminSurface.crimson)
                        AdminAccessReviewActionButton(title: l("refresh"), symbol: "arrow.clockwise") { Task { await load() } }
                            .disabled(busy)
                    }
                    if let decisionFailureKey, verified {
                        statePanel(decisionFailureKey, symbol: "exclamationmark.triangle", tone: AdminSurface.amber)
                    }
                    if verified && rows.isEmpty && !busy {
                        statePanel("empty", symbol: "tray", tone: AdminSurface.secondaryText)
                    }
                    if verified {
                        ForEach(rows) { row in requestCard(row) }
                        if cursor != nil {
                            AdminAccessReviewActionButton(title: l("more"), symbol: "arrow.down.circle") { Task { await load(append: true) } }
                                .disabled(busy)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .frame(maxWidth: 700)
                .frame(maxWidth: .infinity)
            }
            .refreshable { await load() }
        }
        .background(AdminSurface.background)
        .font(PPBrandFont.medium(size: 16, relativeTo: .body))
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .onAppear {
            visible = true
            if authListener == nil {
                authListener = Auth.auth().addStateDidChangeListener { _, user in
                    if user?.uid != uid {
                        Task { @MainActor in invalidate(); dismiss() }
                    }
                }
            }
        }
        .task(id: uid) {
            visible = true
            await load()
        }
        .onDisappear {
            visible = false
            if let authListener { Auth.auth().removeStateDidChangeListener(authListener) }
            authListener = nil
            invalidate()
        }
        .sheet(item: $decision) { intent in
            AdminDeliveryDecisionSheet(decision: intent) { reason in
                submit(intent, reason: reason)
            }
            .id(intent.id)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(l("subtitle"))
                .font(AdminType.callout)
                .foregroundStyle(AdminSurface.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            if verified {
                Text(l("loadedRequests") + " · " + rows.count.formatted())
                    .font(AdminType.captionBold)
                    .foregroundStyle(AdminSurface.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func statePanel(_ key: String, symbol: String, tone: Color) -> some View {
        HStack(spacing: 12) {
            if key == "loading" { ProgressView().tint(tone) }
            else { Image(systemName: symbol).foregroundStyle(tone).accessibilityHidden(true) }
            Text(l(key)).font(PPBrandFont.medium(size: 16, relativeTo: .body))
                .foregroundStyle(AdminSurface.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16))
    }

    private func requestCard(_ row: AdminDeliveryAccessRow) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            AdminAccessReviewIdentity(row: row)
            if row.id == uid {
                Text(l("ownRequest")).font(PPBrandFont.medium(size: 14, relativeTo: .caption))
                    .foregroundStyle(AdminSurface.secondaryText)
            } else if !row.actions.isEmpty {
                Rectangle().fill(AdminSurface.hairline).frame(height: 1).accessibilityHidden(true)
                if row.status == "INFORMATION_REQUIRED" {
                    Label(l("waitingForApplicant"), systemImage: "clock")
                        .font(PPBrandFont.medium(size: 14, relativeTo: .body))
                        .foregroundStyle(AdminSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(l("actions")).font(PPBrandFont.bold(size: 15, relativeTo: .body))
                    .foregroundStyle(AdminSurface.primaryText)
                if row.actions.contains("START_REVIEW") {
                    actionButton(row, item: "START_REVIEW")
                }
                let secondary = row.actions.filter { $0 != "START_REVIEW" && $0 != "APPROVE" }
                if !secondary.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 300 : 148), spacing: 8)], spacing: 8) {
                        ForEach(secondary, id: \.self) { item in actionButton(row, item: item) }
                    }
                }
                if row.actions.contains("APPROVE") {
                    actionButton(row, item: "APPROVE")
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 22))
    }

    private func actionButton(_ row: AdminDeliveryAccessRow, item: String) -> some View {
        let intent = AdminDeliveryReviewDecision(row: row, action: item)
        return AdminAccessReviewActionButton(title: l(intent.titleKey), symbol: intent.symbol,
                                             tone: intent.tone,
                                             prominent: item == "START_REVIEW" || item == "APPROVE") {
            guard !busy, isCurrentReviewer else { return }
            decision = intent
        }
        .disabled(busy)
        .accessibilityIdentifier("admin.accessReview.\(item)")
    }

    private func invalidate() {
        loadEpoch = UUID()
        rows = []; cursor = nil; verified = false; busy = false; decision = nil
        decisionFailureKey = nil
    }

    private func recordFailure(_ error: Error, decision: Bool = false) {
        let nsError = error as NSError
        failureKey = AccessReviewFailure.key(for: nsError, decision: decision)
        // Log only the classification; never log request payloads or credentials.
        NSLog("[AccessReview] %@ failed: domain=%@ code=%ld category=%@",
              decision ? "decision" : "list", nsError.domain, nsError.code, failureKey)
        rows = []; cursor = nil; verified = false; failed = true; busy = false
        decisionFailureKey = nil
        self.decision = nil
    }

    private func recoverDecisionFailure(_ error: Error, epoch: UUID) async {
        guard loadEpoch == epoch, visible else { return }
        let nsError = error as NSError
        let key = AccessReviewFailure.key(for: nsError, decision: true)
        NSLog("[AccessReview] decision failed: domain=%@ code=%ld category=%@", nsError.domain, nsError.code, key)
        // Hide the old revision until a fresh authorized read succeeds.
        rows = []; cursor = nil; verified = false; busy = false; self.decision = nil
        await load()
        guard visible, verified, isCurrentReviewer else { return }
        decisionFailureKey = key
    }

    private func checkReadEpoch(_ epoch: UUID) throws {
        guard visible, loadEpoch == epoch, !Task.isCancelled else { throw CancellationError() }
        guard Auth.auth().currentUser?.uid == uid else { throw AccessReviewFailure.session }
    }

    // A temporarily empty cache is not a denial. Reuse the canonical staff
    // refresh (App Check + fresh Auth token + server-sourced staff document).
    // Authorization is never inferred from an old UID or from an empty cache.
    private func verifyReviewerForRead(force: Bool = false, epoch: UUID) async throws {
        try checkReadEpoch(epoch)
        if !force, isCurrentReviewer { return }
        // A cached role can lag behind the canonical staff document. Refresh it
        // from the server before deciding; the callable reauthorizes every read.
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PPStaffAuth.shared().refreshCurrentStaff { _, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
        try checkReadEpoch(epoch)
        guard isCurrentReviewer else { throw AccessReviewFailure.permission }
    }

    private func listRequestsWithSessionRecovery(_ boxed: AccessReviewSendablePayload,
                                                 epoch: UUID) async throws -> HTTPSCallableResult {
        try await verifyReviewerForRead(epoch: epoch)
        let callable = Functions.functions().httpsCallable("listProAccessRequests")
        callable.timeoutInterval = 30
        do {
            return try await callable.call(boxed.dict)
        } catch {
            guard AccessReviewFailure.isUnauthenticated(error as NSError) else { throw error }
            // One authenticated read retry only. Canonical refresh forces the
            // token refresh; never automatically replay an approval or rejection.
            try await verifyReviewerForRead(force: true, epoch: epoch)
            try checkReadEpoch(epoch)
            return try await callable.call(boxed.dict)
        }
    }

    private func load(append: Bool = false) async {
        guard !busy, visible else { return }
        let epoch = UUID()
        loadEpoch = epoch
        busy = true; failed = false; decisionFailureKey = nil
        defer { if loadEpoch == epoch { busy = false } }
        do {
            let boxed = AccessReviewSendablePayload(dict: append ? ["afterUid": cursor ?? ""] : [:])
            let result = try await listRequestsWithSessionRecovery(boxed, epoch: epoch)
            try checkReadEpoch(epoch)
            // A parallel staff refresh may temporarily clear the cache again.
            try await verifyReviewerForRead(epoch: epoch)
            try checkReadEpoch(epoch)
            guard let reply = result.data as? [String: Any], let values = reply["requests"] as? [[String: Any]] else { throw NSError(domain: "AccessReview", code: 3) }
            let fresh = try values.map(AdminDeliveryAccessRow.init)
            var seen = Set<String>()
            rows = ((append ? rows : []) + fresh).filter { seen.insert($0.id).inserted }
            cursor = reply["nextCursor"] as? String; verified = true
        } catch {
            guard loadEpoch == epoch, visible, !Task.isCancelled, !(error is CancellationError) else { return }
            recordFailure(error)
        }
    }

    private func submit(_ decision: AdminDeliveryReviewDecision, reason: String) {
        guard !busy, visible, verified, Auth.auth().currentUser?.uid == uid,
              let current = rows.first(where: { $0.id == decision.row.id }),
              current.id != uid, current.revision == decision.row.revision,
              current.actions.contains(decision.action) else {
            self.decision = nil
            if !busy, visible {
                let epoch = loadEpoch
                Task { await recoverDecisionFailure(NSError(domain: "AccessReview", code: 5), epoch: epoch) }
            }
            return
        }
        let row = decision.row
        guard let payload = try? row.command(decision.action, reason: reason) else {
            recordFailure(NSError(domain: "AccessReview", code: 5), decision: true)
            return
        }
        let boxed = AccessReviewSendablePayload(dict: payload)
        busy = true; failed = false; decisionFailureKey = nil
        self.decision = nil
        let epoch = UUID()
        loadEpoch = epoch
        Task { await apply(row: row, payload: boxed, epoch: epoch) }
    }

    // Resolve the official alias through the existing authorized server read. Never replay a reserved approval against a different fleet.
    private func resolveApprovalFleet(epoch: UUID) async throws -> String {
        try checkReadEpoch(epoch)
        let result: HTTPSCallableResult
        do {
            result = try await Functions.functions().httpsCallable("getDeliveryCompanyProfile").call(["companyId": "PUIDPOFFICILAL20262214"])
        } catch {
            let failure = error as NSError
            if failure.domain == FunctionsErrorDomain || failure.domain == "com.firebase.functions" {
                if failure.code == FunctionsErrorCode.notFound.rawValue || failure.code == FunctionsErrorCode.failedPrecondition.rawValue {
                    throw NSError(domain: "AccessReview", code: 12)
                }
            }
            throw error
        }
        try checkReadEpoch(epoch)
        guard let reply = result.data as? [String: Any], let fleet = reply["company"] as? [String: Any],
              let id = fleet["id"] as? String, ["PUIDPOFFICILAL20262214", "purepets_deliveries"].contains(id),
              fleet["status"] as? String == "active", fleet["isAvailable"] as? Bool != false else {
            throw NSError(domain: "AccessReview", code: 12)
        }
        return id
    }

    private func apply(row: AdminDeliveryAccessRow, payload: AccessReviewSendablePayload, epoch: UUID) async {
        guard loadEpoch == epoch, visible else { return }
        do {
            try await verifyReviewerForRead(epoch: epoch)
            try checkReadEpoch(epoch)
            var command = payload.dict
            if command["action"] as? String == "APPROVE", row.status != "PROVISIONING" {
                command["companyId"] = try await resolveApprovalFleet(epoch: epoch)
                try await verifyReviewerForRead(epoch: epoch)
                try checkReadEpoch(epoch)
            }
            let result = try await Functions.functions().httpsCallable("reviewDeliveryAccessRequest").call(command)
            try checkReadEpoch(epoch)
            try await verifyReviewerForRead(epoch: epoch)
            try checkReadEpoch(epoch)
            guard let reply = result.data as? [String: Any],
                  let current = reply["request"] as? [String: Any], current["uid"] as? String == row.id else {
                throw NSError(domain: "AccessReview", code: 4)
            }
            busy = false; await load()
        } catch {
            guard loadEpoch == epoch, visible, !Task.isCancelled else { return }
            await recoverDecisionFailure(error, epoch: epoch)
        }
    }
}

@MainActor
private struct AdminDeliveryDecisionSheet: View {
    let decision: AdminDeliveryReviewDecision
    let onConfirm: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var reason = ""
    @State private var submitting = false
    @FocusState private var reasonFocused: Bool
    private var cleanReason: String { reason.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSubmit: Bool {
        !submitting && (!decision.requiresReason || !cleanReason.isEmpty) && cleanReason.utf16.count <= 500
    }

    var body: some View {
        VStack(spacing: 0) {
            AdminAccessReviewHeader(title: accessReviewText("decisionContext"), close: { dismiss() })
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .top, spacing: 13) {
                        Image(systemName: decision.symbol)
                            .font(.system(size: 28, weight: .medium))
                            .foregroundStyle(decision.tone)
                            .frame(width: 58, height: 58)
                            .background(decision.tone.opacity(0.12), in: RoundedRectangle(cornerRadius: 18))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(accessReviewText(decision.titleKey))
                                .font(PPBrandFont.bold(size: 27, relativeTo: .title))
                                .foregroundStyle(AdminSurface.primaryText)
                                .accessibilityAddTraits(.isHeader)
                            Text(accessReviewText(decision.noticeKey))
                                .font(PPBrandFont.regular(size: 16, relativeTo: .body))
                                .foregroundStyle(AdminSurface.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    AdminAccessReviewIdentity(row: decision.row)
                        .padding(16)
                        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 20))
                    if decision.requiresReason {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(accessReviewText("reason")).font(PPBrandFont.bold(size: 19, relativeTo: .headline))
                                .foregroundStyle(AdminSurface.primaryText)
                            Text(accessReviewText("reasonHint")).font(PPBrandFont.regular(size: 14, relativeTo: .caption))
                                .foregroundStyle(AdminSurface.secondaryText)
                            TextField(accessReviewText("reason"), text: $reason, axis: .vertical)
                                .font(PPBrandFont.regular(size: 17, relativeTo: .body))
                                .foregroundStyle(AdminSurface.primaryText)
                                .lineLimit(4...8)
                                .focused($reasonFocused)
                                .padding(14)
                                .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 14))
                                .onChange(of: reason) { _, value in
                                    if value.utf16.count > 500 {
                                        var result = ""
                                        var remaining = 500
                                        for character in value {
                                            let length = String(character).utf16.count
                                            guard remaining >= length else { break }
                                            result.append(character); remaining -= length
                                        }
                                        reason = result
                                    }
                                }
                            Text("\(reason.utf16.count)/500")
                                .font(PPBrandFont.medium(size: 13, relativeTo: .caption))
                                .foregroundStyle(AdminSurface.secondaryText)
                                .environment(\.layoutDirection, .leftToRight)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .padding(16)
                        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 20))
                    }
                }
                .padding(20)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                AdminAccessReviewActionButton(title: accessReviewText(submitting ? "submitting" : "confirm"),
                                               symbol: decision.symbol, tone: decision.tone, prominent: true) {
                    guard canSubmit else { return }
                    submitting = true
                    reasonFocused = false
                    onConfirm(cleanReason)
                }
                .disabled(!canSubmit)
                .opacity(canSubmit ? 1 : 0.55)
                .accessibilityIdentifier("admin.accessReview.confirm")
                .padding(20)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
                .background(AdminSurface.background)
            }
        }
        .background(AdminSurface.background)
        .interactiveDismissDisabled(submitting)
    }
}
