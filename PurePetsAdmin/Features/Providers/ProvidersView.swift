//
//  ProvidersView.swift
//  PurePetsAdmin
//
//  Reimagined from absolute first principles for PurePets Flagship Admin.
//

import SwiftUI
import UIKit
import FirebaseAuth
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
        case .plans: return "sparkles.rectangle.stack.fill"
        case .features: return "slider.horizontal.3"
        case .accounting: return "banknote.fill"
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
    @StateObject private var sharedViewModel = ProviderApplicationsViewModel()
    @State private var deliveryAccessPresentation: AdminDeliveryReviewerPresentation? = nil
    @State private var deliveryReviewerUID: String? = nil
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
                guard Auth.auth().currentUser?.uid == uid,
                      error == nil,
                      let staff,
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
        GeometryReader { geometry in
            let isRegular = geometry.size.width >= 760 && !dynamicTypeSize.isAccessibilitySize
            let containerMaxWidth: CGFloat = isRegular ? 1200 : .infinity

            ZStack(alignment: .top) {
                AdminSurface.background.ignoresSafeArea()

                VStack(spacing: 0) {
                    // Sovereign Navigation Bar (Hugs status bar with zero excess gap)
                    Color.clear.frame(height: PPStatusBarHelper.statusBarHeight)

                    if isRegular {
                        ipadHeaderBar
                    } else {
                        iphoneHeaderBar
                        providerTabPicker
                            .padding(.bottom, 8)
                    }

                    if deliveryReviewerUID != nil {
                        deliveryReviewAction
                            .frame(maxWidth: containerMaxWidth)
                            .padding(.horizontal, AdminSpacing.screenMargin)
                            .padding(.bottom, 10)
                    }
                    // Tab Content
                    providerTabContent(isRegular: isRegular)
                        .frame(maxWidth: containerMaxWidth)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .ignoresSafeArea()
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .onAppear {
            if deliveryReviewerAuthListener == nil {
                deliveryReviewerAuthListener = Auth.auth().addStateDidChangeListener { _, user in
                    guard let uid = user?.uid else {
                        DispatchQueue.main.async { self.deliveryReviewerUID = nil }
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
        }
        .sheet(item: $deliveryAccessPresentation) { presentation in
            AdminDeliveryAccessReviewSheet(uid: presentation.id).id(presentation.id)
        }
    }

    // MARK: - AION · Compact provider workspace
    private var iphoneHeaderBar: some View {
        HStack(alignment: .center, spacing: 12) {
            Button(action: handleDismiss) {
                Image(systemName: "chevron.backward")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(AdminSurface.primaryText)
                    .frame(width: 44, height: 44)
                    .background(AdminSurface.control,
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(ProviderPressStyle())
            .accessibilityLabel(Language.get("Back", alter: "رجوع"))

            VStack(alignment: .leading, spacing: 2) {
                Text(Language.get("Providers_Management_Title", alter: "إدارة منظومة المزودين"))
                    .font(PPBrandFont.bold(size: 22, relativeTo: .title3))
                    .foregroundStyle(AdminSurface.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)

                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(AdminSurface.primary)
                        .frame(width: 13, height: 3)
                        .accessibilityHidden(true)
                    Text(Language.get("CommandCenter_Operations_Workspace", alter: "مساحة العمليات"))
                        .font(PPBrandFont.medium(size: 13, relativeTo: .caption))
                        .foregroundStyle(AdminSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, AdminSpacing.screenMargin)
        .padding(.top, 6)
        .padding(.bottom, 12)
    }

    private var deliveryReviewAction: some View {
        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            guard let uid = deliveryReviewerUID else { return }
            deliveryAccessPresentation = AdminDeliveryReviewerPresentation(id: uid)
        } label: {
            HStack(spacing: 11) {
                Image(systemName: "person.badge.shield.checkmark")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(AdminSurface.primary)
                    .frame(width: 40, height: 40)
                    .background(AdminSurface.primary.opacity(0.10),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)

                Text(Language.get("AccessReview_title", alter: nil))
                    .font(PPBrandFont.bold(size: 16, relativeTo: .body))
                    .foregroundStyle(AdminSurface.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.forward")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AdminSurface.secondaryText)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 56)
            .background(AdminSurface.surface,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(ProviderPressStyle())
        .accessibilityHint(Language.get("AccessReview_subtitle", alter: nil))
    }

    // MARK: - iPad Aerospace Command Bar
    private var ipadHeaderBar: some View {
        HStack(alignment: .center, spacing: 14) {
            // Wing 1: Back + Brand Title
            HStack(spacing: 10) {
                AdminSquircleBackButton {
                    handleDismiss()
                }

                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(AdminSurface.primary.opacity(0.12))
                    Image(systemName: "storefront.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(AdminSurface.primary)
                }
                .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 1) {
                    Text(Language.get("Providers_Management_Title", alter: "إدارة منظومة المزودين"))
                        .font(PPBrandFont.bold(size: 18, relativeTo: .headline))
                        .foregroundStyle(AdminSurface.primaryText)
                        .lineLimit(1)

                    HStack(spacing: 5) {
                        Circle()
                            .fill(Color(uiColor: .ppSuccess))
                            .frame(width: 6, height: 6)
                        Text(Language.get("CommandCenter_Operations_Workspace", alter: "مساحة العمليات • تفعيل وإشراف المزودين"))
                            .font(PPBrandFont.medium(size: 11, relativeTo: .caption2))
                            .foregroundStyle(AdminCommandInk.secondary)
                    }
                }
            }

            Spacer(minLength: 8)

            // Center: Integrated Workspace Tabs inside Header Bar
            ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(ProviderTab.allCases.enumerated()), id: \.element) { index, tab in
                    let isSelected = selectedTab == tab
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                            selectedTab = tab
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 12, weight: isSelected ? .bold : .medium))
                            Text(tab.localizedTitle)
                                .font(PPBrandFont.bold(size: 12.5, relativeTo: .caption))
                        }
                        .foregroundStyle(isSelected ? Color.white : AdminSurface.primaryText)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .frame(minHeight: 44)
                        .background(
                            isSelected ? AdminSurface.primary : AdminSurface.control,
                            in: Capsule(style: .continuous)
                        )
                    }
                    .buttonStyle(ProviderPressStyle())
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                }
            }
            .padding(4)
            .background(AdminSurface.control, in: Capsule(style: .continuous))
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.4), lineWidth: 0.75)
            )
            }

            Spacer(minLength: 8)

            // Wing 2: Telemetry Capsule + Refresh Action
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(ProviderTheme.approved)
                        .frame(width: 6, height: 6)
                    Text("\(sharedViewModel.applications.count) " + Language.get("Providers_TotalApps_Short", alter: "طلب مزود"))
                        .font(PPBrandFont.bold(size: 12, relativeTo: .caption))
                        .foregroundStyle(AdminSurface.primaryText)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(AdminSurface.control, in: Capsule(style: .continuous))

                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    sharedViewModel.fetch()
                } label: {
                    ZStack {
                        Circle()
                            .fill(AdminSurface.control)
                            .frame(width: 36, height: 36)
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(AdminSurface.primary)
                    }
                }
                .buttonStyle(ProviderPressStyle())
                .keyboardShortcut("r", modifiers: .command)
            }
        }
        .padding(.horizontal, AdminSpacing.screenMargin)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(AdminSurface.background)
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
                        ForEach(ProviderTab.allCases, id: \.self) { tab in
                            providerRailButton(tab, expands: true)
                        }
                    }
                    scrollingProviderRail
                }
            }
        }
        .padding(4)
        .background(AdminSurface.surface,
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, AdminSpacing.screenMargin)
    }

    private var scrollingProviderRail: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(ProviderTab.allCases, id: \.self) { tab in
                        providerRailButton(tab, expands: false)
                            .id(tab)
                    }
                }
            }
            .onAppear { proxy.scrollTo(selectedTab, anchor: .center) }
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
                Capsule()
                    .fill(isSelected ? AdminSurface.primary : Color.clear)
                    .frame(width: 18, height: 3)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(isSelected ? AdminSurface.primary : AdminSurface.secondaryText)
            .padding(.horizontal, 5)
            .padding(.vertical, 6)
            .frame(minWidth: 54, maxWidth: expands ? .infinity : nil, minHeight: 54)
            .background(isSelected ? AdminSurface.primary.opacity(0.10) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(ProviderPressStyle())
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
            AdminProviderFeaturesView(isRegular: isRegular)
        case .accounting:
            AdminProviderAccountingView(isEmbeddedInTab: true)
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
                var typesSet = Set<String>()
                var orderedTypes: [String] = []

                for plan in plans {
                    let pID = plan.planID ?? ""
                    let pStatus = plan.status ?? "inactive"
                    let pType = plan.providerType ?? ""
                    let planNameDict = plan.name as? [String: Any] ?? [:]
                    let pNameAr = planNameDict["ar"] as? String ?? ""
                    let pNameEn = planNameDict["en"] as? String ?? ""

                    for doc in plan.featureDocuments ?? [] {
                        let fKey = (doc["featureKey"] as? String) ?? (doc["key"] as? String) ?? (doc["id"] as? String) ?? ""
                        guard !fKey.isEmpty else { continue }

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

                        let modelID = "\(pID)_\(fKey)_\(fType)"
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
        withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
            copiedKeyToast = key
        }
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if self.copiedKeyToast == key {
                withAnimation(.easeOut(duration: 0.25)) {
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
                    // 1. Apex Hero & Telemetry Bento Deck
                    heroTelemetryBentoDeck

                    // 2. Precision Search & Controls Deck
                    searchAndControlHorizon

                    // 3. Dynamic Sector Carousel Bar
                    sectorCarouselBar

                    // 4. Main Feature Entitlements Grid / Stack
                    mainCatalogContent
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
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .padding(.bottom, 20)
            }
        }
        .onAppear {
            if viewModel.allFeatures.isEmpty {
                viewModel.fetch()
            }
        }
        .sheet(item: $viewModel.selectedFeatureForDetail) { feature in
            AdminFeatureInspectorSheet(feature: feature) {
                viewModel.copyFeatureKey(feature.featureKey)
            }
        }
    }

    // MARK: - 1. Hero & Telemetry Bento Deck
    private var heroTelemetryBentoDeck: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 23, weight: .medium))
                    .foregroundStyle(AdminSurface.primary)
                    .frame(width: 48, height: 48)
                    .background(AdminSurface.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(Language.get("Providers_Features_HeroTitle", alter: "دليل الصلاحيات والميزات"))
                        .font(AdminType.title2).foregroundStyle(AdminSurface.primaryText)
                    Text(Language.get("Providers_Features_HeroSubtitle", alter: "استعراض وتدقيق قيود وميزات الخطط المعتمدة لجميع أنواع المزودين."))
                        .font(AdminType.footnote).foregroundStyle(AdminCommandInk.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Divider()
            if viewModel.isLoading && viewModel.allFeatures.isEmpty {
                ProgressView()
            } else if viewModel.error == nil {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: dynamicTypeSize.isAccessibilitySize ? 1 : 3), spacing: 8) {
                    catalogMetrics
                }
                Label(String(viewModel.sectorsCount) + " " + Language.get("types_count_word", alter: "القطاعات"), systemImage: "building.2")
                    .font(AdminType.caption).foregroundStyle(AdminCommandInk.secondary)
            }
        }
        .padding(14)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18))
    }

    @ViewBuilder private var catalogMetrics: some View {
        telemetryPill(title: Language.get("total_features_word", alter: "الإجمالي"), value: viewModel.totalCount, icon: "square.grid.2x2", selected: viewModel.activeFilter == .all && viewModel.selectedProviderType == nil) {
            viewModel.activeFilter = .all
            viewModel.selectedProviderType = nil
        }
        telemetryPill(title: Language.get("active_features_word", alter: "المفعلة"), value: viewModel.activeCount, icon: "checkmark.circle", selected: viewModel.activeFilter == .activeOnly) {
            viewModel.activeFilter = viewModel.activeFilter == .activeOnly ? .all : .activeOnly
        }
        telemetryPill(title: Language.get("limits_count_word", alter: "القيود"), value: viewModel.limitsCount, icon: "gauge.with.needle", selected: viewModel.activeFilter == .limitsOnly) {
            viewModel.activeFilter = viewModel.activeFilter == .limitsOnly ? .all : .limitsOnly
        }
    }

    private func telemetryPill(title: String, value: Int, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: icon).font(.system(size: 14, weight: .medium))
                Text(String(value)).font(AdminType.title2).monospacedDigit()
                Text(title).font(AdminType.captionBold).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
                .padding(9)
                .foregroundStyle(selected ? Color.white : AdminSurface.primaryText)
                .background(selected ? AdminSurface.primary : AdminSurface.control, in: RoundedRectangle(cornerRadius: 11))
        }.buttonStyle(ProviderPressStyle())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: - 2. Precision Search & Controls Deck
    private var searchAndControlHorizon: some View {
        HStack(spacing: 10) {
            // Search Bar Field
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AdminCommandInk.secondary)

                TextField(
                    Language.get("Providers_Features_Search_Placeholder", alter: "بحث باسم الميزة، المفتاح، الخطة أو القطاع..."),
                    text: $viewModel.searchQuery
                )
                .font(PPBrandFont.medium(size: 13.5, relativeTo: .body))
                .foregroundStyle(AdminSurface.primaryText)
                .autocapitalization(.none)
                .disableAutocorrection(true)

                if !viewModel.searchQuery.isEmpty {
                    Button {
                        viewModel.searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(AdminCommandInk.secondary)
                    }
                }

                // Results Count Chip
                Text("\(viewModel.filteredFeatures.count)")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(AdminSurface.primary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(AdminSurface.primary.opacity(0.10), in: Capsule())
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(AdminSurface.control)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.4), lineWidth: 0.75)
            )

            // Refresh Button
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                viewModel.fetch()
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(AdminSurface.control)
                        .frame(width: 44, height: 44)
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(AdminSurface.primary)
                        .opacity(viewModel.isLoading ? 0.5 : 1)
                }
            }
            .buttonStyle(ProviderPressStyle())
        }
    }

    // MARK: - 3. Dynamic Sector Carousel Bar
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

                // Individual Sector Chips
                ForEach(viewModel.availableProviderTypes, id: \.self) { type in
                    let isSelected = viewModel.selectedProviderType == type
                    let count = viewModel.countForType(type)
                    let sector = ProviderFeatureModel(
                        id: "", featureKey: "", titleAr: "", titleEn: "", descriptionAr: "", descriptionEn: "",
                        planID: "", planNameAr: "", planNameEn: "", providerType: type, planStatus: "", enabled: true, limitValue: ""
                    )
                    let color = sector.sectorColor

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
                                ? color
                                : AdminSurface.control,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(isSelected ? Color.clear : Color(uiColor: .ppSurfaceBorder).opacity(0.35), lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(ProviderPressStyle())
                }
            }
        }
    }

    // MARK: - 4. Main Catalog Content
    @ViewBuilder
    private var mainCatalogContent: some View {
        if viewModel.isLoading && viewModel.allFeatures.isEmpty {
            skeletonLoadingStack
        } else if let error = viewModel.error, viewModel.allFeatures.isEmpty {
            errorStateView(error: error)
        } else if viewModel.filteredFeatures.isEmpty {
            emptyStateView
        } else {
            if isRegular {
                // iPad Aerospace 2-Column Responsive Bento Grid
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                    ForEach(viewModel.filteredFeatures) { feature in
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
                    ForEach(viewModel.filteredFeatures) { feature in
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
                            .foregroundStyle(feature.sectorColor)
                            .frame(width: 38, height: 38)
                            .background(feature.sectorColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 11))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(feature.localizedTitle).font(AdminType.headline).foregroundStyle(AdminSurface.primaryText)
                            Text(feature.localizedProviderType + " · " + feature.localizedPlanName)
                                .font(AdminType.caption).foregroundStyle(AdminCommandInk.secondary)
                        }.fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: Language.isRTL() ? "chevron.left" : "chevron.right")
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
    let onCopyKey: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    private var planState: String {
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
                            .foregroundStyle(feature.sectorColor)
                            .frame(width: 52, height: 52)
                            .background(feature.sectorColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 15))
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
                        specRow(title: Language.get("Providers_Plan_Status", alter: "حالة الخطة"), value: planState, icon: "checkmark.shield")
                    }.padding(16).background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18))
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
    private var listenerRegistration: AnyObject? = nil
    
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
            let name = (form["businessName"] as? String ?? form["name"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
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
            $0.applicationID == pending
        }) else { return }
        selectedDetailApp = match
        pendingDeepLinkApplicationID = nil
    }

    func startListening() {
        guard listenerRegistration == nil else { return }
        if applications.isEmpty {
            isLoading = true
        }
        listenerRegistration = PPProviderService.shared().listenApplications { [weak self] apps, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isLoading = false
                self.isRefreshing = false
                if let error = error {
                    self.error = error
                } else {
                    self.applications = apps ?? []
                    self.selectPendingDeepLinkApplicationIfAvailable()
                    // Keep inspector detail fresh with live updates
                    if let current = self.selectedDetailApp,
                       let updated = self.applications.first(where: { $0.id == current.id }) {
                        self.selectedDetailApp = updated
                    }
                }
            }
        }
    }
    
    func stopListening() {
        if let reg = listenerRegistration as? NSObject, reg.responds(to: Selector(("remove"))) {
            reg.perform(Selector(("remove")))
        }
        listenerRegistration = nil
    }
    
    func fetch() {
        if applications.isEmpty {
            isLoading = true
        }
        isRefreshing = true
        error = nil
        
        PPProviderService.shared().fetchApplications { [weak self] apps, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isLoading = false
                self.isRefreshing = false
                if let error = error {
                    self.error = error
                } else {
                    self.applications = apps ?? []
                    self.selectPendingDeepLinkApplicationIfAvailable()
                    if let current = self.selectedDetailApp,
                       let updated = self.applications.first(where: { $0.id == current.id }) {
                        self.selectedDetailApp = updated
                    }
                }
            }
        }
    }
    
    func submitReview(
        appID: String,
        decision: String,
        notes: String,
        rejectionCode: String? = nil,
        reviewFindings: [[String: Any]]? = nil,
        expectedVersion: NSNumber? = nil,
        idempotencyKey: String? = nil,
        completion: @escaping @Sendable (Bool) -> Void
    ) {
        let key = idempotencyKey ?? "rev_\(appID)_\(decision)_\(UUID().uuidString.lowercased())"
        PPProviderService.shared().reviewApplication(
            appID,
            status: decision,
            notes: notes,
            rejectionCode: rejectionCode,
            reviewFindings: reviewFindings,
            expectedVersion: expectedVersion,
            idempotencyKey: key
        ) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let error = error {
                    self.error = error
                    completion(false)
                } else {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    self.fetch()
                    completion(true)
                }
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
                    .frame(width: 410)
                    .background(AdminSurface.background)
                    .overlay(
                        Rectangle()
                            .fill(Color(uiColor: .ppSurfaceBorder).opacity(0.65))
                            .frame(width: 1),
                        alignment: Language.isRTL() ? .leading : .trailing
                    )

                    // Right Wing: Live Application Dossier Inspector
                    Group {
                        if let selectedApp = viewModel.selectedDetailApp {
                            AdminProviderApplicationDetailView(
                                application: selectedApp,
                                viewModel: viewModel,
                                isPushMode: false,
                                onBack: {
                                    withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                        viewModel.selectedDetailApp = nil
                                    }
                                }
                            )
                            .id(selectedApp.id)
                            .transition(.opacity.combined(with: .move(edge: Language.isRTL() ? .leading : .trailing)))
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
            
            // Batch Mode Floating Action Bar
            if viewModel.isBatchMode {
                VStack {
                    Spacer()
                    batchFloatingActionBar
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(10)
            }
        }
        .background(
            Group {
                if !isRegular {
                    NavigationLink(
                        destination: Group {
                            if let app = viewModel.selectedDetailApp {
                                AdminProviderApplicationDetailView(
                                    application: app,
                                    viewModel: viewModel,
                                    isPushMode: true,
                                    onBack: {
                                        viewModel.selectedDetailApp = nil
                                    }
                                )
                                .navigationBarHidden(true)
                            } else {
                                EmptyView()
                            }
                        },
                        isActive: Binding(
                            get: { !isRegular && viewModel.selectedDetailApp != nil },
                            set: { if !$0 && !isRegular { viewModel.selectedDetailApp = nil } }
                        )
                    ) {
                        EmptyView()
                    }
                    .hidden()
                    .accessibilityHidden(true)
                }
            }
        )
        .sheet(item: $viewModel.reviewTargetApp) { app in
            ProviderReviewDecisionSheet(application: app, viewModel: viewModel)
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
            } else if viewModel.error == nil {
                if !viewModel.applications.isEmpty { distributionSpectrum }
            }

            // Status counters are the filters; no duplicated status rail.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 6, alignment: .top)], spacing: 6) {
                ForEach([ProviderApplicationsViewModel.AppFilter.all, .pending, .approved, .changesRequested, .resubmitted, .rejected], id: \.self) { filter in
                    statusControl(filter)
                }
            }

            Divider()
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

    private func statusColor(_ filter: ProviderApplicationsViewModel.AppFilter) -> Color {
        switch filter {
        case .pending, .changesRequested: return ProviderTheme.pending
        case .approved: return ProviderTheme.approved
        case .rejected: return ProviderTheme.rejected
        default: return AdminSurface.primary
        }
    }

    private func statusControl(_ filter: ProviderApplicationsViewModel.AppFilter) -> some View {
        let selected = viewModel.selectedFilter == filter
        let color = statusColor(filter)
        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            viewModel.selectedFilter = filter
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: filter.icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(color)
                        .accessibilityHidden(true)
                    Spacer(minLength: 0)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(AdminSurface.primary)
                            .accessibilityHidden(true)
                    }
                }
                Text(viewModel.error != nil || (viewModel.isLoading && viewModel.applications.isEmpty) ? "—" : String(statusCount(filter)))
                    .font(AdminType.title2).monospacedDigit()
                    .foregroundStyle(AdminSurface.primaryText)
                Text(filter.localizedTitle)
                    .font(AdminType.caption2Bold)
                    .foregroundStyle(AdminSurface.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(8)
            .frame(maxWidth: .infinity, minHeight: 65, alignment: .topLeading)
            .background(selected ? AdminSurface.primary.opacity(0.10) : AdminSurface.control, in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11)
                .strokeBorder(selected ? AdminSurface.primary : Color.clear, lineWidth: 1))
        }
        .buttonStyle(ProviderPressStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("admin.providers.status." + filter.rawValue)
    }

    private var distributionSpectrum: some View {
        let total = viewModel.applications.count
        let other = max(0, total - viewModel.pendingCount - viewModel.approvedCount - viewModel.rejectedCount)
        let segments: [(Int, Color)] = [(viewModel.pendingCount, ProviderTheme.pending),
                                        (viewModel.approvedCount, ProviderTheme.approved),
                                        (viewModel.rejectedCount, ProviderTheme.rejected),
                                        (other, AdminCommandInk.tertiary)]
        return GeometryReader { proxy in
            HStack(spacing: 0) {
                ForEach(segments.indices, id: \.self) { index in
                    Rectangle().fill(segments[index].1)
                        .frame(width: proxy.size.width * CGFloat(segments[index].0) / CGFloat(max(1, total)))
                }
            }
        }
        .frame(height: 5)
        .clipShape(Capsule())
        .accessibilityHidden(true)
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
            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) { viewModel.toggleBatchMode() }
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
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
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
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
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
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                // Count badge
                HStack(spacing: 6) {
                    Circle()
                        .fill(AdminSurface.primary)
                        .frame(width: 8, height: 8)
                    Text(String(format: Language.get("Providers_Batch_SelectedCount", alter: "تم تحديد %d طلبات"), viewModel.selectedBatchIds.count))
                        .font(AdminType.captionBold)
                        .foregroundStyle(AdminSurface.primaryText)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(AdminSurface.control, in: Capsule())
                
                Spacer()
                
                // Select All / Clear Button
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    if viewModel.selectedBatchIds.count == viewModel.filteredApps.count {
                        viewModel.clearSelection()
                    } else {
                        viewModel.selectAllFiltered()
                    }
                } label: {
                    Text(viewModel.selectedBatchIds.count == viewModel.filteredApps.count ? Language.get("Providers_Batch_Clear", alter: "مسح التحديد") : Language.get("Providers_Batch_SelectAll", alter: "تحديد الكل"))
                        .font(AdminType.caption2Bold)
                        .foregroundStyle(AdminSurface.primary)
                }
                
                // Batch Assign Reviewer Button
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    showAssignReviewerAlert = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "person.badge.plus")
                            .font(.system(size: 11, weight: .bold))
                        Text(Language.get("Providers_Batch_AssignReviewer", alter: "تعيين مراجع"))
                            .font(AdminType.captionBold)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(viewModel.selectedBatchIds.isEmpty ? Color.gray : AdminSurface.primary, in: Capsule())
                }
                .disabled(viewModel.selectedBatchIds.isEmpty || viewModel.isExecutingBatch)
                
                // Batch Add Tag Button
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    showAddTagAlert = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "tag.fill")
                            .font(.system(size: 11, weight: .bold))
                        Text(Language.get("Providers_Batch_AddTag", alter: "إضافة وسم"))
                            .font(AdminType.captionBold)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(viewModel.selectedBatchIds.isEmpty ? Color.gray : ProviderTheme.approved, in: Capsule())
                }
                .disabled(viewModel.selectedBatchIds.isEmpty || viewModel.isExecutingBatch)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(AdminSurface.surface)
                    .shadow(color: Color.black.opacity(0.12), radius: 16, x: 0, y: 6)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(AdminSurface.primary.opacity(0.3), lineWidth: 1)
            )
            .padding(.horizontal, isRegular ? 24 : 16)
            .padding(.bottom, 16)
        }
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
        let isPending = application.status.lowercased() == "pending" || application.status.lowercased() == "under_review" || application.status.isEmpty
        
        VStack(alignment: .leading, spacing: 10) {
        Button(action: {
            if isBatchMode {
                onToggleBatchSelect?()
            } else {
                onTap()
            }
        }) {
            VStack(alignment: .leading, spacing: 12) {
                // Top Header Row: (Batch Checkbox) + Emblem + Name + Type + Status Pill
                HStack(alignment: .center, spacing: 12) {
                    if isBatchMode {
                        ZStack {
                                Circle()
                                    .strokeBorder(isBatchSelected ? AdminSurface.primary : Color(uiColor: .ppSurfaceBorder), lineWidth: 1.5)
                                    .frame(width: 22, height: 22)
                                if isBatchSelected {
                                    Circle()
                                        .fill(AdminSurface.primary)
                                        .frame(width: 22, height: 22)
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                            }
                        .accessibilityHidden(true)
                    }
                    
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(statusTone.color.opacity(0.12))
                            .frame(width: 46, height: 46)
                        Image(systemName: typeInfo.icon)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(statusTone.color)
                    }
                    
                    VStack(alignment: .leading, spacing: 3) {
                        Text(name)
                            .font(PPBrandFont.bold(size: 18, relativeTo: .headline))
                            .foregroundStyle(AdminSurface.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        
                        HStack(spacing: 6) {
                            Text(typeInfo.text)
                                .font(AdminType.caption2Bold)
                                .foregroundStyle(AdminSurface.primary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(AdminSurface.primary.opacity(0.10), in: Capsule(style: .continuous))
                            
                            if let city = resolvedCity, !city.isEmpty {
                                Text("•")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(AdminCommandInk.tertiary)
                                Text(city)
                                    .font(AdminType.caption2)
                                    .foregroundStyle(AdminCommandInk.secondary)
                            }
                        }
                    }
                    
                    Spacer(minLength: 4)
                    
                    // Status Badge
                    HStack(spacing: 5) {
                        Circle()
                            .fill(statusTone.color)
                            .frame(width: 6, height: 6)
                        Text(statusTone.text)
                            .font(AdminType.caption2Bold)
                            .foregroundStyle(statusTone.color)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(statusTone.color.opacity(0.12), in: Capsule(style: .continuous))
                }
                
                // Telemetry Badges (Tags, Reviewer, High Resubmissions)
                if !isOrganization && (!application.tags.isEmpty || !application.reviewedBy.isEmpty || application.resubmissionCount > 1) {
                    HStack(spacing: 5) {
                        if application.resubmissionCount > 1 {
                            HStack(spacing: 3) {
                                Image(systemName: "arrow.counterclockwise")
                                    .font(.system(size: 9, weight: .bold))
                                Text("\(application.resubmissionCount)x")
                                    .font(AdminType.caption2Bold)
                            }
                            .foregroundStyle(Color(uiColor: .ppWarning))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color(uiColor: .ppWarning).opacity(0.12), in: Capsule())
                        }
                        if !application.reviewedBy.isEmpty {
                            HStack(spacing: 3) {
                                Image(systemName: "person.badge.shield.checkmark.fill")
                                    .font(.system(size: 9))
                                Text(application.reviewedBy)
                                    .font(AdminType.caption2)
                                    .lineLimit(1)
                            }
                            .foregroundStyle(AdminSurface.primary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(AdminSurface.primary.opacity(0.08), in: Capsule())
                        }
                        ForEach(application.tags.prefix(2), id: \.self) { tag in
                            Text("#\(tag)")
                                .font(AdminType.caption2Bold)
                                .foregroundStyle(AdminCommandInk.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(AdminSurface.control, in: Capsule())
                        }
                    }
                }
                
                Divider()
                    .background(Color(uiColor: .ppSurfaceBorder).opacity(0.5))
                
                // Bottom Telemetry Row: ID Pill + Date + Chevron / Review CTA
                HStack(alignment: .center, spacing: 8) {
                    // ID Pill with 1-tap copy
                    HStack(spacing: 4) {
                        Image(systemName: "number")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(AdminCommandInk.tertiary)
                        Text(shortenedID)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(AdminCommandInk.secondary)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    
                    Text("•")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(AdminCommandInk.tertiary)
                    
                    HStack(spacing: 3) {
                        Image(systemName: "calendar")
                            .font(.system(size: 10))
                            .foregroundStyle(AdminCommandInk.tertiary)
                        Text(dateText)
                            .font(AdminType.caption2)
                            .foregroundStyle(AdminCommandInk.secondary)
                    }
                    
                    Spacer()
                    
                    Image(systemName: Language.isRTL() ? "chevron.left" : "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AdminCommandInk.secondary)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ProviderPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isBatchSelected ? .isSelected : [])
        if isPending && application.providerType != "organization" {
            Button(action: { onReviewAction() }) {
                Label(Language.get("Providers_Decide", alter: "اتخاذ القرار"), systemImage: "checkmark.seal")
                    .font(AdminType.captionBold)
                    .foregroundStyle(AdminSurface.primaryText)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(ProviderTheme.pending.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(ProviderPressStyle())
        }
        }
        .padding(14)
        .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(isSelected ? AdminSurface.primary.opacity(0.08) : AdminSurface.surface)

            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(isSelected ? AdminSurface.primary : Color.clear, lineWidth: 1)
            )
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
    public var id: String { type }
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
    @State private var showingReviewSheet = false
    @State private var copiedField: String? = nil
    @State private var selectedInspectionDoc: PPDocumentInspectionItem? = nil
    @State private var subscriptionWorkspace: [String: Any]? = nil
    @State private var isLoadingSubscription: Bool = false
    @State private var subscriptionError: String? = nil
    @State private var activeSubscriptionActionItem: SubscriptionActionItem? = nil
    @State private var showingAdvancedSubscriptionDossier: Bool = false
    @State private var organizationTermRefresh = 0
    @State private var subscriptionSuccessBanner: String? = nil
    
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
    
    public var body: some View {
        GeometryReader { geometry in
            let isRegular = geometry.size.width >= 760 && !dynamicTypeSize.isAccessibilitySize
            let containerMaxWidth: CGFloat = isRegular ? 1200 : .infinity

            ZStack(alignment: .top) {
                AdminSurface.background.ignoresSafeArea()
                
                VStack(spacing: 0) {
                    // Header Nav with zero gap above status bar
                    dossierHeaderNav
                    
                    ScrollView {
                        if application.providerType == "organization" {
                            VStack(alignment: .leading, spacing: 16) {
                                StaffAdoptionReviewSection(
                                    destination: .organization(application.communityOrganizationId),
                                    application: application
                                )
                                .id(application.applicationID + "|" + String(application.version) + "|" + String(organizationTermRefresh))
                                if application.status == "approved", !application.profileId.isEmpty {
                                    Button {
                                        showingAdvancedSubscriptionDossier = true
                                    } label: {
                                        Label(orgText("termAction"), systemImage: "calendar")
                                            .frame(maxWidth: .infinity, minHeight: 44)
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                            .padding(AdminSpacing.screenMargin)
                            .frame(maxWidth: 700)
                            .frame(maxWidth: .infinity)
                        } else if isRegular {
                            // iPad 2-Column Asymmetric Flight Deck
                            ipadDossierLayout
                                .padding(.horizontal, AdminSpacing.screenMargin)
                                .padding(.top, 10)
                                .padding(.bottom, 60)
                                .frame(maxWidth: containerMaxWidth)
                                .frame(maxWidth: .infinity)
                        } else {
                            // iPhone High-Velocity Executive Stack
                            iphoneDossierLayout
                                .padding(.horizontal, AdminSpacing.screenMargin)
                                .padding(.top, 10)
                                .padding(.bottom, isPending ? 90 : 40)
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if isPending && !isRegular && application.providerType != "organization" {
                    decisionDock
                }
            }
        }
        .onAppear {
            loadSubscription()
        }
        .sheet(isPresented: $showingReviewSheet) {
            ProviderReviewDecisionSheet(application: application, viewModel: viewModel)
        }
        .sheet(item: $selectedInspectionDoc) { docItem in
            PPDocumentInspectionSheet(application: application, documentItem: docItem, viewModel: viewModel)
        }
        .sheet(item: $activeSubscriptionActionItem) { actionItem in
            ProviderSubscriptionActionSheet(
                action: actionItem.action,
                profileId: resolvedProfileId,
                partnerName: resolvedName,
                workspace: subscriptionWorkspace,
                onActionExecuted: { _ in
                    withAnimation {
                        subscriptionSuccessBanner = Language.get("PartnerSub_ActionDone", alter: "تم تنفيذ الإجراء وتحديث اشتراك المزود بنجاح")
                    }
                    loadSubscription()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) {
                        withAnimation {
                            subscriptionSuccessBanner = nil
                        }
                    }
                }
            )
        }
        .sheet(isPresented: $showingAdvancedSubscriptionDossier, onDismiss: {
            if application.providerType == "organization" { organizationTermRefresh += 1 }
        }) {
            let actorUid = PPStaffAuth.shared().cachedCurrentStaff?.uid ?? ""
            PPSSubscriptionDetailWrapper(profileId: resolvedProfileId, actorUid: actorUid) {
                loadSubscription()
            }
        }
        .navigationBarHidden(true)
        .navigationBarBackButtonHidden(true)
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
    }
    
    // MARK: - Sovereign Dossier Navigation Header (Zero Top Gap)
    
    private var dossierHeaderNav: some View {
        let statusTone = ProviderTheme.tone(for: application.status)
        return HStack(spacing: 12) {
            if isPushMode {
                AdminSquircleBackButton {
                    if let onBack = onBack {
                        onBack()
                    } else {
                        dismiss()
                    }
                }
            } else {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onBack?()
                } label: {
                    ZStack {
                        Circle()
                            .fill(AdminSurface.control)
                            .frame(width: 32, height: 32)
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(AdminCommandInk.secondary)
                    }
                }
                .buttonStyle(ProviderPressStyle())
                .accessibilityLabel(Language.get("Close", alter: "إغلاق"))
            }
            
            VStack(alignment: .leading, spacing: 2) {
                Text(resolvedName)
                    .font(PPBrandFont.bold(size: 17, relativeTo: .headline))
                    .foregroundStyle(AdminSurface.primaryText)
                    .lineLimit(1)
                
                HStack(spacing: 5) {
                    Circle()
                        .fill(statusTone.color)
                        .frame(width: 6, height: 6)
                    Text(Language.get("Providers_Dossier_Breadcrumb", alter: "ملف طلب المزود"))
                        .font(PPBrandFont.medium(size: 11.5, relativeTo: .caption))
                        .foregroundStyle(AdminCommandInk.secondary)
                }
            }
            
            Spacer(minLength: 4)
            
            // Status Tag in Navigation Header
            HStack(spacing: 5) {
                Circle()
                    .fill(statusTone.color)
                    .frame(width: 6, height: 6)
                Text(statusTone.text)
                    .font(PPBrandFont.bold(size: 11, relativeTo: .caption2))
                    .foregroundStyle(statusTone.color)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(statusTone.color.opacity(0.12), in: Capsule(style: .continuous))
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(statusTone.color.opacity(0.25), lineWidth: 0.5)
            )
        }
        .padding(.horizontal, AdminSpacing.screenMargin)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .background(AdminSurface.background)
    }

    // MARK: - iPhone Layout Stack
    private var iphoneDossierLayout: some View {
        LazyVStack(spacing: 16) {
            heroDossierCard
            identifiersMatrix
            applicantAndBusinessSection
            commercialSection
            documentsInspectionSection
            planSection
            reviewHistorySection
        }
    }

    // MARK: - iPad 2-Column Asymmetric Flight Deck
    private var ipadDossierLayout: some View {
        HStack(alignment: .top, spacing: 18) {
            // Leading Wing (410pt): Identity, Quick Contact, Review History & Action Dock
            VStack(spacing: 16) {
                heroDossierCard
                if isPending {
                    decisionCardIPad
                }
                reviewHistorySection
            }
            .frame(width: 410)

            // Trailing Wing (Flexible): Identifiers, Commercial Credentials, Documents, Plans & Contact Details
            VStack(spacing: 16) {
                identifiersMatrix
                commercialSection
                documentsInspectionSection
                planSection
                applicantAndBusinessSection
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var decisionCardIPad: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(ProviderTheme.pending)
                Text(Language.get("Providers_Decision_Title", alter: "اتخاذ القرار الإداري"))
                    .font(AdminType.caption2Bold)
                    .foregroundStyle(AdminCommandInk.secondary)
            }

            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                showingReviewSheet = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 16, weight: .bold))
                    Text(Language.get("Providers_TakeDecision_CTA", alter: "إصدار القرار الإداري الآن"))
                        .font(AdminType.headline)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(
                    LinearGradient(
                        colors: [ProviderTheme.pending, ProviderTheme.pending.opacity(0.85)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: ProviderTheme.pending.opacity(0.30), radius: 8, x: 0, y: 3)
            }
            .buttonStyle(ProviderPressStyle())
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AdminSurface.surface)
                .shadow(color: Color.black.opacity(0.03), radius: 6, x: 0, y: 2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(ProviderTheme.pending.opacity(0.35), lineWidth: 0.75)
        )
    }
    
    // MARK: - Hero Dossier Card
    
    private var heroDossierCard: some View {
        let statusTone = ProviderTheme.tone(for: application.status)
        let typeInfo = ProviderTheme.localizedType(application.providerType)
        let name = resolvedName
        let phone = (application.form["phone"] as? String) ?? (application.userSummary["phone"] as? String) ?? ""
        let email = (application.form["email"] as? String) ?? (application.userSummary["email"] as? String) ?? ""
        
        return VStack(spacing: 14) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(statusTone.color.opacity(0.14))
                        .frame(width: 58, height: 58)
                    Image(systemName: typeInfo.icon)
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(statusTone.color)
                }
                
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(Language.get("Providers_Applicant_Title", alter: "طلب انضمام مقدم خدمة"))
                            .font(AdminType.caption2Bold)
                            .foregroundStyle(AdminCommandInk.secondary)
                        
                        if application.status.lowercased() == "approved" {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(ProviderTheme.approved)
                        }
                    }
                    
                    Text(name)
                        .font(PPBrandFont.bold(size: 20, relativeTo: .title3))
                        .foregroundStyle(AdminSurface.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    
                    Text(typeInfo.text)
                        .font(AdminType.caption1)
                        .foregroundStyle(AdminSurface.primary)
                }
                
                Spacer(minLength: 4)
            }
            
            // Status Banner Capsule
            HStack(spacing: 8) {
                Circle()
                    .fill(statusTone.color)
                    .frame(width: 8, height: 8)
                Text(statusTone.text)
                    .font(AdminType.headline)
                    .foregroundStyle(statusTone.color)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(9)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(statusTone.color.opacity(0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(statusTone.color.opacity(0.30), lineWidth: 0.75)
            )
            
            // Next Move Guidance Banner
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: nextMoveIcon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(statusTone.color)
                    .padding(.top, 2)
                
                VStack(alignment: .leading, spacing: 2) {
                    Text(Language.get("NextAction", alter: "الإجراء والخطوة التالية:"))
                        .font(AdminType.caption2Bold)
                        .foregroundStyle(AdminCommandInk.secondary)
                    Text(nextMoveText)
                        .font(AdminType.caption1)
                        .foregroundStyle(AdminSurface.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            // Direct Contact Launchpad (Call, WhatsApp, Email)
            HStack(spacing: 8) {
                if !phone.isEmpty && phone != "—" {
                    let cleanPhone = phone.replacingOccurrences(of: " ", with: "")
                    if let telURL = URL(string: "tel://\(cleanPhone)") {
                        Link(destination: telURL) {
                            HStack(spacing: 5) {
                                Image(systemName: "phone.fill")
                                    .font(.system(size: 11, weight: .bold))
                                Text(Language.get("Call", alter: "اتصال"))
                                    .font(AdminType.caption2Bold)
                            }
                            .foregroundStyle(ProviderTheme.approved)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(ProviderTheme.approved.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }

                    let waClean = cleanPhone.replacingOccurrences(of: "+", with: "")
                    if let waURL = URL(string: "https://wa.me/\(waClean)") {
                        Link(destination: waURL) {
                            HStack(spacing: 5) {
                                Image("whatsapp")
                                    .renderingMode(.template)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 14, height: 14)
                                Text(Language.get("V10_Provider_WhatsApp", alter: "واتساب"))
                                    .font(AdminType.caption2Bold)
                            }
                            .foregroundStyle(Color(red: 0.15, green: 0.70, blue: 0.35))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Color(red: 0.15, green: 0.70, blue: 0.35).opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                }

                if !email.isEmpty && email != "—", let mailURL = URL(string: "mailto:\(email)") {
                    Link(destination: mailURL) {
                        HStack(spacing: 5) {
                            Image(systemName: "envelope.fill")
                                .font(.system(size: 11, weight: .bold))
                            Text(Language.get("Email", alter: "بريد"))
                                .font(AdminType.caption2Bold)
                        }
                        .foregroundStyle(AdminSurface.primary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(AdminSurface.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(AdminSurface.surface)

        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.clear, lineWidth: 0)
        )
    }
    
    // MARK: - System Identifiers Matrix
    
    private var identifiersMatrix: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(
                title: Language.get("Overview", alter: "نظرة عامة والرموز المرجعية"),
                detail: Language.get("Overview_Detail", alter: "المعرفات المرجعية الأساسية الخاصة بالطلب على السحابة.")
            )
            
            VStack(spacing: 8) {
                idRow(title: Language.get("Providers_ApplicationID", alter: "معرّف الطلب"), value: application.applicationID)
                idRow(title: Language.get("Providers_UserID", alter: "معرّف حساب المستخدم"), value: application.userId)
                if !application.profileId.isEmpty {
                    idRow(title: Language.get("Providers_ProfileID", alter: "معرّف ملف المزود"), value: application.profileId)
                }
                if !application.deliveryCompanyId.isEmpty {
                    idRow(title: Language.get("Providers_DeliveryID", alter: "معرّف شركة التوصيل"), value: application.deliveryCompanyId)
                }
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(AdminSurface.surface)
                    .shadow(color: Color.black.opacity(0.03), radius: 6, x: 0, y: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.55), lineWidth: 0.75)
            )
        }
    }
    
    private func idRow(title: String, value: String) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(AdminType.caption2Bold)
                    .foregroundStyle(AdminCommandInk.secondary)
                Text(value)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(AdminSurface.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .environment(\.layoutDirection, .leftToRight)
            }
            
            Spacer()
            
            Button {
                UIPasteboard.general.string = value
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                withAnimation { copiedField = title }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    withAnimation { copiedField = nil }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: copiedField == title ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .bold))
                    Text(copiedField == title ? Language.get("Copied", alter: "تم النسخ") : Language.get("Copy", alter: "نسخ"))
                        .font(AdminType.caption2Bold)
                }
                .foregroundStyle(copiedField == title ? ProviderTheme.approved : AdminSurface.primary)
                .padding(.horizontal, 10)
                .frame(minHeight: 44)
                .background(
                    (copiedField == title ? ProviderTheme.approved : AdminSurface.primary).opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 10)
                )
            }
            .buttonStyle(ProviderPressStyle())
        }
        .padding(.vertical, 4)
    }
    
    // MARK: - Applicant & Business Contact
    
    private var applicantAndBusinessSection: some View {
        let fullNameRaw = (application.form["fullName"] as? String) ?? (application.userSummary["displayName"] as? String) ?? "—"
        let phoneRaw = (application.form["phone"] as? String) ?? (application.userSummary["phone"] as? String) ?? "—"
        let emailRaw = (application.form["email"] as? String) ?? (application.userSummary["email"] as? String) ?? "—"
        let cityRaw = (application.form["city"] as? String) ?? "—"
        let addressRaw = (application.form["address"] as? String) ?? "—"
        
        let fullName = fullNameRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "—" : fullNameRaw
        let phone = phoneRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "—" : phoneRaw
        let email = emailRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "—" : emailRaw
        let city = cityRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "—" : cityRaw
        let address = addressRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "—" : addressRaw

        return VStack(alignment: .leading, spacing: 10) {
            SectionHeader(
                title: Language.get("Providers_Contact_Title", alter: "مقدم الطلب والتواصل"),
                detail: Language.get("Providers_Contact_Detail", alter: "بيانات الهوية الشخصية وقنوات التواصل المعتمدة.")
            )
            
            VStack(spacing: 12) {
                contactRow(title: Language.get("FullName", alter: "الاسم الكامل"), value: fullName, icon: "person.fill")
                
                // Phone with 1-tap call & WhatsApp
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(Language.get("PhoneNumber", alter: "رقم الهاتف"))
                            .font(AdminType.caption2Bold)
                            .foregroundStyle(AdminCommandInk.secondary)
                        Text(phone)
                            .font(AdminType.calloutBold)
                            .foregroundStyle(AdminSurface.primaryText)
                            .environment(\.layoutDirection, .leftToRight)
                    }
                    Spacer()
                    if phone != "—" {
                        HStack(spacing: 8) {
                            if let telURL = URL(string: "tel://\(phone.replacingOccurrences(of: " ", with: ""))") {
                                Link(destination: telURL) {
                                    Image(systemName: "phone.fill")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(ProviderTheme.approved)
                                        .frame(width: 44, height: 44)
                                        .background(ProviderTheme.approved.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                                }
                            }
                        }
                    }
                }
                
                Divider()
                
                // Email with 1-tap mailto
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(Language.get("Email", alter: "البريد الإلكتروني"))
                            .font(AdminType.caption2Bold)
                            .foregroundStyle(AdminCommandInk.secondary)
                        Text(email)
                            .font(AdminType.callout)
                            .foregroundStyle(AdminSurface.primaryText)
                            .environment(\.layoutDirection, .leftToRight)
                    }
                    Spacer()
                    if email != "—", let mailURL = URL(string: "mailto:\(email)") {
                        Link(destination: mailURL) {
                            Image(systemName: "envelope.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(AdminSurface.primary)
                                .frame(width: 44, height: 44)
                                .background(AdminSurface.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
                
                Divider()
                
                contactRow(title: Language.get("City", alter: "المدينة"), value: city, icon: "mappin.and.ellipse")
                
                if address != "—" {
                    Divider()
                    contactRow(title: Language.get("Address", alter: "العنوان التفصيلي"), value: address, icon: "building.2.fill")
                }
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(AdminSurface.surface)

            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.clear, lineWidth: 0)
            )
        }
    }
    
    private func contactRow(title: String, value: String, icon: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(AdminType.caption2Bold)
                    .foregroundStyle(AdminCommandInk.secondary)
                Text(value)
                    .font(AdminType.calloutBold)
                    .foregroundStyle(AdminSurface.primaryText)
            }
            Spacer()
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundStyle(AdminCommandInk.tertiary)
        }
    }
    
    // MARK: - Commercial & Regulatory Credentials
    
    @ViewBuilder
    private var commercialSection: some View {
        let crNumber = (application.form["commercialRegistrationNumber"] as? String) ?? (application.form["crNumber"] as? String)
        let licenseNumber = (application.form["licenseNumber"] as? String)
        let taxNumber = (application.form["taxNumber"] as? String)
        let iban = (application.form["bankIban"] as? String) ?? (application.form["iban"] as? String)
        
        let commercialValues = [crNumber, licenseNumber, taxNumber, iban]
        if commercialValues.contains(where: { !($0 ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(
                    title: Language.get("Providers_Commercial_Title", alter: "البيانات التجارية والترخيص"),
                    detail: Language.get("Providers_Commercial_Detail", alter: "معلومات السجل التجاري والاعتمادات الرسمية.")
                )
                
                VStack(spacing: 12) {
                    if let cr = crNumber, !cr.isEmpty {
                        credentialTile(title: Language.get("CommercialRegistrationNo", alter: "رقم السجل التجاري"), value: cr, icon: "building.columns.fill")
                    }
                    if let lic = licenseNumber, !lic.isEmpty {
                        credentialTile(title: Language.get("LicenseNo", alter: "رقم رخصة المزاولة"), value: lic, icon: "doc.text.fill")
                    }
                    if let tax = taxNumber, !tax.isEmpty {
                        credentialTile(title: Language.get("TaxNo", alter: "الرقم الضريبي"), value: tax, icon: "percent")
                    }
                    if let bankIban = iban, !bankIban.isEmpty {
                        credentialTile(title: Language.get("BankIBAN", alter: "الحساب البنكي (IBAN)"), value: bankIban, icon: "creditcard.fill")
                    }
                }
                .padding(16)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(AdminSurface.surface)
                        .shadow(color: Color.black.opacity(0.03), radius: 6, x: 0, y: 2)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.55), lineWidth: 0.75)
                )
            }
        }
    }
    
    private func credentialTile(title: String, value: String, icon: String) -> some View {
        HStack {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(AdminSurface.primary)
                .frame(width: 32, height: 32)
                .background(AdminSurface.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(AdminType.caption2Bold)
                    .foregroundStyle(AdminCommandInk.secondary)
                Text(value)
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                    .foregroundStyle(AdminSurface.primaryText)
                    .environment(\.layoutDirection, .leftToRight)
            }
            Spacer()
        }
    }
    
    // MARK: - Documents Inspection & Verification Section
    
    private var documentsInspectionSection: some View {
        let items = documentItems
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeader(
                title: Language.get("Providers_Documents_Title", alter: "فحص وتوثيق المستندات الرسمية"),
                detail: Language.get("Providers_Documents_Detail", alter: "معاينة التراخيص والسجلات، التحقق المشفر، وإصدار قرارات الفحص.")
            )
            
            if items.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "doc.text.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(AdminCommandInk.tertiary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Language.get("Providers_NoDocs_Title", alter: "لا توجد مستندات مرفقة"))
                            .font(AdminType.calloutBold)
                            .foregroundStyle(AdminSurface.primaryText)
                        Text(Language.get("Providers_NoDocs_Detail", alter: "لم يقم المزود برفع مستندات رسمية أو لم يتم تسجيلها بعد."))
                            .font(AdminType.caption2)
                            .foregroundStyle(AdminCommandInk.secondary)
                    }
                    Spacer()
                }
                .padding(16)
                .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.55), lineWidth: 0.75)
                )
            } else {
                VStack(spacing: 12) {
                    ForEach(items) { doc in
                        documentRowCard(for: doc)
                    }
                }
            }
        }
    }
    
    private func documentRowCard(for doc: PPDocumentInspectionItem) -> some View {
        let statusTone = documentStatusTone(for: doc.status)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(statusTone.color.opacity(0.12))
                        .frame(width: 44, height: 44)
                    Image(systemName: statusTone.icon)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(statusTone.color)
                }
                
                VStack(alignment: .leading, spacing: 3) {
                    Text(doc.localizedTitle)
                        .font(AdminType.headline)
                        .foregroundStyle(AdminSurface.primaryText)
                    
                    Text(doc.fileName)
                        .font(AdminType.caption2)
                        .foregroundStyle(AdminCommandInk.secondary)
                        .lineLimit(1)
                }
                
                Spacer()
                
                // Status Chip
                HStack(spacing: 4) {
                    Circle()
                        .fill(statusTone.color)
                        .frame(width: 6, height: 6)
                    Text(statusTone.text)
                        .font(AdminType.caption2Bold)
                        .foregroundStyle(statusTone.color)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(statusTone.color.opacity(0.12), in: Capsule())
            }
            
            // Verification Stamp Banner if Verified
            if doc.status.lowercased() == "verified", let checksum = doc.checksum, !checksum.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(ProviderTheme.approved)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Language.get("Providers_Doc_StampLabel", alter: "بصمة التحقق المشفرة (SHA-256):"))
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(AdminCommandInk.secondary)
                        Text(String(checksum.prefix(16)) + "..." + String(checksum.suffix(8)))
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(AdminSurface.primaryText)
                    }
                    Spacer()
                    if let expiry = doc.expiryDate, !expiry.isEmpty {
                        Text(Language.get("Expires", alter: "ينتهي: ") + String(expiry.prefix(10)))
                            .font(AdminType.caption2)
                            .foregroundStyle(AdminCommandInk.secondary)
                    }
                }
                .padding(8)
                .background(ProviderTheme.approved.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            
            // Finding Banner if Changes Required or Rejected
            if let finding = doc.reviewFinding, !finding.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: doc.status.lowercased() == "rejected" ? "xmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(statusTone.color)
                        .padding(.top, 1)
                    Text(finding)
                        .font(AdminType.caption1)
                        .foregroundStyle(statusTone.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(statusTone.color.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            
            // Action button to inspect
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                selectedInspectionDoc = doc
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "eye.fill")
                        .font(.system(size: 12, weight: .bold))
                    Text(Language.get("Providers_Doc_InspectCTA", alter: "معاينة وتدقيق المستند"))
                        .font(AdminType.captionBold)
                    Spacer()
                    Image(systemName: Language.isRTL() ? "chevron.left" : "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                }
                .foregroundStyle(AdminSurface.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(AdminSurface.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(ProviderPressStyle())
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AdminSurface.surface)
                .shadow(color: Color.black.opacity(0.03), radius: 6, x: 0, y: 2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.55), lineWidth: 0.75)
        )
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
        var items: [PPDocumentInspectionItem] = []
        let rawDocs = application.documents
        let form = application.form
        
        // 1. Commercial Registration
        let crDict = rawDocs["commercial_registration"] as? [String: Any]
        let crUrl = (crDict?["fileUrl"] as? String) ?? (form["commercialRegistrationDocumentURL"] as? String) ?? (form["commercialRegDocument"] as? String) ?? ""
        if !crUrl.isEmpty || crDict != nil {
            items.append(makeDocItem(
                type: "commercial_registration",
                title: Language.get("Doc_CR", alter: "السجل التجاري"),
                dict: crDict,
                fallbackUrl: crUrl,
                fallbackName: "commercial_registration.pdf"
            ))
        }
        
        // 2. License / Trade License / Pharmacy License
        let licKey = application.providerType.lowercased() == "pharmacy" ? "pharmacy_license" : "license"
        let licDict = (rawDocs[licKey] as? [String: Any]) ?? (rawDocs["license"] as? [String: Any]) ?? (rawDocs["trade_license"] as? [String: Any])
        let licUrl = (licDict?["fileUrl"] as? String) ?? (form["licenseDocumentURL"] as? String) ?? (form["licenseDocument"] as? String) ?? ""
        if !licUrl.isEmpty || licDict != nil {
            let licTitle = application.providerType.lowercased() == "pharmacy"
                ? Language.get("Doc_PharmacyLicense", alter: "رخصة المنشأة الصيدلانية")
                : Language.get("Doc_License", alter: "رخصة المزاولة التجارية")
            items.append(makeDocItem(
                type: licKey,
                title: licTitle,
                dict: licDict,
                fallbackUrl: licUrl,
                fallbackName: "\(licKey).pdf"
            ))
        }
        
        // 3. Other explicit keys in rawDocs
        for (rawKey, val) in rawDocs {
            guard let key = rawKey as? String,
                  !["commercial_registration", "license", "trade_license", "pharmacy_license"].contains(key) else { continue }
            if let dict = val as? [String: Any] {
                let title = localizedDocTitle(for: key)
                let url = (dict["fileUrl"] as? String) ?? ""
                let name = (dict["fileName"] as? String) ?? "\(key).pdf"
                items.append(makeDocItem(type: key, title: title, dict: dict, fallbackUrl: url, fallbackName: name))
            }
        }
        
        // 4. Any documentRefs in form not covered
        if let refs = form["documentRefs"] as? [String] {
            for (idx, ref) in refs.enumerated() where !ref.isEmpty && !items.contains(where: { $0.fileUrl == ref }) {
                items.append(PPDocumentInspectionItem(
                    type: "document_\(idx + 1)",
                    localizedTitle: "\(Language.get("Doc_Attachment", alter: "مرفق ترخيص إضافي")) #\(idx + 1)",
                    fileUrl: ref,
                    fileName: "attachment_\(idx + 1).pdf",
                    status: "uploaded",
                    reviewFinding: nil,
                    verifiedByUid: nil,
                    verifiedAt: nil,
                    expiryDate: nil,
                    checksum: nil
                ))
            }
        }
        
        return items
    }
    
    private func makeDocItem(type: String, title: String, dict: [String: Any]?, fallbackUrl: String, fallbackName: String) -> PPDocumentInspectionItem {
        let status = (dict?["status"] as? String) ?? (!fallbackUrl.isEmpty ? "uploaded" : "missing")
        let url = (dict?["fileUrl"] as? String) ?? fallbackUrl
        let name = (dict?["fileName"] as? String) ?? fallbackName
        let finding = dict?["reviewFinding"] as? String
        let reviewedBy = dict?["reviewedByUid"] as? String
        let reviewedAt = dict?["reviewedAt"] as? String
        let expiry = dict?["expiryDate"] as? String
        let stamp = dict?["verificationStamp"] as? [String: Any]
        let checksum = stamp?["checksum"] as? String
        
        return PPDocumentInspectionItem(
            type: type,
            localizedTitle: title,
            fileUrl: url,
            fileName: name,
            status: status,
            reviewFinding: finding,
            verifiedByUid: reviewedBy,
            verifiedAt: reviewedAt,
            expiryDate: expiry,
            checksum: checksum
        )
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
    
    private var planSection: some View {
        let partner = subscriptionWorkspace?["partner"] as? [String: Any]
        let sub = partner?["subscription"] as? [String: Any]
        let planSnapshot = (sub?["planSnapshot"] as? [String: Any]) ?? (application.planSnapshot as? [String: Any] ?? [:])
        let rawStatus = (partner?["status"] as? String) ?? (sub?["status"] as? String) ?? "unverified"
        let statusTone = subscriptionStatusTone(for: rawStatus)
        
        let planName = localizedPlanName(planSnapshot["name"]) ?? (application.planId.isEmpty ? "—" : application.planId)
        let commission = (planSnapshot["commissionRate"] as? Double) ?? (planSnapshot["platformCommissionRate"] as? Double) ?? 0
        let price = (planSnapshot["price"] as? Double) ?? (planSnapshot["priceAmount"] as? Double) ?? (planSnapshot["price"] as? NSNumber)?.doubleValue ?? 0
        let currency = (planSnapshot["currency"] as? String) ?? "QAR"
        let billingInterval = (planSnapshot["billingInterval"] as? String) ?? "monthly"
        let intervalText = localizedBillingInterval(billingInterval)
        
        let rawAllowed = partner?["allowedActions"] as? [String] ?? []
        let effectiveAllowedActions = !isLoadingSubscription && subscriptionError == nil &&
            (subscriptionWorkspace?["canManage"] as? Bool == true)
            ? rawAllowed.filter { ["create", "change_plan", "pause", "activate", "renew", "cancel"].contains($0) } : []

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionHeader(
                    title: Language.get("Providers_Plan_Title", alter: "باقة واشتراك المزود"),
                    detail: Language.get("Providers_Plan_Detail", alter: "إدارة الباقة، الرسوم، والتحكم بدورة حياة الاشتراك (إيقاف، ترقية، إلغاء).")
                )
                Spacer()
                if isLoadingSubscription {
                    ProgressView()
                        .scaleEffect(0.8)
                } else {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        loadSubscription()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(AdminCommandInk.secondary)
                            .padding(6)
                            .background(AdminSurface.control, in: Circle())
                    }
                    .buttonStyle(ProviderPressStyle())
                    .accessibilityLabel(Language.get("Refresh", alter: "تحديث"))
                }
            }
            
            VStack(spacing: 14) {
                if let subscriptionError {
                    Label(subscriptionError, systemImage: "exclamationmark.circle")
                        .font(AdminType.footnote).foregroundStyle(AdminCommandInk.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                // Success Banner if an action just occurred
                if let banner = subscriptionSuccessBanner {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(ProviderTheme.approved)
                        Text(banner)
                            .font(AdminType.caption1Bold)
                            .foregroundStyle(ProviderTheme.approved)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(ProviderTheme.approved.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
                
                // Top Row: Plan Name, Sparkle Icon, Status Badge
                HStack(alignment: .center, spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(statusTone.color.opacity(0.12))
                            .frame(width: 44, height: 44)
                        Image(systemName: statusTone.symbol)
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(statusTone.color)
                    }
                    
                    VStack(alignment: .leading, spacing: 2) {
                        Text(planName)
                            .font(AdminType.headline)
                            .foregroundStyle(AdminSurface.primaryText)
                        
                        Text(partner == nil || subscriptionError != nil ? Language.get("V10_Provider_Unverified", alter: "غير متحقق") : intervalText)
                            .font(AdminType.caption2)
                            .foregroundStyle(AdminCommandInk.secondary)
                    }
                    
                    Spacer()
                    
                    // Live Status Capsule
                    HStack(spacing: 5) {
                        Circle()
                            .fill(statusTone.color)
                            .frame(width: 6, height: 6)
                        Text(statusTone.text)
                            .font(AdminType.caption2Bold)
                            .foregroundStyle(statusTone.color)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(statusTone.color.opacity(0.12), in: Capsule(style: .continuous))
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(statusTone.color.opacity(0.25), lineWidth: 0.75)
                    )
                }
                
                // Terms & Dates Grid
                HStack(spacing: 12) {
                    // Commercial Rate Metric Card
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Language.get("Providers_CommercialTerms", alter: "العمولة / الرسوم"))
                            .font(AdminType.caption2)
                            .foregroundStyle(AdminCommandInk.secondary)
                        
                        if partner == nil || subscriptionError != nil {
                            Text(Language.get("V10_Provider_Unverified", alter: "غير متحقق"))
                                .font(AdminType.captionBold).foregroundStyle(AdminCommandInk.secondary)
                        } else if commission > 0 {
                            Text("\(String(format: "%.1f", commission))% " + Language.get("Commission", alter: "عمولة"))
                                .font(AdminType.calloutBold)
                                .foregroundStyle(ProviderTheme.approved)
                        } else if price > 0 {
                            Text("\(String(format: "%.2f", price)) \(currency)")
                                .font(AdminType.calloutBold)
                                .foregroundStyle(AdminSurface.primary)
                        } else {
                            Text(Language.get("Providers_ZeroCommission", alter: "بدون عمولة / مجاني"))
                                .font(AdminType.calloutBold)
                                .foregroundStyle(AdminSurface.primaryText)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(AdminSurface.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    
                    // Period / Dates Metric Card
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Language.get("Providers_SubscriptionPeriod", alter: "فترة الصلاحية"))
                            .font(AdminType.caption2)
                            .foregroundStyle(AdminCommandInk.secondary)
                        
                        if partner == nil || subscriptionError != nil {
                            Text(Language.get("V10_Provider_Unverified", alter: "غير متحقق"))
                                .font(AdminType.captionBold).foregroundStyle(AdminCommandInk.secondary)
                        } else if let expiresAt = sub?["expiresAt"], !(expiresAt is NSNull) {
                            Text(formatSubscriptionDate(expiresAt))
                                .font(.system(size: 12, weight: .bold, design: .rounded))
                                .foregroundStyle(AdminSurface.primaryText)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        } else {
                            Text(Language.get("PartnerSub_NoEnd", alter: "غير محددة المدة"))
                                .font(AdminType.captionBold)
                                .foregroundStyle(AdminCommandInk.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(AdminSurface.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                
                Divider()
                    .padding(.vertical, 2)
                
                // MARK: Subscription Control Action Deck
                VStack(alignment: .leading, spacing: 8) {
                    Text(Language.get("Providers_SubscriptionActions", alter: "إجراءات وحوكمة الاشتراك"))
                        .font(AdminType.caption2Bold)
                        .foregroundStyle(AdminCommandInk.secondary)
                    
                    // Dynamic Responsive Actions Grid
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 175), spacing: 8)], spacing: 8) {
                        ForEach(effectiveAllowedActions, id: \.self) { action in
                            let config = actionConfig(for: action)
                            Button {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                activeSubscriptionActionItem = SubscriptionActionItem(action: action)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: config.icon)
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(config.color)
                                    Text(config.title)
                                        .font(AdminType.caption1Bold)
                                        .foregroundStyle(AdminSurface.primaryText)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 12)
                                .frame(minHeight: 44)
                                .background(config.color.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(config.color.opacity(0.30), lineWidth: 0.75)
                                )
                            }
                            .buttonStyle(ProviderPressStyle())
                        }
                    }
                    
                    // Advanced Full Dossier Link Button
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        showingAdvancedSubscriptionDossier = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 11, weight: .bold))
                            Text(Language.get("Providers_FullSubscriptionDossier", alter: "سجل العمليات والتدقيق الموسّع للاشتراك"))
                                .font(AdminType.caption2Bold)
                            Spacer()
                            Image(systemName: Language.isRTL() ? "chevron.left" : "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .foregroundStyle(AdminCommandInk.secondary)
                        .padding(.top, 4)
                    }
                    .buttonStyle(ProviderPressStyle())
                }
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(AdminSurface.surface)
                    .shadow(color: Color.black.opacity(0.03), radius: 6, x: 0, y: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.55), lineWidth: 0.75)
            )
        }
    }
    
    // MARK: - Review History
    
    @ViewBuilder
    private var reviewHistorySection: some View {
        if application.reviewedAt != nil || !application.reviewNotes.isEmpty || !application.rejectionReason.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(
                    title: Language.get("Providers_ReviewHistory_Title", alter: "سجل التدقيق والملاحظات"),
                    detail: Language.get("Providers_ReviewHistory_Detail", alter: "سجل القرارات الإدارية السابقة الصادرة على الطلب.")
                )
                
                VStack(alignment: .leading, spacing: 10) {
                    if let date = application.reviewedAt {
                        HStack {
                            Image(systemName: "calendar.badge.clock")
                                .font(.system(size: 13))
                                .foregroundStyle(AdminCommandInk.secondary)
                            Text(Language.get("ReviewedAt", alter: "تاريخ القرار: ") + formatDate(date))
                                .font(AdminType.caption1)
                                .foregroundStyle(AdminCommandInk.secondary)
                        }
                    }
                    
                    if !application.reviewedBy.isEmpty {
                        HStack {
                            Image(systemName: "person.badge.shield.checkmark.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(AdminSurface.primary)
                            Text(Language.get("ReviewedBy", alter: "المشرف: ") + application.reviewedBy)
                                .font(AdminType.caption1)
                                .foregroundStyle(AdminSurface.primaryText)
                        }
                    }
                    
                    if !application.reviewNotes.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(Language.get("ReviewNotes", alter: "ملاحظات المراجعة:"))
                                .font(AdminType.caption2Bold)
                                .foregroundStyle(AdminCommandInk.secondary)
                            Text(application.reviewNotes)
                                .font(AdminType.callout)
                                .foregroundStyle(AdminSurface.primaryText)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(AdminSurface.surface)

                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.55), lineWidth: 0.75)
                )
            }
        }
    }
    
    // MARK: - Tactical Decision Dock
    
    private var decisionDock: some View {
        HStack(spacing: 12) {
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                showingReviewSheet = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 16, weight: .bold))
                    Text(Language.get("Providers_TakeDecision_CTA", alter: "اتخاذ القرار الإداري"))
                        .font(AdminType.headline)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(
                    LinearGradient(
                        colors: [
                            ProviderTheme.pending,
                            ProviderTheme.pending.opacity(0.85)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: ProviderTheme.pending.opacity(0.35), radius: 10, x: 0, y: 4)
            }
            .buttonStyle(ProviderPressStyle())
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 20)
        .background(
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea()
                .overlay(alignment: .top) {
                    Divider()
                        .background(Color(uiColor: .ppSurfaceBorder).opacity(0.7))
                }
        )
    }
    
    // MARK: - Helpers
    
    private var isPending: Bool {
        let s = application.status.lowercased()
        return s == "pending" || s == "under_review" || s == "submitted" || s == "changes_requested" || s == "resubmitted" || s.isEmpty
    }
    
    private var resolvedName: String {
        ProviderApplicationsViewModel.resolveDisplayName(for: application)
    }
    
    private var nextMoveIcon: String {
        switch application.status.lowercased() {
        case "approved": return "checkmark.circle.fill"
        case "rejected": return "exclamationmark.octagon.fill"
        case "changes_requested": return "exclamationmark.bubble.fill"
        case "resubmitted": return "arrow.counterclockwise.circle.fill"
        case "under_review": return "hourglass.circle.fill"
        default: return "clock.arrow.circlepath"
        }
    }
    
    private var nextMoveText: String {
        switch application.status.lowercased() {
        case "approved":
            return Language.get("V10_Provider_ApprovedGuidance", alter: "تم قبول الطلب. تحقق من حالة الاشتراك والتفعيل بشكل مستقل.")
        case "rejected":
            return Language.get("Providers_NextMove_Rejected", alter: "تم رفض الطلب لعدم استيفاء الشروط المطلوبة. يمكن للمزود تقديم طلب جديد.")
        case "changes_requested":
            return Language.get("Providers_NextMove_ChangesRequested", alter: "تم إرسال طلب تعديلات ومستندات للمزود. بانتظار قيام المزود بتحديث بياناته وإعادة التقديم.")
        case "resubmitted":
            return Language.get("Providers_NextMove_Resubmitted", alter: "قام المزود بإعادة تقديم الطلب بعد معالجة الملاحظات. يرجى مراجعة التحديثات وإصدار القرار.")
        case "under_review":
            return Language.get("Providers_NextMove_UnderReview", alter: "الطلب قيد التدقيق الإداري. قم بفحص التراخيص والاتصال بالمتقدم لإصدار القرار.")
        default:
            return Language.get("Providers_NextMove_Pending", alter: "الطلب بانتظار اتخاذ القرار الإداري. راجع الملف واضغط زر اتخاذ القرار أدناه.")
        }
    }
    
    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: Language.currentLanguageCode())
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
    
    // MARK: - Subscription Lifecycle & Action Helpers
    
    private var resolvedProfileId: String {
        if !application.profileId.isEmpty {
            return application.profileId
        }
        if !application.applicationID.isEmpty {
            return application.applicationID
        }
        return application.userId
    }
    
    private func loadSubscription() {
        // The managed organization opens the existing, hash-bound term dossier.
        guard application.providerType != "organization" else { return }
        let profileId = resolvedProfileId
        guard !profileId.isEmpty else { return }
        guard !isLoadingSubscription else { return }
        isLoadingSubscription = true
        subscriptionError = nil
        subscriptionWorkspace = nil
        
        PPProviderService.shared().fetchSubscriptionWorkspace(["profileId": profileId]) { workspace, error in
            isLoadingSubscription = false
            if let error = error {
                subscriptionError = error.localizedDescription
                return
            }
            if let workspace = workspace as? [String: Any] {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    subscriptionWorkspace = workspace
                }
            }
        }
    }
    
    private func actionConfig(for action: String) -> (title: String, icon: String, color: Color) {
        switch action {
        case "pause":
            return (
                Language.get("PartnerSub_Action_pause", alter: "إيقاف مؤقت"),
                "pause.circle.fill",
                ProviderTheme.pending
            )
        case "activate":
            return (
                Language.get("PartnerSub_Action_activate", alter: "استئناف / تفعيل"),
                "play.circle.fill",
                ProviderTheme.approved
            )
        case "change_plan":
            return (
                Language.get("PartnerSub_Action_change_plan", alter: "تغيير / ترقية الباقة"),
                "arrow.triangle.2.circlepath.circle.fill",
                AdminSurface.primary
            )
        case "renew":
            return (
                Language.get("PartnerSub_Action_renew", alter: "تجديد الاشتراك"),
                "repeat.circle.fill",
                ProviderTheme.approved
            )
        case "cancel":
            return (
                Language.get("PartnerSub_Action_cancel", alter: "إلغاء الاشتراك"),
                "xmark.circle.fill",
                ProviderTheme.rejected
            )
        case "create":
            return (
                Language.get("PartnerSub_Action_create", alter: "بدء وتعيين باقة"),
                "plus.circle.fill",
                AdminSurface.primary
            )
        default:
            return (action, "gearshape.fill", AdminSurface.primary)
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
    
    private func localizedBillingInterval(_ interval: String) -> String {
        switch interval.lowercased() {
        case "monthly": return Language.get("Monthly", alter: "شهري")
        case "quarterly": return Language.get("Quarterly", alter: "ربع سنوي")
        case "semiannual": return Language.get("Semiannual", alter: "نصف سنوي")
        case "annual", "yearly": return Language.get("Yearly", alter: "سنوي")
        default: return interval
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

// MARK: - Subscription Action Item Model

private struct SubscriptionActionItem: Identifiable {
    let id = UUID()
    let action: String
}

// MARK: - UIKit PPSubscriptionDetailController Wrapper

private struct PPSSubscriptionDetailWrapper: UIViewControllerRepresentable {
    let profileId: String
    var actorUid: String = ""
    let onDismiss: () -> Void
    
    func makeUIViewController(context: Context) -> UINavigationController {
        let vc = PPSSubscriptionDetailController()
        vc.profileID = profileId
        vc.actorUID = actorUid
        vc.didClose = {
            onDismiss()
        }
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .pageSheet
        return nav
    }
    
    func updateUIViewController(_ uiViewController: UINavigationController, context: Context) {}
}

// MARK: - Provider Plan Selection Row View

private struct ProviderPlanSelectionRow: View {
    let plan: [String: Any]
    let isSelected: Bool
    let onSelect: () -> Void
    
    private var pid: String {
        (plan["id"] as? String) ?? ""
    }
    
    private var planName: String {
        let nameDict = plan["name"] as? [String: Any]
        return Language.isRTL() ? (nameDict?["ar"] as? String ?? pid) : (nameDict?["en"] as? String ?? pid)
    }
    
    private var commission: Double {
        (plan["commissionRate"] as? Double) ?? 0
    }
    
    private var price: Double {
        (plan["price"] as? Double) ?? (plan["price"] as? NSNumber)?.doubleValue ?? 0
    }
    
    private var currency: String {
        (plan["currency"] as? String) ?? "QAR"
    }
    
    private var interval: String {
        (plan["billingInterval"] as? String) ?? "monthly"
    }
    
    private var commissionText: String {
        let formatted = String(format: "%.1f", commission)
        let commLabel = Language.get("Commission", alter: "عمولة")
        return "\(formatted)% \(commLabel)"
    }
    
    private var priceText: String {
        let formatted = String(format: "%.2f", price)
        return "\(formatted) \(currency)"
    }
    
    var body: some View {
        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            onSelect()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(isSelected ? AdminSurface.primary : AdminCommandInk.secondary)
                
                VStack(alignment: .leading, spacing: 2) {
                    Text(planName)
                        .font(AdminType.subheadlineBold)
                        .foregroundStyle(AdminSurface.primaryText)
                    HStack(spacing: 8) {
                        if commission > 0 {
                            Text(commissionText)
                                .font(AdminType.caption2)
                                .foregroundStyle(ProviderTheme.approved)
                        }
                        if price > 0 {
                            Text(priceText)
                                .font(AdminType.caption2)
                                .foregroundStyle(AdminSurface.primary)
                        }
                        Text("· \(interval)")
                            .font(AdminType.caption2)
                            .foregroundStyle(AdminCommandInk.secondary)
                    }
                }
                Spacer()
            }
            .padding(12)
            .background(isSelected ? AdminSurface.primary.opacity(0.08) : AdminSurface.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isSelected ? AdminSurface.primary : Color(uiColor: .ppSurfaceBorder).opacity(0.4), lineWidth: isSelected ? 1.5 : 0.75)
            )
        }
        .buttonStyle(ProviderPressStyle())
    }
}

// MARK: - Provider Subscription Action Sheet View

private struct ProviderSubscriptionActionSheet: View {
    @Environment(\.dismiss) private var dismiss
    
    let action: String
    let profileId: String
    let partnerName: String
    let workspace: [String: Any]?
    let onActionExecuted: (String) -> Void
    
    @State private var selectedPlanId: String = ""
    @State private var reason: String = ""
    @State private var isSubmitting: Bool = false
    @State private var errorMessage: String? = nil
    
    private var partner: [String: Any]? {
        workspace?["partner"] as? [String: Any]
    }
    
    private var subscription: [String: Any]? {
        partner?["subscription"] as? [String: Any]
    }
    
    private var availablePlans: [[String: Any]] {
        (workspace?["plans"] as? [[String: Any]]) ?? []
    }
    
    private var requiresPlanSelection: Bool {
        ["create", "change_plan"].contains(action)
    }
    
    private var actionTitle: String {
        switch action {
        case "pause": return Language.get("PartnerSub_Action_pause", alter: "إيقاف مؤقت للاشتراك")
        case "activate": return Language.get("PartnerSub_Action_activate", alter: "استئناف وتفعيل الاشتراك")
        case "change_plan": return Language.get("PartnerSub_Action_change_plan", alter: "تغيير / ترقية الباقة")
        case "renew": return Language.get("PartnerSub_Action_renew", alter: "تجديد فترة الاشتراك")
        case "cancel": return Language.get("PartnerSub_Action_cancel", alter: "إلغاء الاشتراك")
        case "create": return Language.get("PartnerSub_Action_create", alter: "بدء وتعيين باقة جديدة")
        default: return action
        }
    }
    
    private var actionColor: Color {
        switch action {
        case "pause": return ProviderTheme.pending
        case "activate", "renew": return ProviderTheme.approved
        case "change_plan", "create": return AdminSurface.primary
        case "cancel": return ProviderTheme.rejected
        default: return AdminSurface.primary
        }
    }
    
    private var isFormValid: Bool {
        let trimmedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedReason.count < 3 || trimmedReason.count > 500 {
            return false
        }
        if requiresPlanSelection && selectedPlanId.isEmpty {
            return false
        }
        return true
    }
    
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    headerCard
                    
                    if let err = errorMessage {
                        errorBanner(err)
                    }
                    
                    if requiresPlanSelection {
                        planPickerSection
                    }
                    
                    reasonSection
                    
                    confirmButton
                }
                .padding(16)
            }
            .background(AdminSurface.background.ignoresSafeArea())
            .navigationTitle(actionTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Language.get("Cancel", alter: "إلغاء")) {
                        dismiss()
                    }
                    .font(AdminType.caption1)
                    .foregroundStyle(AdminCommandInk.secondary)
                }
            }
            .onAppear {
                if selectedPlanId.isEmpty {
                    if let first = availablePlans.first, let pid = first["id"] as? String {
                        selectedPlanId = pid
                    }
                }
            }
        }
    }
    
    private var headerCard: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(actionColor.opacity(0.12))
                    .frame(width: 44, height: 44)
                Image(systemName: actionIcon)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(actionColor)
            }
            
            VStack(alignment: .leading, spacing: 3) {
                Text(actionTitle)
                    .font(AdminType.headline)
                    .foregroundStyle(AdminSurface.primaryText)
                Text(Language.get("Provider", alter: "المزود") + ": \(partnerName)")
                    .font(AdminType.caption1)
                    .foregroundStyle(AdminCommandInk.secondary)
            }
            Spacer()
        }
        .padding(14)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
    
    @ViewBuilder
    private func errorBanner(_ err: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(ProviderTheme.rejected)
            Text(err)
                .font(AdminType.caption1Bold)
                .foregroundStyle(ProviderTheme.rejected)
            Spacer()
        }
        .padding(12)
        .background(ProviderTheme.rejected.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
    
    private var planPickerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Language.get("PartnerSub_ChoosePlan", alter: "اختر الباقة المطلوبة"))
                .font(AdminType.caption2Bold)
                .foregroundStyle(AdminCommandInk.secondary)
            
            if availablePlans.isEmpty {
                Text(Language.get("PartnerSub_NoPlans", alter: "لا توجد باقات متاحة حالياً"))
                    .font(AdminType.caption1)
                    .foregroundStyle(AdminCommandInk.secondary)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                ForEach(Array(availablePlans.enumerated()), id: \.offset) { _, plan in
                    let pid = (plan["id"] as? String) ?? ""
                    ProviderPlanSelectionRow(
                        plan: plan,
                        isSelected: selectedPlanId == pid,
                        onSelect: { selectedPlanId = pid }
                    )
                }
            }
        }
    }
    
    private var reasonSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(Language.get("Reason", alter: "سبب ومبرر الإجراء (للتدقيق الإداري)"))
                    .font(AdminType.caption2Bold)
                    .foregroundStyle(AdminCommandInk.secondary)
                Spacer()
                Text("\(reason.trimmingCharacters(in: .whitespacesAndNewlines).count)/500")
                    .font(AdminType.caption2)
                    .foregroundStyle(reason.count >= 3 ? AdminCommandInk.secondary : ProviderTheme.pending)
            }
            
            // Quick Reason Chips
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(quickReasonTemplates, id: \.self) { item in
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            reason = item
                        } label: {
                            Text(item)
                                .font(AdminType.caption2)
                                .foregroundStyle(reason == item ? Color.white : AdminSurface.primaryText)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(reason == item ? AdminSurface.primary : AdminSurface.surface, in: Capsule())
                                .overlay(
                                    Capsule()
                                        .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.5), lineWidth: 0.5)
                                )
                        }
                        .buttonStyle(ProviderPressStyle())
                    }
                }
                .padding(.horizontal, 2)
            }
            
            TextEditor(text: $reason)
                .frame(minHeight: 80)
                .padding(8)
                .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.6), lineWidth: 0.75)
                )
        }
    }
    
    private var confirmButton: some View {
        Button {
            executeCommand()
        } label: {
            HStack(spacing: 8) {
                if isSubmitting {
                    ProgressView()
                        .tint(.white)
                } else {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 15, weight: .bold))
                    Text(Language.get("ConfirmAndExecute", alter: "تأكيد وتنفيذ الإجراء"))
                        .font(AdminType.calloutBold)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .foregroundStyle(Color.white)
            .background(
                isFormValid && !isSubmitting ? actionColor : Color.gray.opacity(0.4),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
        }
        .disabled(!isFormValid || isSubmitting)
        .buttonStyle(ProviderPressStyle())
        .padding(.top, 8)
    }
    
    private var actionIcon: String {
        switch action {
        case "pause": return "pause.circle.fill"
        case "activate": return "play.circle.fill"
        case "change_plan": return "arrow.triangle.2.circlepath.circle.fill"
        case "renew": return "repeat.circle.fill"
        case "cancel": return "xmark.circle.fill"
        case "create": return "plus.circle.fill"
        default: return "gearshape.fill"
        }
    }
    
    private var quickReasonTemplates: [String] {
        switch action {
        case "pause":
            return [
                Language.get("PartnerSub_Reason_TempRequest", alter: "بناءً على طلب الشريك المؤقت"),
                Language.get("PartnerSub_Reason_SeasonalBreak", alter: "توقف موسمي مجدول"),
                Language.get("PartnerSub_Reason_ComplianceHold", alter: "تعليق إداري مؤقت لتدقيق الأوراق")
            ]
        case "activate":
            return [
                Language.get("PartnerSub_Reason_AuditCleared", alter: "استكمال التدقيق واستئناف النشاط"),
                Language.get("PartnerSub_Reason_PartnerResume", alter: "استئناف العمل بطلب المزود"),
                Language.get("PartnerSub_Reason_TermsApproved", alter: "اعتماد الشروط وتفعيل الباقة")
            ]
        case "change_plan":
            return [
                Language.get("PartnerSub_Reason_UpgradeTier", alter: "ترقية الباقة لزيادة الامتيازات"),
                Language.get("PartnerSub_Reason_VolumeGrowth", alter: "تعديل الشروط لنمو حجم الأعمال"),
                Language.get("PartnerSub_Reason_FleetExpand", alter: "توسيع التغطية والأسطول")
            ]
        case "renew":
            return [
                Language.get("PartnerSub_Reason_RegularRenewal", alter: "تجديد دوري معتمد للاشتراك"),
                Language.get("PartnerSub_Reason_PaymentSettled", alter: "سداد المستحقات وتمديد المدة"),
                Language.get("PartnerSub_Reason_AnnualReup", alter: "تجديد سنوي وفق العقد")
            ]
        case "cancel":
            return [
                Language.get("PartnerSub_Reason_PartnerExit", alter: "إنهاء التعاقد بطلب الطرفين"),
                Language.get("PartnerSub_Reason_Inactivity", alter: "إلغاء لعدم النشاط التجاري"),
                Language.get("PartnerSub_Reason_PolicyViolation", alter: "إلغاء إداري لمخالفة اللائحة")
            ]
        case "create":
            return [
                Language.get("PartnerSub_Reason_NewOnboarding", alter: "تعيين الباقة الأولية للمزود الجديد"),
                Language.get("PartnerSub_Reason_ApprovalActivation", alter: "تفعيل الاشتراك إثر اعتماد ملف الانضمام"),
                Language.get("PartnerSub_Reason_ContractStart", alter: "بدء التعاقد الرسمي")
            ]
        default:
            return [Language.get("PartnerSub_Reason_AdminDecision", alter: "قرار إداري معتمد")]
        }
    }
    
    private func executeCommand() {
        guard isFormValid, !isSubmitting else { return }
        isSubmitting = true
        errorMessage = nil
        
        let trimmedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        let currentVersion = (partner?["version"] as? Int) ?? (partner?["version"] as? NSNumber)?.intValue ?? 0
        
        var payload: [String: Any] = [
            "profileId": profileId,
            "action": action,
            "expectedVersion": currentVersion,
            "reason": trimmedReason,
            "idempotencyKey": UUID().uuidString.lowercased()
        ]
        
        if requiresPlanSelection {
            payload["planId"] = selectedPlanId
            if let matchingPlan = availablePlans.first(where: { ($0["id"] as? String) == selectedPlanId }),
               let hash = matchingPlan["planHash"] as? String {
                payload["expectedPlanHash"] = hash
            }
        }
        
        PPProviderService.shared().executeSubscriptionCommand(payload) { result, error in
            isSubmitting = false
            if let error = error {
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                errorMessage = error.localizedDescription
                return
            }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            onActionExecuted(action)
            dismiss()
        }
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

// MARK: - Provider Review Decision Modal Sheet

private struct ProviderReviewDecisionSheet: View {
    let application: PPProviderApplication
    @ObservedObject var viewModel: ProviderApplicationsViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    
    @State private var selectedDecision: String = "approved"
    @State private var notesText: String = ""
    @State private var selectedRejectionCode: String = "REGULATORY_NON_COMPLIANCE"
    @State private var selectedTemplateIds: Set<String> = []
    @State private var structuredFindings: [[String: Any]] = []
    @State private var isSubmitting = false
    
    var body: some View {
        ZStack {
            AdminSurface.background.ignoresSafeArea()
            VStack(spacing: 0) {
                AdminSovereignNavigationBar(
                    title: Language.get("Providers_Decision_NavTitle", alter: nil),
                    isModal: true,
                    showsTopFade: false,
                    onBack: { dismiss() }
                ) { EmptyView() }

                ScrollView {
                    VStack(spacing: 20) {
                        // Header Guidance
                        VStack(spacing: 6) {
                            Text(Language.get("Providers_Decision_Title", alter: "إصدار القرار الإداري"))
                                .font(AdminType.title2)
                                .foregroundStyle(AdminSurface.primaryText)
                                .multilineTextAlignment(.center)
                                .accessibilityAddTraits(.isHeader)
                            
                            Text(Language.get("Providers_Decision_Subtitle", alter: "اختر حالة الاعتماد وأدخل الملاحظات التي ستسجل في سجل التدقيق السحابي."))
                                .font(AdminType.caption1)
                                .foregroundStyle(AdminCommandInk.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .padding(.top, 10)
                        
                        // Decision Targets
                        VStack(spacing: 10) {
                            decisionOptionTile(
                                id: "approved",
                                title: Language.get("Providers_Approve_Option", alter: "اعتماد وتفعيل المزود"),
                                subtitle: Language.get("Providers_Approve_Desc", alter: "تفعيل المتجر في التطبيق ومنح صلاحيات مزود الخدمة."),
                                color: ProviderTheme.approved,
                                icon: "checkmark.seal.fill"
                            )
                            
                            decisionOptionTile(
                                id: "under_review",
                                title: Language.get("Providers_UnderReview_Option", alter: "تعيين قيد التدقيق"),
                                subtitle: Language.get("Providers_UnderReview_Desc", alter: "الإبقاء على الطلب قيد الفحص الإضافي والتواصل."),
                                color: ProviderTheme.pending,
                                icon: "hourglass.circle.fill"
                            )
                            
                            decisionOptionTile(
                                id: "changes_requested",
                                title: Language.get("Providers_ChangesRequested_Option", alter: "طلب تعديلات ومستندات"),
                                subtitle: Language.get("Providers_ChangesRequested_Desc", alter: "إرجاع الطلب للمزود مع تسجيل الملاحظات والنواقص المطلوبة."),
                                color: ProviderTheme.changesRequested,
                                icon: "exclamationmark.bubble.fill"
                            )
                            
                            decisionOptionTile(
                                id: "rejected",
                                title: Language.get("Providers_Reject_Option", alter: "رفض الطلب"),
                                subtitle: Language.get("Providers_Reject_Desc", alter: "رفض الانضمام مع إرسال سبب الرفض إلى المتقدم."),
                                color: ProviderTheme.rejected,
                                icon: "xmark.octagon.fill"
                            )
                        }
                        
                        // Contextual Templates / Taxonomy Bar
                        if selectedDecision == "changes_requested" {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 6) {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(ProviderTheme.changesRequested)
                                    Text(Language.get("Providers_QuickFindings_Title", alter: "نماذج وملاحظات سريعة جاهزة للتعديل:"))
                                        .font(AdminType.caption2Bold)
                                        .foregroundStyle(AdminSurface.primaryText)
                                }
                                
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(standardFindingTemplates) { template in
                                            let isSelected = selectedTemplateIds.contains(template.id)
                                            Button {
                                                applyFindingTemplate(template)
                                            } label: {
                                                HStack(spacing: 4) {
                                                    Image(systemName: isSelected ? "checkmark.circle.fill" : "plus.circle")
                                                        .font(.system(size: 11, weight: .bold))
                                                    Text(template.localizedTitle)
                                                        .font(AdminType.caption2Bold)
                                                }
                                                .foregroundStyle(isSelected ? .white : ProviderTheme.changesRequested)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 6)
                                                .background(
                                                    isSelected ? ProviderTheme.changesRequested : ProviderTheme.changesRequested.opacity(0.12),
                                                    in: Capsule()
                                                )
                                            }
                                            .buttonStyle(ProviderPressStyle())
                                        }
                                    }
                                }
                            }
                        } else if selectedDecision == "rejected" {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 6) {
                                    Image(systemName: "shield.slash.fill")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(ProviderTheme.rejected)
                                    Text(Language.get("Providers_RejectionTaxonomy_Title", alter: "التصنيف الرسمي لسبب الرفض:"))
                                        .font(AdminType.caption2Bold)
                                        .foregroundStyle(AdminSurface.primaryText)
                                }
                                
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(standardRejectionTaxonomy) { item in
                                            let isSelected = selectedRejectionCode == item.code
                                            Button {
                                                applyRejectionTaxonomy(item)
                                            } label: {
                                                HStack(spacing: 4) {
                                                    if isSelected {
                                                        Image(systemName: "checkmark")
                                                            .font(.system(size: 10, weight: .bold))
                                                    }
                                                    Text(item.localizedTitle)
                                                        .font(AdminType.caption2Bold)
                                                }
                                                .foregroundStyle(isSelected ? .white : ProviderTheme.rejected)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 6)
                                                .background(
                                                    isSelected ? ProviderTheme.rejected : ProviderTheme.rejected.opacity(0.12),
                                                    in: Capsule()
                                                )
                                            }
                                            .buttonStyle(ProviderPressStyle())
                                        }
                                    }
                                }
                            }
                        }
                        
                        // Notes Field
                        VStack(alignment: .leading, spacing: 6) {
                            Text(Language.get("ReviewNotes", alter: "ملاحظات القرار / سبب الرفض"))
                                .font(AdminType.caption2Bold)
                                .foregroundStyle(AdminSurface.primaryText)
                            
                            TextEditor(text: $notesText)
                                .font(AdminType.callout)
                                .foregroundStyle(AdminSurface.primaryText)
                                .multilineTextAlignment(.leading)
                                .scrollContentBackground(.hidden)
                                .accessibilityLabel(Language.get("ReviewNotes", alter: nil))
                                .frame(minHeight: 100)
                                .padding(8)
                                .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.6), lineWidth: 0.75)
                                )
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        
                        // Submit Button
                        Button {
                            submitDecision()
                        } label: {
                            HStack(spacing: 8) {
                                if isSubmitting {
                                    ProgressView()
                                        .tint(.white)
                                } else {
                                    Image(systemName: "lock.shield.fill")
                                        .font(.system(size: 15, weight: .bold))
                                    Text(Language.get("ConfirmDecision", alter: "تأكيد وتسجيل القرار"))
                                        .font(AdminType.headline)
                                }
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(decisionButtonColor)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .shadow(color: decisionButtonColor.opacity(0.35), radius: 8, x: 0, y: 3)
                        }
                        .buttonStyle(ProviderPressStyle())
                        .disabled(isSubmitting)
                    }
                    .padding(20)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .environment(\.locale, Locale(identifier: Language.isRTL() ? "ar_QA" : "en_QA"))
    }
    
    private func decisionOptionTile(id: String, title: String, subtitle: String, color: Color, icon: String) -> some View {
        let isSelected = selectedDecision == id
        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.8)) {
                selectedDecision = id
            }
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(color.opacity(isSelected ? 0.20 : 0.10))
                        .frame(width: 42, height: 42)
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(color)
                }
                
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(AdminType.headline)
                        .foregroundStyle(AdminSurface.primaryText)
                    Text(subtitle)
                        .font(AdminType.caption2)
                        .foregroundStyle(AdminCommandInk.secondary)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(isSelected ? color : AdminCommandInk.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(isSelected ? color.opacity(0.08) : AdminSurface.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(isSelected ? color.opacity(0.6) : Color(uiColor: .ppSurfaceBorder).opacity(0.5), lineWidth: isSelected ? 1.5 : 0.75)
            )
        }
        .buttonStyle(ProviderPressStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
    
    private var decisionButtonColor: Color {
        switch selectedDecision {
        case "approved": return ProviderTheme.approved
        case "rejected": return ProviderTheme.rejected
        case "changes_requested": return ProviderTheme.changesRequested
        default: return ProviderTheme.pending
        }
    }
    
    private func applyFindingTemplate(_ template: QuickFindingTemplate) {
        UISelectionFeedbackGenerator().selectionChanged()
        if selectedTemplateIds.contains(template.id) {
            selectedTemplateIds.remove(template.id)
            structuredFindings.removeAll { ($0["id"] as? String) == template.id }
            notesText = structuredFindings.compactMap { $0["description"] as? String }.joined(separator: "\n\n")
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
        if notesText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || standardRejectionTaxonomy.contains(where: { notesText.contains($0.localizedTitle) }) {
            notesText = textToSet
        }
    }
    
    private func submitDecision() {
        let trimmed = notesText.trimmingCharacters(in: .whitespacesAndNewlines)
        if selectedDecision == "rejected" && trimmed.isEmpty {
            PPAlertHelper.showWarning(in: nil, title: Language.get("Attention", alter: "تنبيه"), subtitle: Language.get("Providers_RejectReasonRequired", alter: "يرجى كتابة سبب الرفض لتوضيحه لمقدم الطلب."))
            return
        }
        if selectedDecision == "changes_requested" && trimmed.isEmpty {
            PPAlertHelper.showWarning(in: nil, title: Language.get("Attention", alter: "تنبيه"), subtitle: Language.get("Providers_ChangesReasonRequired", alter: "يرجى كتابة الملاحظات والتعديلات المطلوبة لمقدم الطلب."))
            return
        }
        
        isSubmitting = true
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        
        let currentVersion = NSNumber(value: application.version > 0 ? application.version : 1)
        viewModel.submitReview(
            appID: application.applicationID,
            decision: selectedDecision,
            notes: trimmed,
            rejectionCode: selectedDecision == "rejected" ? selectedRejectionCode : nil,
            reviewFindings: selectedDecision == "changes_requested" && !structuredFindings.isEmpty ? structuredFindings : nil,
            expectedVersion: currentVersion
        ) { success in
            Task { @MainActor in
                isSubmitting = false
                if success {
                    dismiss()
                }
            }
        }
    }
}

// MARK: - Document Inspection & Verification Sheet

private struct PPDocumentInspectionSheet: View {
    let application: PPProviderApplication
    let documentItem: PPDocumentInspectionItem
    @ObservedObject var viewModel: ProviderApplicationsViewModel
    @Environment(\.dismiss) private var dismiss
    
    @State private var currentZoom: CGFloat = 1.0
    @State private var rotationAngle: Double = 0.0
    @State private var activeDecisionMode: DecisionMode? = nil
    @State private var findingText: String = ""
    @State private var expiryDate: Date = Calendar.current.date(byAdding: .year, value: 1, to: Date()) ?? Date()
    @State private var isSubmitting = false
    @State private var errorMessage: String? = nil
    
    private enum DecisionMode {
        case verify
        case requestChanges
        case reject
    }
    
    var body: some View {
        NavigationView {
            ZStack {
                AdminSurface.background.ignoresSafeArea()
                
                VStack(spacing: 0) {
                    // Document Toolbar: Zoom, Rotate, External View
                    inspectionToolbar
                    
                    // Main Document Canvas
                    ScrollView([.horizontal, .vertical]) {
                        documentVisualCanvas
                    }
                    
                    // Status / Stamp Callout if verified, changes_required, or rejected
                    documentMetadataCallout
                    
                    // Inline Decision Dock
                    decisionActionDock
                }
            }
            .navigationTitle(documentItem.localizedTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Language.get("Close", alter: "إغلاق")) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if !documentItem.fileUrl.isEmpty, let url = URL(string: documentItem.fileUrl) {
                        Link(destination: url) {
                            Image(systemName: "arrow.up.right.square")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(AdminSurface.primary)
                        }
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
        .alert(isPresented: Binding(get: { errorMessage != nil }, set: { _ in errorMessage = nil })) {
            Alert(
                title: Text(Language.get("Notice", alter: "تنبيه")),
                message: Text(errorMessage ?? ""),
                dismissButton: .default(Text(Language.get("OK", alter: "حسنًا")))
            )
        }
    }
    
    private var inspectionToolbar: some View {
        HStack(spacing: 12) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.spring(response: 0.3)) {
                    rotationAngle += 90
                    if rotationAngle >= 360 { rotationAngle = 0 }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "rotate.right.fill")
                        .font(.system(size: 12, weight: .bold))
                    Text(Language.get("Rotate", alter: "تدوير"))
                        .font(AdminType.caption2Bold)
                }
                .foregroundStyle(AdminSurface.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(AdminSurface.primary.opacity(0.10), in: Capsule())
            }
            .buttonStyle(ProviderPressStyle())
            
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.spring(response: 0.3)) {
                    currentZoom = (currentZoom == 1.0) ? 2.0 : 1.0
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: currentZoom > 1.0 ? "minus.magnifyingglass" : "plus.magnifyingglass")
                        .font(.system(size: 12, weight: .bold))
                    Text(currentZoom > 1.0 ? Language.get("ResetZoom", alter: "إعادة الضبط") : Language.get("Zoom", alter: "تكبير"))
                        .font(AdminType.caption2Bold)
                }
                .foregroundStyle(AdminSurface.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(AdminSurface.primary.opacity(0.10), in: Capsule())
            }
            .buttonStyle(ProviderPressStyle())
            
            Spacer()
            
            Text(documentItem.fileName)
                .font(AdminType.caption2)
                .foregroundStyle(AdminCommandInk.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(AdminSurface.surface)
        .overlay(alignment: .bottom) {
            Divider()
        }
    }
    
    private var documentVisualCanvas: some View {
        ZStack {
            if documentItem.fileUrl.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "doc.questionmark.fill")
                        .font(.system(size: 48))
                        .foregroundStyle(AdminCommandInk.tertiary)
                    Text(Language.get("Providers_Doc_NoUrl", alter: "رابط المستند غير متوفر في السجل"))
                        .font(AdminType.callout)
                        .foregroundStyle(AdminCommandInk.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 320)
            } else if isImageURL(documentItem.fileUrl) {
                AdminRemoteImage(
                    urlString: documentItem.fileUrl,
                    contentMode: .fit
                ) {
                    documentFallbackPreview
                }
                .scaleEffect(currentZoom)
                .rotationEffect(.degrees(rotationAngle))
                .gesture(
                    MagnificationGesture()
                        .onChanged { val in currentZoom = max(0.8, min(val, 4.0)) }
                )
                .padding(16)
                .frame(maxWidth: .infinity, minHeight: 320)
            } else {
                documentFallbackPreview
            }
        }
        .frame(maxWidth: .infinity, minHeight: 360)
        .background(AdminSurface.background)
    }
    
    private var documentFallbackPreview: some View {
        VStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(AdminSurface.surface)
                    .frame(width: 140, height: 180)
                    .shadow(color: Color.black.opacity(0.06), radius: 8, x: 0, y: 3)
                VStack(spacing: 8) {
                    Image(systemName: "doc.richtext.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(AdminSurface.primary)
                    Text("PDF / DOC")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(AdminSurface.primaryText)
                }
            }
            .scaleEffect(currentZoom)
            .rotationEffect(.degrees(rotationAngle))
            
            if let url = URL(string: documentItem.fileUrl) {
                Link(destination: url) {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.up.right.square.fill")
                            .font(.system(size: 13, weight: .bold))
                        Text(Language.get("Providers_Doc_OpenExternal", alter: "فتح الوثيقة في المستعرض الكامل"))
                            .font(AdminType.captionBold)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(AdminSurface.primary, in: Capsule())
                }
            }
        }
        .padding(32)
    }
    
    @ViewBuilder
    private var documentMetadataCallout: some View {
        if documentItem.status.lowercased() == "verified" {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(ProviderTheme.approved)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Language.get("Providers_Doc_VerifiedBanner", alter: "مستند موثق ومعتمد رسميًا"))
                        .font(AdminType.calloutBold)
                        .foregroundStyle(ProviderTheme.approved)
                    if let stamp = documentItem.checksum, !stamp.isEmpty {
                        Text("SHA-256: \(stamp)")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(AdminCommandInk.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
            }
            .padding(12)
            .background(ProviderTheme.approved.opacity(0.10))
        } else if documentItem.status.lowercased() == "changes_required" {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(ProviderTheme.changesRequested)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Language.get("Providers_Doc_ChangesBanner", alter: "مطلوب إجراء تعديل من المزود"))
                        .font(AdminType.calloutBold)
                        .foregroundStyle(ProviderTheme.changesRequested)
                    if let f = documentItem.reviewFinding, !f.isEmpty {
                        Text(f)
                            .font(AdminType.caption1)
                            .foregroundStyle(AdminSurface.primaryText)
                    }
                }
                Spacer()
            }
            .padding(12)
            .background(ProviderTheme.changesRequested.opacity(0.10))
        } else if documentItem.status.lowercased() == "rejected" {
            HStack(spacing: 10) {
                Image(systemName: "xmark.octagon.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(ProviderTheme.rejected)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Language.get("Providers_Doc_RejectedBanner", alter: "تم رفض هذا المستند رسميًا"))
                        .font(AdminType.calloutBold)
                        .foregroundStyle(ProviderTheme.rejected)
                    if let f = documentItem.reviewFinding, !f.isEmpty {
                        Text(f)
                            .font(AdminType.caption1)
                            .foregroundStyle(AdminSurface.primaryText)
                    }
                }
                Spacer()
            }
            .padding(12)
            .background(ProviderTheme.rejected.opacity(0.10))
        }
    }
    
    private var decisionActionDock: some View {
        VStack(spacing: 12) {
            Divider()
            
            if let mode = activeDecisionMode {
                // Interactive Form according to mode
                VStack(alignment: .leading, spacing: 10) {
                    switch mode {
                    case .verify:
                        VStack(alignment: .leading, spacing: 6) {
                            Text(Language.get("Providers_Doc_ExpiryTitle", alter: "تاريخ انتهاء صلاحية الترخيص (اختياري)"))
                                .font(AdminType.caption2Bold)
                                .foregroundStyle(AdminSurface.primaryText)
                            DatePicker(
                                "",
                                selection: $expiryDate,
                                in: Date()...,
                                displayedComponents: .date
                            )
                            .datePickerStyle(.compact)
                            .labelsHidden()
                        }
                    case .requestChanges:
                        VStack(alignment: .leading, spacing: 6) {
                            Text(Language.get("Providers_Doc_FindingRequired", alter: "سبب طلب التعديل (مطلوب):"))
                                .font(AdminType.caption2Bold)
                                .foregroundStyle(AdminSurface.primaryText)
                            
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(quickDocFindingChips, id: \.self) { chip in
                                        Button {
                                            UISelectionFeedbackGenerator().selectionChanged()
                                            findingText = chip
                                        } label: {
                                            Text(chip)
                                                .font(AdminType.caption2)
                                                .foregroundStyle(findingText == chip ? .white : ProviderTheme.changesRequested)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 4)
                                                .background(
                                                    findingText == chip ? ProviderTheme.changesRequested : ProviderTheme.changesRequested.opacity(0.12),
                                                    in: Capsule()
                                                )
                                        }
                                        .buttonStyle(ProviderPressStyle())
                                    }
                                }
                            }
                            
                            TextField(
                                Language.get("Providers_Doc_FindingPlaceholder", alter: "مثال: الصورة غير واضحة أو الختم منتهي..."),
                                text: $findingText
                            )
                            .textFieldStyle(.roundedBorder)
                        }
                    case .reject:
                        VStack(alignment: .leading, spacing: 6) {
                            Text(Language.get("Providers_Doc_RejectionRequired", alter: "سبب رفض المستند (مطلوب):"))
                                .font(AdminType.caption2Bold)
                                .foregroundStyle(AdminSurface.primaryText)
                            
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(quickDocRejectionChips, id: \.self) { chip in
                                        Button {
                                            UISelectionFeedbackGenerator().selectionChanged()
                                            findingText = chip
                                        } label: {
                                            Text(chip)
                                                .font(AdminType.caption2)
                                                .foregroundStyle(findingText == chip ? .white : ProviderTheme.rejected)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 4)
                                                .background(
                                                    findingText == chip ? ProviderTheme.rejected : ProviderTheme.rejected.opacity(0.12),
                                                    in: Capsule()
                                                )
                                        }
                                        .buttonStyle(ProviderPressStyle())
                                    }
                                }
                            }
                            
                            TextField(
                                Language.get("Providers_Doc_RejectionPlaceholder", alter: "مثال: المستند مزور أو لا يطابق السجلات الرسمية..."),
                                text: $findingText
                            )
                            .textFieldStyle(.roundedBorder)
                        }
                    }
                    
                    HStack(spacing: 10) {
                        Button {
                            withAnimation { activeDecisionMode = nil }
                        } label: {
                            Text(Language.get("Cancel", alter: "إلغاء"))
                                .font(AdminType.captionBold)
                                .foregroundStyle(AdminCommandInk.secondary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(AdminSurface.control, in: Capsule())
                        }
                        
                        Spacer()
                        
                        Button {
                            submitDecision(for: mode)
                        } label: {
                            HStack(spacing: 6) {
                                if isSubmitting {
                                    ProgressView()
                                        .tint(.white)
                                } else {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 13, weight: .bold))
                                    Text(Language.get("Confirm", alter: "تأكيد وتنفيذ القرار"))
                                        .font(AdminType.captionBold)
                                }
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(decisionColor(for: mode), in: Capsule())
                        }
                        .disabled(isSubmitting)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            } else {
                // 3 Action Buttons
                HStack(spacing: 10) {
                    // Verify
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        withAnimation { activeDecisionMode = .verify }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "checkmark.shield.fill")
                                .font(.system(size: 12, weight: .bold))
                            Text(Language.get("Verify", alter: "اعتماد وتوثيق"))
                                .font(AdminType.captionBold)
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(ProviderTheme.approved, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(ProviderPressStyle())
                    
                    // Request Changes
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        withAnimation { activeDecisionMode = .requestChanges }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "exclamationmark.bubble.fill")
                                .font(.system(size: 12, weight: .bold))
                            Text(Language.get("RequestChanges", alter: "طلب تعديل"))
                                .font(AdminType.captionBold)
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(ProviderTheme.changesRequested, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(ProviderPressStyle())
                    
                    // Reject
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        withAnimation { activeDecisionMode = .reject }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "xmark.octagon.fill")
                                .font(.system(size: 12, weight: .bold))
                            Text(Language.get("Reject", alter: "رفض"))
                                .font(AdminType.captionBold)
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(ProviderTheme.rejected, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(ProviderPressStyle())
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
        }
        .background(AdminSurface.surface)
    }
    
    private func decisionColor(for mode: DecisionMode) -> Color {
        switch mode {
        case .verify: return ProviderTheme.approved
        case .requestChanges: return ProviderTheme.changesRequested
        case .reject: return ProviderTheme.rejected
        }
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
            let formatter = ISO8601DateFormatter()
            expiryISO = formatter.string(from: expiryDate)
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
        
        isSubmitting = true
        let appId = application.applicationID.isEmpty ? application.userId : application.applicationID
        PPProviderService.shared().reviewApplicationDocument(
            appId,
            documentType: documentItem.type,
            decision: decision,
            finding: finding,
            expiryDate: expiryISO
        ) { result, error in
            DispatchQueue.main.async {
                isSubmitting = false
                if let error = error {
                    errorMessage = error.localizedDescription
                } else {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    viewModel.fetch()
                    dismiss()
                }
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
        
        let host = UIHostingController(rootView: AdminProvidersView { [weak self] in
            guard let self = self else {
                PPAdminNavigationFallback.popOrDismiss()
                return
            }
            PPAdminNavigationFallback.popOrDismiss(from: self)
        }.ignoresSafeArea())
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
        }.ignoresSafeArea())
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
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: row.statusSymbol)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(row.statusTone)
                    .frame(width: 48, height: 48)
                    .background(row.statusTone.opacity(0.12), in: RoundedRectangle(cornerRadius: 15))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(accessReviewText(row.status))
                        .font(PPBrandFont.bold(size: 23, relativeTo: .title2))
                        .foregroundStyle(AdminSurface.primaryText)
                        .accessibilityAddTraits(.isHeader)
                    Text(accessReviewText("revision") + " " + String(row.revision))
                        .font(PPBrandFont.medium(size: 12, relativeTo: .caption))
                        .foregroundStyle(AdminSurface.secondaryText)
                }
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(accessReviewText("applicant"))
                    .font(PPBrandFont.medium(size: 13, relativeTo: .caption))
                    .foregroundStyle(AdminSurface.secondaryText)
                Text(row.id)
                    .font(PPBrandFont.medium(size: 15, relativeTo: .body))
                    .foregroundStyle(AdminSurface.primaryText)
                    .environment(\.layoutDirection, .leftToRight)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 13))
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
        HStack(alignment: .top, spacing: 13) {
            Image(systemName: "person.badge.shield.checkmark")
                .font(.system(size: 25, weight: .medium))
                .foregroundStyle(AdminSurface.primary)
                .frame(width: 52, height: 52)
                .background(AdminSurface.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 16))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(l("subtitle"))
                    .font(PPBrandFont.medium(size: 16, relativeTo: .body))
                    .foregroundStyle(AdminSurface.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if verified {
                    Text(l("loadedRequests") + " · " + rows.count.formatted())
                        .font(PPBrandFont.bold(size: 14, relativeTo: .caption))
                        .foregroundStyle(AdminSurface.secondaryText)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 20))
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
