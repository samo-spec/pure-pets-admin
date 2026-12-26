//
//  UsersListView.swift
//  PurePetsAdmin
//
//  Reimagined from absolute first principles: Category-defining Customer Operations &
//  Identity Intelligence Horizon. A studio-grade flagship interface with unprecedented
//  spatial telemetry, real-time live synchronization, comprehensive customer dossier inspection,
//  instant walk-in onboarding, and deep access/restriction control.
//

import SwiftUI
import UIKit
import FirebaseFirestore
import FirebaseAuth
import FirebaseCore

// MARK: - Customer Status Model

enum CustomerAccountStatus: String, CaseIterable, Identifiable, Sendable {
    case active = "active"
    case pendingReview = "pending_review"
    case disabled = "disabled"
    case blocked = "blocked"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .active:
            return Language.get("MissionControl_Customers_Status_Active", alter: "نشط ومؤكد")
        case .pendingReview:
            return Language.get("MissionControl_Customers_Status_PendingReview", alter: "قيد المراجعة")
        case .disabled:
            return Language.get("MissionControl_Customers_Status_Disabled", alter: "معطّل")
        case .blocked:
            return Language.get("MissionControl_Customers_Status_Blocked", alter: "محظور")
        }
    }

    var icon: String {
        switch self {
        case .active: return "checkmark.seal.fill"
        case .pendingReview: return "clock.badge.exclamationmark.fill"
        case .disabled: return "slash.circle.fill"
        case .blocked: return "nosign"
        }
    }

    var color: Color {
        switch self {
        case .active: return Color(uiColor: .ppSuccess)
        case .pendingReview: return Color(uiColor: .ppWarning)
        case .disabled: return Color(uiColor: .ppTextSecondary)
        case .blocked: return Color(uiColor: .ppError)
        }
    }
}

// MARK: - Customer Account Model

struct PPCustomerAccountModel: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let email: String
    let phone: String
    let photoURL: String?
    let status: CustomerAccountStatus
    let isVerified: Bool
    let isOnline: Bool
    let lastSeen: Date?
    let createdAt: Date?
    let accountType: String
    let features: [String: Bool]
    let restrictions: [String: Bool]

    var countryFlag: String? {
        let digits = phone.filter { "0123456789+".contains($0) }
        if digits.hasPrefix("+974") || digits.hasPrefix("00974") { return "🇶🇦" }
        if digits.hasPrefix("+971") || digits.hasPrefix("00971") { return "🇦🇪" }
        if digits.hasPrefix("+966") || digits.hasPrefix("00966") { return "🇸🇦" }
        if digits.hasPrefix("+965") || digits.hasPrefix("00965") { return "🇰🇼" }
        if digits.hasPrefix("+968") || digits.hasPrefix("00968") { return "🇴🇲" }
        if digits.hasPrefix("+973") || digits.hasPrefix("00973") { return "🇧🇭" }
        if digits.hasPrefix("+20") || digits.hasPrefix("0020") { return "🇪🇬" }
        if digits.hasPrefix("+962") || digits.hasPrefix("00962") { return "🇯🇴" }
        return nil
    }

    var isGeneratedPlaceholderName: Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.hasPrefix("user +") || trimmed.hasPrefix("user+") || trimmed.hasPrefix("user ") || trimmed == phone.lowercased() || trimmed.isEmpty
    }

    var displayTitle: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if isGeneratedPlaceholderName {
            if let flag = countryFlag {
                return "\(Language.get("MissionControl_Customers_NewClient", alter: "عميل جديد")) \(flag)"
            }
            return Language.get("MissionControl_Customers_NewClient", alter: "عميل جديد")
        }
        return trimmed
    }

    var prettyPhone: String {
        let digits = phone.filter { "0123456789+".contains($0) }
        guard !digits.isEmpty else { return "" }
        if digits.hasPrefix("+974") && digits.count == 12 {
            let code = digits.prefix(4)
            let middle = digits.dropFirst(4).prefix(4)
            let end = digits.suffix(4)
            return "\(code) \(middle) \(end)"
        }
        if digits.hasPrefix("+971") && digits.count == 13 {
            let code = digits.prefix(4)
            let prefix = digits.dropFirst(4).prefix(2)
            let middle = digits.dropFirst(6).prefix(3)
            let end = digits.suffix(4)
            return "\(code) \(prefix) \(middle) \(end)"
        }
        return digits
    }

    var initials: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if isGeneratedPlaceholderName {
            return "PP"
        }
        guard !trimmed.isEmpty else { return "PP" }
        let components = trimmed.components(separatedBy: " ").filter { !$0.isEmpty }
        if components.count >= 2,
           let firstChar = components.first?.first,
           let lastChar = components.last?.first {
            return "\(firstChar)\(lastChar)".uppercased()
        }
        return String(trimmed.prefix(2)).uppercased()
    }

    var gradientColors: [Color] {
        let palettes: [[Color]] = [
            [Color(red: 0.60, green: 0.05, blue: 0.20), Color(red: 0.85, green: 0.15, blue: 0.35)], // PurePets Crimson
            [Color(red: 0.08, green: 0.45, blue: 0.85), Color(red: 0.18, green: 0.65, blue: 0.95)], // Sapphire Blue
            [Color(red: 0.05, green: 0.58, blue: 0.40), Color(red: 0.10, green: 0.75, blue: 0.55)], // Emerald Green
            [Color(red: 0.82, green: 0.38, blue: 0.05), Color(red: 0.95, green: 0.55, blue: 0.15)], // Amber Gold
            [Color(red: 0.45, green: 0.15, blue: 0.70), Color(red: 0.65, green: 0.28, blue: 0.88)], // Amethyst Purple
            [Color(red: 0.10, green: 0.60, blue: 0.65), Color(red: 0.20, green: 0.75, blue: 0.78)]  // Deep Teal
        ]
        let safeHash = id.utf8.reduce(0) { ($0 &* 31) &+ Int($1) }
        let index = abs(safeHash % palettes.count)
        return palettes[index]
    }

    var shortUID: String {
        guard id.count > 10 else { return id }
        let prefix = id.prefix(4)
        let suffix = id.suffix(4)
        return "\(prefix)...\(suffix)"
    }

    var formattedPhone: String {
        let digits = phone.filter { "0123456789+".contains($0) }
        return digits.isEmpty ? phone : digits
    }

    var hasRestrictions: Bool {
        restrictions.values.contains(true)
    }

    var activeRestrictionsCount: Int {
        restrictions.values.filter { $0 }.count
    }

    var activeFeaturesCount: Int {
        features.values.filter { $0 }.count
    }

    var requiresAttention: Bool {
        status == .blocked || status == .pendingReview || status == .disabled || hasRestrictions
    }
}

// MARK: - Filter Tabs & Sort

enum CustomerFilterTab: Int, CaseIterable, Identifiable {
    case all = 0
    case active = 1
    case verified = 2
    case needsAttention = 3
    case blocked = 4

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .all: return Language.get("POS_Filter_All", alter: "الكل")
        case .active: return Language.get("Active", alter: "نشط")
        case .verified: return Language.get("MissionControl_Customers_Metric_Verified", alter: "موثّق")
        case .needsAttention: return Language.get("MissionControl_Customers_Metric_Attention", alter: "تحتاج مراجعة")
        case .blocked: return Language.get("MissionControl_Customers_Status_Blocked", alter: "محظور")
        }
    }

    var icon: String {
        switch self {
        case .all: return "square.grid.2x2.fill"
        case .active: return "checkmark.seal.fill"
        case .verified: return "checkmark.shield.fill"
        case .needsAttention: return "exclamationmark.octagon.fill"
        case .blocked: return "nosign"
        }
    }

    var accentColor: Color {
        switch self {
        case .all: return AdminSurface.primary
        case .active: return Color(uiColor: .ppSuccess)
        case .verified: return Color(red: 0.12, green: 0.50, blue: 0.90)
        case .needsAttention: return Color(uiColor: .ppWarning)
        case .blocked: return Color(uiColor: .ppError)
        }
    }
}

enum CustomerSortOption: String, CaseIterable, Identifiable {
    case recent = "recent"
    case nameAsc = "name_asc"
    case nameDesc = "name_desc"
    case status = "status"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recent: return Language.get("Sort_Recent", alter: "الأحدث نشاطاً")
        case .nameAsc: return Language.get("Sort_NameAsc", alter: "الاسم (أ - ي)")
        case .nameDesc: return Language.get("Sort_NameDesc", alter: "الاسم (ي - أ)")
        case .status: return Language.get("Sort_Status", alter: "حسب الحالة")
        }
    }
}

// MARK: - Feature & Restriction Definitions

struct PPCustomerFeatureItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let icon: String
    let color: Color
}

struct PPCustomerRestrictionItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let icon: String
}

private enum PPCustomerCatalog {
    static var features: [PPCustomerFeatureItem] { [
        PPCustomerFeatureItem(id: "canPostPetAds", title: Language.get("SOV11_Customer_canPostPetAds_Title", alter: "نشر إعلانات الحيوانات"), subtitle: Language.get("SOV11_Customer_canPostPetAds_Detail", alter: "إمكانية طرح حيوانات أليفة للبيع في الكتالوج"), icon: "pawprint.fill", color: Color(red: 0.85, green: 0.35, blue: 0.15)),
        PPCustomerFeatureItem(id: "canPostAdoption", title: Language.get("SOV11_Customer_canPostAdoption_Title", alter: "طلبات وعروض التبني"), subtitle: Language.get("SOV11_Customer_canPostAdoption_Detail", alter: "مشاركة حيوانات للتبني الإنساني ورعايتها"), icon: "heart.circle.fill", color: Color(red: 0.90, green: 0.20, blue: 0.45)),
        PPCustomerFeatureItem(id: "canSellAccessories", title: Language.get("SOV11_Customer_canSellAccessories_Title", alter: "بيع المستلزمات والأطعمة"), subtitle: Language.get("SOV11_Customer_canSellAccessories_Detail", alter: "إضافة منتجات أكسسوارات وأغذية للبيع"), icon: "tag.fill", color: Color(red: 0.20, green: 0.50, blue: 0.90)),
        PPCustomerFeatureItem(id: "canOfferServices", title: Language.get("SOV11_Customer_canOfferServices_Title", alter: "الخدمات والرعاية والعيادات"), subtitle: Language.get("SOV11_Customer_canOfferServices_Detail", alter: "تقديم استشارات بيطرية وحلاقة وتدريب"), icon: "cross.case.fill", color: Color(red: 0.55, green: 0.20, blue: 0.80)),
        PPCustomerFeatureItem(id: "canUseChat", title: Language.get("SOV11_Customer_canUseChat_Title", alter: "المحادثات الفورية المباشرة"), subtitle: Language.get("SOV11_Customer_canUseChat_Detail", alter: "التواصل الفوري مع خدمة العملاء والمتاجر"), icon: "bubble.left.and.bubble.right.fill", color: Color(red: 0.08, green: 0.65, blue: 0.45)),
        PPCustomerFeatureItem(id: "canUseStories", title: Language.get("SOV11_Customer_canUseStories_Title", alter: "القصص واليوميات المصورة"), subtitle: Language.get("SOV11_Customer_canUseStories_Detail", alter: "مشاركة يوميات الحيوانات وتفاعلات المجتمع"), icon: "camera.metering.spot", color: Color(red: 0.95, green: 0.55, blue: 0.10)),
        PPCustomerFeatureItem(id: "canAccessPremiumMarketplace", title: Language.get("SOV11_Customer_canAccessPremiumMarketplace_Title", alter: "سوق النخبة والمميّزين"), subtitle: Language.get("SOV11_Customer_canAccessPremiumMarketplace_Detail", alter: "الاطلاع على المزادات الحصرية والحيوانات النادرة"), icon: "star.hexagonpath.fill", color: Color(red: 0.85, green: 0.65, blue: 0.05)),
        PPCustomerFeatureItem(id: "canAccessProviderMarketplace", title: Language.get("SOV11_Customer_canAccessProviderMarketplace_Title", alter: "سوق المزوّدين المعتمدين"), subtitle: Language.get("SOV11_Customer_canAccessProviderMarketplace_Detail", alter: "الشراء والطلب المباشر من الموردين بالجملة"), icon: "building.2.crop.circle.fill", color: Color(red: 0.15, green: 0.60, blue: 0.75))
    ] }

    static var restrictions: [PPCustomerRestrictionItem] { [
        PPCustomerRestrictionItem(id: "postingBlocked", title: Language.get("SOV11_Customer_postingBlocked_Title", alter: "حظر النشر الإعلاني"), subtitle: Language.get("SOV11_Customer_postingBlocked_Detail", alter: "منع المستخدم من إضافة أو تجديد أي إعلانات"), icon: "nosign"),
        PPCustomerRestrictionItem(id: "chatBlocked", title: Language.get("SOV11_Customer_chatBlocked_Title", alter: "حظر المحادثات والشات"), subtitle: Language.get("SOV11_Customer_chatBlocked_Detail", alter: "تعطيل إرسال واستقبال الرسائل الفورية"), icon: "bubble.left.and.exclamationmark.bubble.right.fill"),
        PPCustomerRestrictionItem(id: "purchaseBlocked", title: Language.get("SOV11_Customer_purchaseBlocked_Title", alter: "حظر الشراء ونقاط البيع"), subtitle: Language.get("SOV11_Customer_purchaseBlocked_Detail", alter: "إيقاف تنفيذ عمليات الدفع وشراء الطلبات"), icon: "cart.badge.minus"),
        PPCustomerRestrictionItem(id: "withdrawalBlocked", title: Language.get("SOV11_Customer_withdrawalBlocked_Title", alter: "حظر السحب والتحويل المالي"), subtitle: Language.get("SOV11_Customer_withdrawalBlocked_Detail", alter: "تجميد عمليات سحب الأرصدة والمحفظة"), icon: "banknote.fill")
    ] }
}

// MARK: - ViewModel

@MainActor
final class AdminCustomerAccountsViewModel: ObservableObject {
    @Published private(set) var allCustomers: [PPCustomerAccountModel] = []
    @Published private(set) var filteredCustomers: [PPCustomerAccountModel] = []
    @Published var searchText: String = ""
    @Published var activeTab: CustomerFilterTab = .all
    @Published var activeSort: CustomerSortOption = .recent
    @Published var isLoading: Bool = true
    @Published var isRefreshing: Bool = false
    @Published var errorMessage: String? = nil
    @Published var toastMessage: String? = nil
    @Published var activeDossierCustomer: PPCustomerAccountModel? = nil
    @Published var isAddCustomerSheetPresented: Bool = false

    private nonisolated(unsafe) var listener: (any ListenerRegistration)? = nil

    init() {
        startListening()
    }

    deinit {
        listener?.remove()
    }

    // Telemetry stats
    var totalCount: Int { allCustomers.count }
    var activeCount: Int { allCustomers.filter { $0.status == .active }.count }
    var verifiedCount: Int { allCustomers.filter { $0.isVerified }.count }
    var attentionCount: Int { allCustomers.filter { $0.requiresAttention }.count }
    var blockedCount: Int { allCustomers.filter { $0.status == .blocked }.count }

    func startListening() {
        isLoading = allCustomers.isEmpty
        errorMessage = nil
        listener?.remove()

        let db = Firestore.firestore()
        listener = db.collection("UsersCol").addSnapshotListener { [weak self] snapshot, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isLoading = false
                self.isRefreshing = false

                if let error {
                    self.errorMessage = error.localizedDescription
                    return
                }

                guard let docs = snapshot?.documents else { return }

                var parsed: [PPCustomerAccountModel] = []
                for doc in docs {
                    let data = doc.data()
                    let accountType = ((data["accountType"] as? String) ?? "user").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    // Filter out staff accounts — this screen is customer identity operations
                    if accountType == "staff" { continue }

                    let uid = doc.documentID
                    let name = (data["UserName"] as? String)
                        ?? (data["displayName"] as? String)
                        ?? (data["FirstName"] as? String)
                        ?? Language.get("MissionControl_Customers_Unknown_Identity", alter: "عميل بدون اسم")

                    let email = (data["UserEmail"] as? String)
                        ?? (data["email"] as? String)
                        ?? ""

                    let phone = (data["MobileNo"] as? String)
                        ?? (data["phone"] as? String)
                        ?? ""

                    let photo = (data["photoURL"] as? String)
                        ?? (data["UserImageUrl"] as? String)
                        ?? (data["UserImageName"] as? String)

                    let rawStatus = ((data["accountStatus"] as? String) ?? "").lowercased()
                    let isBlocked = (data["isBlocked"] as? Bool) ?? false

                    let status: CustomerAccountStatus = {
                        if isBlocked || rawStatus == "blocked" { return .blocked }
                        if rawStatus == "pending_review" { return .pendingReview }
                        if rawStatus == "disabled" { return .disabled }
                        return .active
                    }()

                    let verified = (data["verified"] as? Bool) ?? false
                    let onlineStatus = (data["onlineStatus"] as? Int) ?? 0
                    let isOnline = onlineStatus == 1 || (data["isOnline"] as? Bool == true)

                    let lastSeenTimestamp = data["lastSeen"] as? Timestamp
                    let createdTimestamp = (data["createdAt"] as? Timestamp) ?? (data["loginDate"] as? Timestamp)

                    let features = (data["features"] as? [String: Bool]) ?? [:]
                    let restrictions = (data["restrictions"] as? [String: Bool]) ?? [:]

                    parsed.append(
                        PPCustomerAccountModel(
                            id: uid,
                            name: name,
                            email: email,
                            phone: phone,
                            photoURL: photo,
                            status: status,
                            isVerified: verified,
                            isOnline: isOnline,
                            lastSeen: lastSeenTimestamp?.dateValue(),
                            createdAt: createdTimestamp?.dateValue(),
                            accountType: accountType,
                            features: features,
                            restrictions: restrictions
                        )
                    )
                }

                self.allCustomers = parsed
                self.applyFilter()
            }
        }
    }

    func applyFilter() {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let baseFiltered = allCustomers.filter { customer in
            // Tab filter
            let matchesTab: Bool = {
                switch activeTab {
                case .all: return true
                case .active: return customer.status == .active
                case .verified: return customer.isVerified
                case .needsAttention: return customer.requiresAttention
                case .blocked: return customer.status == .blocked
                }
            }()
            guard matchesTab else { return false }

            // Search query filter
            guard !q.isEmpty else { return true }
            return customer.name.lowercased().contains(q)
                || customer.email.lowercased().contains(q)
                || customer.phone.lowercased().contains(q)
                || customer.id.lowercased().contains(q)
        }

        // Apply Sorting
        filteredCustomers = baseFiltered.sorted { a, b in
            switch activeSort {
            case .recent:
                let dateA = a.lastSeen ?? a.createdAt ?? Date.distantPast
                let dateB = b.lastSeen ?? b.createdAt ?? Date.distantPast
                return dateA > dateB
            case .nameAsc:
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            case .nameDesc:
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedDescending
            case .status:
                return a.status.rawValue < b.status.rawValue
            }
        }
    }

    func showToast(_ message: String) {
        toastMessage = message
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) { [weak self] in
            if self?.toastMessage == message {
                withAnimation(.easeOut(duration: 0.25)) {
                    self?.toastMessage = nil
                }
            }
        }
    }

    // MARK: - Customer Mutation Actions

    func updateCustomerStatus(customer: PPCustomerAccountModel, toStatus: CustomerAccountStatus, reason: String = "") {
        let uid = customer.id
        let statusString = toStatus.rawValue

        AdminService.updateUserStatus(uid, status: statusString, reason: reason.isEmpty ? "admin_console_update" : reason, duration: nil) { [weak self] _, error in
            DispatchQueue.main.async {
                if let error {
                    let msg = self?.friendlyErrorMessage(for: error) ?? error.localizedDescription
                    PPAlertHelper.showError(in: nil, title: Language.get("Error", alter: "خطأ"), subtitle: msg)
                    self?.showToast(msg)
                } else {
                    let msg = Language.get("Customer_Status_Updated", alter: "تم تحديث حالة الحساب بنجاح")
                    PPAlertHelper.showSuccess(in: nil, title: Language.get("Success", alter: "تم بنجاح"), subtitle: msg)
                    self?.showToast(msg)
                    self?.startListening()
                }
            }
        }
    }

    func toggleVerification(customer: PPCustomerAccountModel) {
        let uid = customer.id
        let newVerified = !customer.isVerified

        AdminService.updateUserVerified(uid, verified: newVerified) { [weak self] _, error in
            DispatchQueue.main.async {
                if let error {
                    let msg = self?.friendlyErrorMessage(for: error) ?? error.localizedDescription
                    PPAlertHelper.showError(in: nil, title: Language.get("Error", alter: "خطأ"), subtitle: msg)
                    self?.showToast(msg)
                } else {
                    let msg = newVerified
                        ? Language.get("Customer_Verified_Success", alter: "تم توثيق الحساب بنجاح")
                        : Language.get("Customer_Unverified_Success", alter: "تم إلغاء توثيق الحساب")
                    PPAlertHelper.showSuccess(in: nil, title: Language.get("Success", alter: "تم بنجاح"), subtitle: msg)
                    self?.showToast(msg)
                    self?.startListening()
                }
            }
        }
    }

    func updateFeature(customer: PPCustomerAccountModel, featureKey: String, isEnabled: Bool) {
        let uid = customer.id
        var updated = customer.features
        updated[featureKey] = isEnabled

        AdminService.updateUserFeatures(uid, features: updated) { [weak self] _, error in
            DispatchQueue.main.async {
                if let error {
                    let msg = self?.friendlyErrorMessage(for: error) ?? error.localizedDescription
                    PPAlertHelper.showError(in: nil, title: Language.get("Error", alter: "خطأ"), subtitle: msg)
                    self?.showToast(msg)
                } else {
                    let msg = Language.get("Customer_Feature_Updated", alter: "تم تحديث صلاحية الميزة")
                    PPAlertHelper.showSuccess(in: nil, title: Language.get("Success", alter: "تم بنجاح"), subtitle: msg)
                    self?.showToast(msg)
                    self?.startListening()
                }
            }
        }
    }

    func updateRestriction(customer: PPCustomerAccountModel, restrictionKey: String, isBlocked: Bool) {
        let uid = customer.id
        var updated = customer.restrictions
        updated[restrictionKey] = isBlocked

        AdminService.updateUserRestrictions(uid, restrictions: updated) { [weak self] _, error in
            DispatchQueue.main.async {
                if let error {
                    let msg = self?.friendlyErrorMessage(for: error) ?? error.localizedDescription
                    PPAlertHelper.showError(in: nil, title: Language.get("Error", alter: "خطأ"), subtitle: msg)
                    self?.showToast(msg)
                } else {
                    let msg = Language.get("Customer_Restriction_Updated", alter: "تم تحديث قيد الأمان")
                    PPAlertHelper.showSuccess(in: nil, title: Language.get("Success", alter: "تم بنجاح"), subtitle: msg)
                    self?.showToast(msg)
                    self?.startListening()
                }
            }
        }
    }

    func sendPasswordReset(email: String) {
        guard !email.isEmpty else {
            let msg = Language.get("Error_NoEmail", alter: "العميل لا يمتلك بريداً إلكترونياً مسجلاً")
            PPAlertHelper.showWarning(in: nil, title: Language.get("Warning", alter: "تنبيه"), subtitle: msg)
            showToast(msg)
            return
        }
        Auth.auth().sendPasswordReset(withEmail: email) { [weak self] error in
            DispatchQueue.main.async {
                if let error {
                    let msg = self?.friendlyErrorMessage(for: error) ?? error.localizedDescription
                    PPAlertHelper.showError(in: nil, title: Language.get("Error", alter: "خطأ"), subtitle: msg)
                    self?.showToast(msg)
                } else {
                    let msg = Language.get("PasswordReset_Sent", alter: "تم إرسال رابط إعادة تعيين كلمة المرور إلى بريد العميل")
                    PPAlertHelper.showSuccess(in: nil, title: Language.get("Success", alter: "تم بنجاح"), subtitle: msg)
                    self?.showToast(msg)
                }
            }
        }
    }

    func createCustomer(
        name: String,
        email: String,
        phone: String,
        password: String,
        initialStatus: CustomerAccountStatus,
        isVerified: Bool,
        completion: @escaping @MainActor @Sendable (Bool, String?) -> Void
    ) {
        AdminService.createCustomerAccount(
            withName: name,
            email: email,
            phone: phone.isEmpty ? nil : phone,
            password: password,
            initialStatus: initialStatus.rawValue,
            isVerified: isVerified
        ) { [weak self] _, error in
            DispatchQueue.main.async {
                if let error {
                    let friendly = self?.friendlyErrorMessage(for: error) ?? error.localizedDescription
                    completion(false, friendly)
                    return
                }
                self?.showToast(Language.get("Customer_Created_Success", alter: "تم إنشاء حساب العميل بنجاح"))
                self?.startListening()
                completion(true, nil)
            }
        }
    }

    func friendlyErrorMessage(for error: Error) -> String {
        let nsError = error as NSError
        let errorDesc = error.localizedDescription.lowercased()
        let code = nsError.code

        if errorDesc.contains("permission") || errorDesc.contains("insufficient") || code == 7 {
            return Language.get("Error_Customer_PermissionDenied", alter: "لا تمتلك الصلاحيات الكافية (إدارة المستخدمين) لتسجيل عميل جديد")
        }
        if errorDesc.contains("already exists") || errorDesc.contains("already-exists") || code == 6 {
            return Language.get("Error_Customer_AlreadyExists", alter: "البريد الإلكتروني مسجل بالفعل لحساب آخر")
        }
        if errorDesc.contains("invalid email") || (errorDesc.contains("invalid-argument") && errorDesc.contains("email")) {
            return Language.get("Error_Customer_InvalidEmail", alter: "صيغة البريد الإلكتروني غير صالحة")
        }
        if errorDesc.contains("password must be at least") || errorDesc.contains("weak-password") {
            return Language.get("Error_Customer_WeakPassword", alter: "كلمة المرور يجب ألا تقل عن ٦ خانات")
        }
        if errorDesc.contains("unauthenticated") || code == 16 {
            return Language.get("Error_Customer_Unauthenticated", alter: "انتهت صلاحية الجلسة، يرجى تسجيل الدخول مجدداً")
        }
        if errorDesc.contains("network") || errorDesc.contains("unavailable") || code == 14 {
            return Language.get("Error_Customer_NetworkUnavailable", alter: "تعذر الاتصال بالخادم، يرجى التحقق من اتصال الإنترنت")
        }
        return error.localizedDescription
    }
}

// MARK: - Main Flagship Customer Accounts View

struct AdminUsersListView: View {
    var onDismiss: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel = AdminCustomerAccountsViewModel()
    @State private var isSpinning: Bool = false

    init(onDismiss: (() -> Void)? = nil) {
        self.onDismiss = onDismiss
    }

    var body: some View {
        ZStack {
            AdminSurface.background.ignoresSafeArea()

            VStack(spacing: 0) {
                sovereignHeaderView
                sensoryCohortMatrix
                if viewModel.attentionCount > 0 && viewModel.activeTab != .needsAttention {
                    attentionTriageBanner
                }
                searchAndSortDeck
                customerListSection
            }

            // Floating Operational Toast
            if let toast = viewModel.toastMessage {
                VStack {
                    Spacer()
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                        Text(toast)
                            .font(Font.custom("Beiruti-Bold", size: 13.5, relativeTo: .body))
                            .foregroundColor(.white)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(
                        LinearGradient(
                            colors: [Color(red: 0.12, green: 0.14, blue: 0.18), Color(red: 0.18, green: 0.20, blue: 0.25)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: Capsule()
                    )
                    .overlay(Capsule().stroke(Color.white.opacity(0.15), lineWidth: 1))
                    .shadow(color: Color.black.opacity(0.20), radius: 12, y: 6)
                    .padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: viewModel.toastMessage)
            }

        }
        .fullScreenCover(item: $viewModel.activeDossierCustomer) { customer in
            AdminCustomerDossierView(
                customer: customer,
                viewModel: viewModel,
                onDismiss: {
                    viewModel.activeDossierCustomer = nil
                }
            )
        }
        .fullScreenCover(isPresented: $viewModel.isAddCustomerSheetPresented) {
            AdminAddCustomerSheet(
                viewModel: viewModel,
                isPushMode: false,
                onBack: {
                    viewModel.isAddCustomerSheetPresented = false
                }
            )
        }
        .ignoresSafeArea()
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
    }

    // MARK: - 1. Sovereign Command Header

    private var sovereignSubtitleText: String {
        if viewModel.attentionCount > 0 {
            let alertTemplate = Language.get("MissionControl_Customers_Subtitle_Alert_Format", alter: "تتطلب مراجعة (%d) • إجمالي %d")
            let formattedAttention = NumberFormatter.localizedString(from: NSNumber(value: viewModel.attentionCount), number: .decimal)
            let formattedTotal = NumberFormatter.localizedString(from: NSNumber(value: viewModel.totalCount), number: .decimal)
            if alertTemplate.contains("%@") {
                return String(format: alertTemplate, formattedAttention, formattedTotal)
            } else {
                return String(format: alertTemplate, viewModel.attentionCount, viewModel.totalCount)
            }
        } else {
            let stableTemplate = Language.get("MissionControl_Customers_Subtitle_Stable_Format", alter: "البيانات مستقرة ومؤكدة • %d عميل")
            let formattedTotal = NumberFormatter.localizedString(from: NSNumber(value: viewModel.totalCount), number: .decimal)
            if stableTemplate.contains("%@") {
                return String(format: stableTemplate, formattedTotal)
            } else {
                return String(format: stableTemplate, viewModel.totalCount)
            }
        }
    }

    private var sovereignHeaderView: some View {
        let hasAttention = viewModel.attentionCount > 0
        let statusColor: Color = hasAttention ? Color(uiColor: .ppWarning) : Color(uiColor: .ppSuccess)

        return AdminSovereignNavigationBar(
            title: Language.get("MissionControl_Customers_Title", alter: "حسابات العملاء"),
            subtitle: sovereignSubtitleText,
            statusDotColor: statusColor,
            onBack: {
                if let onDismiss {
                    onDismiss()
                } else {
                    dismiss()
                }
            },
            onSubtitleTap: hasAttention ? {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                    viewModel.activeTab = .needsAttention
                    viewModel.applyFilter()
                }
            } : nil,
            isSubtitleActionActive: hasAttention
        ) {
            HStack(spacing: 8) {
                AdminSquircleActionButton(
                    systemImage: "arrow.clockwise",
                    isLoading: viewModel.isLoading || viewModel.isRefreshing,
                    accessibilityLabel: Language.get("Refresh", alter: "تحديث")
                ) {
                    viewModel.startListening()
                }

                AdminPrimaryPillButton(
                    title: Language.get("Add", alter: "إضافة"),
                    systemImage: "plus"
                ) {
                    viewModel.isAddCustomerSheetPresented = true
                }
            }
        }
    }

    // MARK: - 2. Sensory Cohort Matrix

    private var sensoryCohortMatrix: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(CustomerFilterTab.allCases) { tab in
                    let isSelected = viewModel.activeTab == tab
                    let count = countForTab(tab)
                    let isAlert = tab == .needsAttention && count > 0

                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                            viewModel.activeTab = tab
                            viewModel.applyFilter()
                        }
                    } label: {
                        HStack(spacing: 8) {
                            ZStack {
                                Circle()
                                    .fill(
                                        isSelected
                                            ? tab.accentColor.opacity(0.18)
                                            : AdminSurface.control
                                    )
                                    .frame(width: 28, height: 28)

                                Image(systemName: tab.icon)
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(isSelected ? tab.accentColor : AdminSurface.secondaryText)
                            }

                            Text(tab.title)
                                .font(Font.custom(isSelected ? "Beiruti-Bold" : "Beiruti-Medium", size: 12.5, relativeTo: .caption))
                                .foregroundColor(isSelected ? AdminSurface.primaryText : AdminSurface.secondaryText)
                                .lineLimit(1)

                            Text("\(count)")
                                .font(Font.custom("Beiruti-Bold", size: 13, relativeTo: .caption))
                                .monospacedDigit()
                                .foregroundColor(
                                    isSelected
                                        ? .white
                                        : (isAlert ? Color(uiColor: .ppWarning) : AdminSurface.primaryText)
                                )
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(
                                    isSelected
                                        ? tab.accentColor
                                        : (isAlert ? Color(uiColor: .ppWarning).opacity(0.14) : AdminSurface.control),
                                    in: Capsule()
                                )
                        }
                        .padding(.leading, 6)
                        .padding(.trailing, 10)
                        .padding(.vertical, 6)
                        .background(
                            isSelected
                                ? tab.accentColor.opacity(0.08)
                                : AdminSurface.surface,
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(
                                    isSelected
                                        ? tab.accentColor.opacity(0.85)
                                        : (isAlert ? Color(uiColor: .ppWarning).opacity(0.4) : AdminSurface.hairline),
                                    lineWidth: isSelected ? 1.5 : 1
                                )
                        )
                        .shadow(
                            color: isSelected ? tab.accentColor.opacity(0.12) : Color.black.opacity(0.02),
                            radius: isSelected ? 6 : 2,
                            y: isSelected ? 3 : 1
                        )
                    }
                    .buttonStyle(PlainButtonStyle())
                }
            }
            .padding(.horizontal, AdminSpacing.screenMargin)
            .padding(.vertical, 6)
        }
    }

    // MARK: - 3. Attention Triage Banner

    private var attentionBannerTitle: String {
        let countFormatted = NumberFormatter.localizedString(from: NSNumber(value: viewModel.attentionCount), number: .decimal)
        let template = Language.get("MissionControl_Customers_Signal_Attention_Format", alter: "تحتاج إلى مراجعة: %@")
        if template.contains("%@") {
            return String(format: template, countFormatted)
        } else if template.contains("%d") || template.contains("%ld") || template.contains("%lld") {
            return String(format: template, viewModel.attentionCount)
        } else {
            return "\(template): \(countFormatted)"
        }
    }

    @ViewBuilder
    private var attentionTriageBanner: some View {
        Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                viewModel.activeTab = .needsAttention
                viewModel.applyFilter()
            }
        } label: {
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(Color(uiColor: .ppWarning).opacity(0.18))
                        .frame(width: 24, height: 24)
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(Color(uiColor: .ppWarning))
                }

                Text(attentionBannerTitle)
                    .font(Font.custom("Beiruti-Bold", size: 12, relativeTo: .caption))
                    .foregroundColor(Color(uiColor: .ppWarning))
                    .lineLimit(1)

                Spacer(minLength: 4)

                HStack(spacing: 4) {
                    Text(Language.get("Filter_Now", alter: "تصفية الآن"))
                        .font(Font.custom("Beiruti-Bold", size: 11.5, relativeTo: .caption2))
                        .foregroundColor(Color(uiColor: .ppWarning))
                    Image(systemName: Language.isRTL() ? "arrow.left" : "arrow.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(Color(uiColor: .ppWarning))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color(uiColor: .ppWarning).opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color(uiColor: .ppWarning).opacity(0.30), lineWidth: 1)
            )
        }
        .buttonStyle(PlainButtonStyle())
        .padding(.horizontal, AdminSpacing.screenMargin)
        .padding(.top, 2)
        .padding(.bottom, 4)
        .transition(.asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.98)),
            removal: .opacity.combined(with: .scale(scale: 0.98))
        ))
    }

    // MARK: - 4. Sensory Search & Sort Deck

    private var searchAndSortDeck: some View {
        HStack(spacing: 8) {
            // Search Input Pill
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundColor(AdminSurface.secondaryText)

                TextField(Language.get("MissionControl_Customers_Search_Placeholder", alter: "ابحث بالاسم، البريد، الجوال أو المعرّف..."), text: $viewModel.searchText)
                    .font(Font.custom("Beiruti-Regular", size: 13.5, relativeTo: .body))
                    .foregroundColor(AdminSurface.primaryText)
                    .onChange(of: viewModel.searchText, perform: { _ in
                        viewModel.applyFilter()
                    })

                if !viewModel.searchText.isEmpty {
                    Button {
                        viewModel.searchText = ""
                        viewModel.applyFilter()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundColor(AdminSurface.secondaryText.opacity(0.8))
                    }
                    .buttonStyle(PlainButtonStyle())
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(AdminSurface.hairline, lineWidth: 1)
            )

            // Sort Menu Button with active state indicator
            Menu {
                ForEach(CustomerSortOption.allCases) { opt in
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        viewModel.activeSort = opt
                        viewModel.applyFilter()
                    } label: {
                        HStack {
                            Text(opt.title)
                            if viewModel.activeSort == opt {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                let isCustomSort = viewModel.activeSort != .recent
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(isCustomSort ? AdminSurface.primary.opacity(0.12) : AdminSurface.surface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(isCustomSort ? AdminSurface.primary : AdminSurface.hairline, lineWidth: 1)
                        )
                        .frame(width: 42, height: 42)

                    Image(systemName: isCustomSort ? "arrow.up.arrow.down.circle.fill" : "line.3.horizontal.decrease.circle")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(isCustomSort ? AdminSurface.primary : AdminSurface.primaryText)
                }
            }
            .accessibilityLabel(Language.get("Sort", alter: "ترتيب"))
        }
        .padding(.horizontal, AdminSpacing.screenMargin)
        .padding(.vertical, 4)
    }

    private func countForTab(_ tab: CustomerFilterTab) -> Int {
        switch tab {
        case .all: return viewModel.totalCount
        case .active: return viewModel.activeCount
        case .verified: return viewModel.verifiedCount
        case .needsAttention: return viewModel.attentionCount
        case .blocked: return viewModel.blockedCount
        }
    }

    // MARK: - 5. Customer List Section

    private var customerListSection: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                if viewModel.isLoading {
                    ForEach(0..<6, id: \.self) { _ in
                        CustomerSkeletonCard()
                    }
                } else if viewModel.filteredCustomers.isEmpty {
                    CustomerEmptyStateView(query: viewModel.searchText) {
                        viewModel.searchText = ""
                        viewModel.activeTab = .all
                        viewModel.applyFilter()
                    }
                } else {
                    ForEach(viewModel.filteredCustomers) { customer in
                        CustomerAccountCardView(
                            customer: customer,
                            onTap: {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                viewModel.activeDossierCustomer = customer
                            },
                            onCopyUID: {
                                UIPasteboard.general.string = customer.id
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                viewModel.showToast(Language.get("UID_Copied", alter: "تم نسخ معرّف العميل بنجاح"))
                            },
                            onToggleVerify: {
                                viewModel.toggleVerification(customer: customer)
                            },
                            onToggleBlock: {
                                let newStatus: CustomerAccountStatus = customer.status == .blocked ? .active : .blocked
                                if newStatus == .blocked {
                                    PPAlertHelper.showConfirmation(
                                        in: nil,
                                        title: Language.get("Block_Customer_Title", alter: "حظر حساب العميل"),
                                        subtitle: String(format: Language.get("Block_Customer_Subtitle_Format", alter: "هل أنت متأكد من حظر حساب العميل (%@)؟ لن يتمكن من استخدام المنصة."), customer.name),
                                        confirmButton: Language.get("Block", alter: "حظر"),
                                        cancelButton: Language.get("Cancel", alter: "إلغاء"),
                                        icon: UIImage(systemName: "nosign"),
                                        confirmBlock: { _, didConfirm in
                                            guard didConfirm else { return }
                                            viewModel.updateCustomerStatus(customer: customer, toStatus: newStatus)
                                        },
                                        cancelBlock: nil
                                    )
                                } else {
                                    viewModel.updateCustomerStatus(customer: customer, toStatus: newStatus)
                                }
                            }
                        )
                    }
                }
            }
            .padding(.horizontal, AdminSpacing.screenMargin)
            .padding(.top, 4)
            .padding(.bottom, 36)
        }
        .refreshable {
            viewModel.isRefreshing = true
            viewModel.startListening()
        }
    }
}

// MARK: - Flagship Customer Account Card (Living Identity Vitrine)

private struct CustomerAccountCardView: View {
    let customer: PPCustomerAccountModel
    let onTap: () -> Void
    let onCopyUID: () -> Void
    let onToggleVerify: () -> Void
    let onToggleBlock: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                avatarVitrine
                identityInfoColumn
                Spacer(minLength: 4)
                statusBadge
            }
            HStack {
                if !customer.phone.isEmpty { quickCallButton; quickWhatsAppButton }
                Spacer(minLength: 4)
                Image(systemName: "chevron.forward")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AdminSurface.secondaryText)
            }

            if customer.hasRestrictions {
                restrictionsChip
            }
        }
        .padding(14)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(cardBorder)
        .shadow(color: Color.black.opacity(0.03), radius: 6, y: 2)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onTapGesture(perform: onTap)
        .contextMenu {
            contextMenuItems
        }
    }

    private var cardBorder: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .stroke(customer.requiresAttention ? Color(uiColor: .ppWarning).opacity(0.35) : AdminSurface.hairline.opacity(0.5), lineWidth: 0.75)
    }

    private var identityInfoColumn: some View {
        VStack(alignment: .leading, spacing: 3.5) {
            // Display Name
            HStack(spacing: 5) {
                Text(customer.displayTitle)
                    .font(Font.custom("Beiruti-Bold", size: 16, relativeTo: .headline))
                    .foregroundColor(AdminSurface.primaryText)
                    .lineLimit(1)

                if customer.isVerified {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 13))
                        .foregroundColor(Color(red: 0.12, green: 0.50, blue: 0.90))
                }
            }

            // Contact Row 1: Phone (with Territory Flag)
            if !customer.phone.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "phone.fill")
                        .font(.system(size: 9))
                        .foregroundColor(AdminSurface.secondaryText.opacity(0.75))

                    if let flag = customer.countryFlag {
                        Text(flag)
                            .font(.system(size: 11))
                    }

                    Text(customer.prettyPhone)
                        .font(Font.custom("Beiruti-Medium", size: 12, relativeTo: .subheadline))
                        .foregroundColor(AdminSurface.primaryText.opacity(0.90))
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }

            // Contact Row 2: Email (Clean, no violent truncation)
            if !customer.email.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "envelope.fill")
                        .font(.system(size: 9))
                        .foregroundColor(AdminSurface.secondaryText.opacity(0.65))

                    Text(customer.email)
                        .font(Font.custom("Beiruti-Regular", size: 11.5, relativeTo: .caption))
                        .foregroundColor(AdminSurface.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            // Compact Monospace UID Chip with 1-tap copy
            uidChip
        }
    }

    private var uidChip: some View {
        Button(action: onCopyUID) {
            HStack(spacing: 4) {
                Image(systemName: "number")
                    .font(.system(size: 8.5, weight: .bold))
                Text(customer.shortUID)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                Image(systemName: "doc.on.doc.fill")
                    .font(.system(size: 7.5))
            }
            .foregroundColor(AdminSurface.secondaryText.opacity(0.85))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(AdminSurface.control, in: Capsule())
            .overlay(Capsule().stroke(AdminSurface.hairline, lineWidth: 0.5))
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(String(format: Language.get("Copy_UID_Format", alter: "نسخ المعرف %@"), customer.shortUID))
    }

    private var actionsColumn: some View {
        VStack(alignment: .trailing, spacing: 8) {
            statusBadge

            HStack(spacing: 6) {
                if !customer.phone.isEmpty {
                    quickWhatsAppButton
                    quickCallButton
                }

                Image(systemName: Language.isRTL() ? "chevron.left" : "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(AdminSurface.secondaryText.opacity(0.5))
                    .padding(.trailing, 2)
            }
        }
    }

    private var quickWhatsAppButton: some View {
        Button {
            openWhatsApp(customer.phone)
        } label: {
            ZStack {
                Circle()
                    .fill(Color(red: 0.15, green: 0.78, blue: 0.42).opacity(0.12))
                    .frame(width: 32, height: 32)

                Image("whatsapp")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 14, height: 14)
                    .foregroundColor(Color(red: 0.15, green: 0.78, blue: 0.42))
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(Language.get("WhatsApp", alter: "محادثة واتساب"))
    }

    private var quickCallButton: some View {
        Button {
            openCall(customer.phone)
        } label: {
            ZStack {
                Circle()
                    .fill(AdminSurface.primary.opacity(0.10))
                    .frame(width: 32, height: 32)

                Image(systemName: "phone.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(AdminSurface.primary)
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(Language.get("Call", alter: "اتصال هاتفي"))
    }

    private var restrictionsChip: some View {
        HStack(spacing: 5) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
                .foregroundColor(Color(uiColor: .ppWarning))
            Text(restrictionsText)
                .font(Font.custom("Beiruti-Bold", size: 10.5, relativeTo: .caption2))
                .foregroundColor(Color(uiColor: .ppWarning))
            Spacer()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(Color(uiColor: .ppWarning).opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var restrictionsText: String {
        let restrTemplate = Language.get("Customer_Restrictions_Count", alter: "توجد %d قيود تشغيلية نشطة على الحساب")
        let formatted = NumberFormatter.localizedString(from: NSNumber(value: customer.activeRestrictionsCount), number: .decimal)
        if restrTemplate.contains("%@") {
            return String(format: restrTemplate, formatted)
        } else {
            return String(format: restrTemplate, customer.activeRestrictionsCount)
        }
    }

    @ViewBuilder
    private var contextMenuItems: some View {
        Button(action: onTap) {
            Label(Language.get("View_Dossier", alter: "عرض السجل الشامل"), systemImage: "person.crop.circle.badge.questionmark")
        }

        if !customer.phone.isEmpty {
            Button { openCall(customer.phone) } label: {
                Label(Language.get("Call", alter: "اتصال هاتفي"), systemImage: "phone.fill")
            }
            Button { openWhatsApp(customer.phone) } label: {
                Label {
                    Text(Language.get("WhatsApp", alter: "محادثة واتساب"))
                } icon: {
                    Image("whatsapp")
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 16, height: 16)
                }
            }
        }

        Button(action: onCopyUID) {
            Label(Language.get("Copy_UID", alter: "نسخ معرّف الحساب (UID)"), systemImage: "doc.on.doc")
        }

        Button(action: onToggleVerify) {
            Label(
                customer.isVerified ? Language.get("Unverify", alter: "إلغاء التوثيق") : Language.get("Verify", alter: "توثيق الحساب"),
                systemImage: customer.isVerified ? "shield.slash" : "shield.checkmark"
            )
        }

        Button(action: onToggleBlock) {
            Label(
                customer.status == .blocked ? Language.get("Unblock", alter: "رفع الحظر") : Language.get("Block", alter: "حظر الحساب"),
                systemImage: customer.status == .blocked ? "lock.open" : "nosign"
            )
        }
    }

    private var avatarVitrine: some View {
        ZStack(alignment: .bottomTrailing) {
            if let photo = customer.photoURL, let url = URL(string: photo), !photo.isEmpty {
                AdminRemoteImage(
                    url: url,
                    contentMode: .fill,
                    targetSize: CGSize(width: 52, height: 52),
                    loading: { PPPeekabooAvatar(name: customer.name) }
                ) {
                    monogramView
                }
                .frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(AdminSurface.hairline, lineWidth: 0.75)
                )
            } else {
                monogramView
            }

            // Online Presence Beacon Dot
            ZStack {
                if customer.isOnline {
                    Circle()
                        .stroke(Color(uiColor: .ppSuccess).opacity(0.35), lineWidth: 2)
                        .frame(width: 14, height: 14)
                }

                Circle()
                    .fill(customer.isOnline ? Color(uiColor: .ppSuccess) : Color.gray.opacity(0.55))
                    .frame(width: 10, height: 10)
                    .overlay(Circle().stroke(AdminSurface.surface, lineWidth: 2))
            }
            .offset(x: 2, y: 2)
        }
        .frame(width: 52, height: 52)
    }

    private var monogramView: some View {
        ZStack {
            LinearGradient(
                colors: customer.gradientColors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Text(customer.initials)
                .font(Font.custom("Beiruti-Bold", size: 17, relativeTo: .headline))
                .foregroundColor(.white)
        }
        .frame(width: 52, height: 52)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.15), lineWidth: 0.75)
        )
    }

    private var statusBadge: some View {
        HStack(spacing: 3.5) {
            Image(systemName: customer.status.icon)
                .font(.system(size: 9, weight: .bold))
            Text(customer.status.title)
                .font(Font.custom("Beiruti-Bold", size: 10.5, relativeTo: .caption2))
        }
        .foregroundColor(customer.status.color)
        .padding(.horizontal, 7.5)
        .padding(.vertical, 3)
        .background(customer.status.color.opacity(0.10), in: Capsule())
        .overlay(Capsule().stroke(customer.status.color.opacity(0.20), lineWidth: 0.5))
    }

    private func openCall(_ phone: String) {
        let clean = phone.filter { "0123456789+".contains($0) }
        guard !clean.isEmpty else {
            PPAlertHelper.showWarning(
                in: nil,
                title: Language.get("Warning", alter: "تنبيه"),
                subtitle: Language.get("Customer_No_Phone", alter: "لا يوجد رقم هاتف مسجل لهذا العميل")
            )
            return
        }
        let displayPhone = customer.prettyPhone.isEmpty ? (customer.formattedPhone.isEmpty ? phone : customer.formattedPhone) : customer.prettyPhone
        PPAlertHelper.showConfirmation(
            in: nil,
            title: Language.get("Call_Customer_Title", alter: "الاتصال بالعميل"),
            subtitle: String(format: Language.get("Call_Customer_Subtitle_Format", alter: "هل ترغب في إجراء مكالمة هاتفية مع العميل (%@) على الرقم %@؟"), customer.displayTitle, displayPhone),
            confirmButton: Language.get("Call", alter: "اتصال"),
            cancelButton: Language.get("Cancel", alter: "إلغاء"),
            icon: UIImage(systemName: "phone.fill"),
            confirmBlock: { _, didConfirm in
                guard didConfirm else { return }
                guard let url = URL(string: "tel://\(clean)") else { return }
                UIApplication.shared.open(url)
            },
            cancelBlock: nil
        )
    }

    private func openWhatsApp(_ phone: String) {
        let digits = phone.filter { "0123456789".contains($0) }
        guard !digits.isEmpty else {
            PPAlertHelper.showWarning(
                in: nil,
                title: Language.get("Warning", alter: "تنبيه"),
                subtitle: Language.get("Customer_No_Phone", alter: "لا يوجد رقم هاتف مسجل لهذا العميل")
            )
            return
        }
        PPAlertHelper.showConfirmation(
            in: nil,
            title: Language.get("WhatsApp_Customer_Title", alter: "محادثة واتساب"),
            subtitle: String(format: Language.get("WhatsApp_Customer_Subtitle_Format", alter: "هل ترغب في فتح محادثة واتساب مع العميل (%@)؟"), customer.displayTitle),
            confirmButton: Language.get("WhatsApp", alter: "فتح واتساب"),
            cancelButton: Language.get("Cancel", alter: "إلغاء"),
            icon: UIImage(named: "whatsapp") ?? UIImage(systemName: "message.fill"),
            confirmBlock: { _, didConfirm in
                guard didConfirm else { return }
                guard let url = URL(string: "https://wa.me/\(digits)") else { return }
                UIApplication.shared.open(url)
            },
            cancelBlock: nil
        )
    }
}

// MARK: - Reimagined Deep Customer Dossier View (Push Citizenship)

typealias AdminCustomerDossierSheet = AdminCustomerDossierView

struct AdminCustomerDossierView: View {
    let customer: PPCustomerAccountModel
    @ObservedObject var viewModel: AdminCustomerAccountsViewModel
    var onDismiss: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    @State private var selectedStatus: CustomerAccountStatus
    @State private var isVerified: Bool
    @State private var features: [String: Bool]
    @State private var restrictions: [String: Bool]

    init(
        customer: PPCustomerAccountModel,
        viewModel: AdminCustomerAccountsViewModel,
        onDismiss: (() -> Void)? = nil
    ) {
        self.customer = customer
        self.viewModel = viewModel
        self.onDismiss = onDismiss
        _selectedStatus = State(initialValue: customer.status)
        _isVerified = State(initialValue: customer.isVerified)
        _features = State(initialValue: customer.features)
        _restrictions = State(initialValue: customer.restrictions)
    }

    var body: some View {
        VStack(spacing: 0) {
            dossierNavigationBar

            ScrollView {
                VStack(spacing: 16) {
                    // Hero Profile Deck
                    dossierHeroView

                    // Contact Hub Row
                    contactHubRow

                    // Account Status & Lifecycle Control
                    lifecycleStatusChamber

                    // Official Verification Switch
                    officialVerificationCard

                    // Platform Capabilities Matrix (Features)
                    capabilitiesMatrixSection

                    // Security & Operational Restrictions
                    restrictionsMatrixSection

                    // Diagnostic Tools & Utilities
                    diagnosticUtilitiesSection
                }
                .padding(.horizontal, AdminSpacing.screenMargin)
                .padding(.top, 14)
                .padding(.bottom, 36)
            }
        }
        .background(AdminSurface.background.ignoresSafeArea())
        .navigationBarHidden(true)
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
    }

    // MARK: Dossier Navigation Bar (Sovereign Push Navigation)

    private var dossierNavigationBar: some View {
        AdminSovereignNavigationBar(
            title: Language.get("MissionControl_UserDetail_Title", alter: "ملف حساب العميل"),
            subtitle: customer.name,
            statusDotColor: customer.isOnline ? Color(uiColor: .ppSuccess) : Color.gray.opacity(0.6),
            customTopSpacing: 0,
            onBack: {
                if let onDismiss {
                    onDismiss()
                } else {
                    dismiss()
                }
            }
        ) {
            Menu {
                if !customer.phone.isEmpty {
                    Button {
                        handleCallAction()
                    } label: {
                        Label(Language.get("Call", alter: "اتصال هاتفي"), systemImage: "phone.fill")
                    }

                    Button {
                        handleWhatsAppAction()
                    } label: {
                        Label {
                            Text(Language.get("WhatsApp", alter: "واتساب"))
                        } icon: {
                            Image("whatsapp")
                                .renderingMode(.template)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 16, height: 16)
                        }
                    }
                }

                if !customer.email.isEmpty {
                    Button {
                        handleEmailAction()
                    } label: {
                        Label(Language.get("Email", alter: "بريد إلكتروني"), systemImage: "envelope.fill")
                    }
                }

                Button {
                    UIPasteboard.general.string = customer.id
                    viewModel.showToast(Language.get("UID_Copied", alter: "تم نسخ معرّف العميل"))
                } label: {
                    Label(Language.get("CopyUID", alter: "نسخ معرّف العميل"), systemImage: "doc.on.doc")
                }
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(AdminSurface.surface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.8), lineWidth: 0.8)
                        )
                    Image(systemName: "ellipsis")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(AdminSurface.primaryText)
                }
                .frame(width: 44, height: 44)
                .shadow(color: Color.black.opacity(0.04), radius: 6, x: 0, y: 2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Language.get("Actions", alter: "خيارات إضافية"))
        }
    }

    // MARK: Dossier Hero View

    private var dossierHeroView: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                if let photo = customer.photoURL, let url = URL(string: photo), !photo.isEmpty {
                    AdminRemoteImage(
                        url: url,
                        contentMode: .fill,
                        targetSize: CGSize(width: 72, height: 72),
                        loading: { PPPeekabooAvatar(name: customer.name) }
                    ) {
                        dossierMonogram
                    }
                    .frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                } else {
                    dossierMonogram
                }

                // Presence badge
                Circle()
                    .fill(customer.isOnline ? Color(uiColor: .ppSuccess) : Color.gray.opacity(0.6))
                    .frame(width: 14, height: 14)
                    .overlay(Circle().stroke(Color.white, lineWidth: 2.5))
            }
            .frame(width: 72, height: 72)
            .padding(.top, 6)

            VStack(spacing: 2) {
                HStack(spacing: 6) {
                    Text(customer.name)
                        .font(Font.custom("Beiruti-Bold", size: 20, relativeTo: .title3))
                        .foregroundColor(AdminSurface.primaryText)

                    if isVerified {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 16))
                            .foregroundColor(Color(red: 0.12, green: 0.50, blue: 0.90))
                    }
                }

                if !customer.email.isEmpty {
                    Text(customer.email)
                        .font(Font.custom("Beiruti-Regular", size: 13, relativeTo: .subheadline))
                        .foregroundColor(AdminSurface.secondaryText)
                }

                // UID Chip
                Button {
                    UIPasteboard.general.string = customer.id
                    viewModel.showToast(Language.get("UID_Copied", alter: "تم نسخ معرّف العميل"))
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "number.circle.fill")
                            .font(.system(size: 10))
                        Text(customer.id)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .lineLimit(1)
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 9))
                    }
                    .foregroundColor(AdminSurface.secondaryText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(AdminSurface.control, in: Capsule())
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(16)
        .background(
            LinearGradient(colors: [customer.status.color.opacity(0.09), AdminSurface.surface], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(AdminSurface.hairline))
    }

    private var dossierMonogram: some View {
        ZStack {
            LinearGradient(
                colors: customer.gradientColors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Text(customer.initials)
                .font(Font.custom("Beiruti-Bold", size: 24, relativeTo: .title))
                .foregroundColor(.white)
        }
        .frame(width: 72, height: 72)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: Contact Hub Row

    private var contactHubRow: some View {
        HStack(spacing: 10) {
            contactButton(title: Language.get("Call", alter: "اتصال هاتفي"), icon: "phone.fill", color: AdminSurface.primary) {
                handleCallAction()
            }

            contactButton(title: Language.get("WhatsApp", alter: "محادثة واتساب"), icon: "whatsapp", color: Color(uiColor: .ppSuccess)) {
                handleWhatsAppAction()
            }

            contactButton(title: Language.get("Email", alter: "إرسال بريد"), icon: "envelope.fill", color: Color(red: 0.12, green: 0.50, blue: 0.90)) {
                handleEmailAction()
            }
        }
    }

    private func contactButton(title: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        }) {
            VStack(spacing: 4) {
                if icon == "whatsapp" || UIImage(named: icon) != nil {
                    Image(icon)
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 17, height: 17)
                        .foregroundColor(color)
                        .frame(width: 36, height: 36)
                        .background(color.opacity(0.10), in: Circle())
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(color)
                        .frame(width: 36, height: 36)
                        .background(color.opacity(0.10), in: Circle())
                }

                Text(title)
                    .font(Font.custom("Beiruti-Bold", size: 11, relativeTo: .caption2))
                    .foregroundColor(AdminSurface.primaryText)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(AdminSurface.hairline))
        }
        .buttonStyle(PlainButtonStyle())
    }

    // MARK: - Action Handlers (PPAlertHelper Integrated)

    private func handleCallAction() {
        let clean = customer.phone.filter { "0123456789+".contains($0) }
        guard !clean.isEmpty else {
            PPAlertHelper.showWarning(
                in: nil,
                title: Language.get("Warning", alter: "تنبيه"),
                subtitle: Language.get("Customer_No_Phone", alter: "لا يوجد رقم هاتف مسجل لهذا العميل")
            )
            return
        }
        let displayPhone = customer.formattedPhone.isEmpty ? customer.phone : customer.formattedPhone
        PPAlertHelper.showConfirmation(
            in: nil,
            title: Language.get("Call_Customer_Title", alter: "الاتصال بالعميل"),
            subtitle: String(format: Language.get("Call_Customer_Subtitle_Format", alter: "هل ترغب في إجراء مكالمة هاتفية مع العميل (%@) على الرقم %@؟"), customer.name, displayPhone),
            confirmButton: Language.get("Call", alter: "اتصال"),
            cancelButton: Language.get("Cancel", alter: "إلغاء"),
            icon: UIImage(systemName: "phone.fill"),
            confirmBlock: { _, didConfirm in
                guard didConfirm else { return }
                guard let url = URL(string: "tel://\(clean)") else { return }
                UIApplication.shared.open(url)
            },
            cancelBlock: nil
        )
    }

    private func handleWhatsAppAction() {
        let digits = customer.phone.filter { "0123456789".contains($0) }
        guard !digits.isEmpty else {
            PPAlertHelper.showWarning(
                in: nil,
                title: Language.get("Warning", alter: "تنبيه"),
                subtitle: Language.get("Customer_No_Phone", alter: "لا يوجد رقم هاتف مسجل لهذا العميل")
            )
            return
        }
        PPAlertHelper.showConfirmation(
            in: nil,
            title: Language.get("WhatsApp_Customer_Title", alter: "محادثة واتساب"),
            subtitle: String(format: Language.get("WhatsApp_Customer_Subtitle_Format", alter: "هل ترغب في فتح محادثة واتساب مع العميل (%@)؟"), customer.name),
            confirmButton: Language.get("WhatsApp", alter: "فتح واتساب"),
            cancelButton: Language.get("Cancel", alter: "إلغاء"),
            icon: UIImage(named: "whatsapp") ?? UIImage(systemName: "message.fill"),
            confirmBlock: { _, didConfirm in
                guard didConfirm else { return }
                guard let url = URL(string: "https://wa.me/\(digits)") else { return }
                UIApplication.shared.open(url)
            },
            cancelBlock: nil
        )
    }

    private func handleEmailAction() {
        guard !customer.email.isEmpty else {
            PPAlertHelper.showWarning(
                in: nil,
                title: Language.get("Warning", alter: "تنبيه"),
                subtitle: Language.get("Customer_No_Email", alter: "العميل لا يمتلك بريداً إلكترونياً مسجلاً")
            )
            return
        }
        PPAlertHelper.showConfirmation(
            in: nil,
            title: Language.get("Email_Customer_Title", alter: "إرسال بريد إلكتروني"),
            subtitle: String(format: Language.get("Email_Customer_Subtitle_Format", alter: "هل ترغب في إرسال بريد إلكتروني إلى العميل على العنوان: %@؟"), customer.email),
            confirmButton: Language.get("Send", alter: "إرسال"),
            cancelButton: Language.get("Cancel", alter: "إلغاء"),
            icon: UIImage(systemName: "envelope.fill"),
            confirmBlock: { _, didConfirm in
                guard didConfirm else { return }
                guard let url = URL(string: "mailto:\(customer.email)") else { return }
                UIApplication.shared.open(url)
            },
            cancelBlock: nil
        )
    }

    // MARK: Lifecycle & Status Chamber

    private var lifecycleStatusChamber: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "person.badge.key.fill")
                    .font(.system(size: 12))
                    .foregroundColor(AdminSurface.primary)
                Text(Language.get("MissionControl_UserDetail_Section_Status", alter: "حالة الحساب والصلاحية التشغيلية"))
                    .font(Font.custom("Beiruti-Bold", size: 13, relativeTo: .caption))
                    .foregroundColor(AdminSurface.secondaryText)
                Spacer()
            }

            // 4 Status Options
            HStack(spacing: 6) {
                ForEach(CustomerAccountStatus.allCases) { st in
                    let isSel = selectedStatus == st
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        if st == selectedStatus { return }
                        if st == .blocked || st == .disabled {
                            PPAlertHelper.showConfirmation(
                                in: nil,
                                title: Language.get("Customer_Status_Change_Title", alter: "تأكيد تغيير حالة الحساب"),
                                subtitle: String(format: Language.get("Customer_Status_Change_Subtitle", alter: "هل أنت متأكد من تغيير حالة حساب العميل (%@) إلى '%@'؟"), customer.name, st.title),
                                confirmButton: Language.get("Confirm", alter: "تأكيد التغيير"),
                                cancelButton: Language.get("Cancel", alter: "إلغاء"),
                                icon: UIImage(systemName: st.icon),
                                confirmBlock: { _, didConfirm in
                                    guard didConfirm else { return }
                                    selectedStatus = st
                                    viewModel.updateCustomerStatus(customer: customer, toStatus: st)
                                },
                                cancelBlock: nil
                            )
                        } else {
                            selectedStatus = st
                            viewModel.updateCustomerStatus(customer: customer, toStatus: st)
                        }
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: st.icon)
                                .font(.system(size: 12, weight: .semibold))
                            Text(st.title)
                                .font(Font.custom(isSel ? "Beiruti-Bold" : "Beiruti-Regular", size: 11, relativeTo: .caption2))
                                .lineLimit(1)
                        }
                        .foregroundColor(isSel ? .white : st.color)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(
                            isSel ? st.color : st.color.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(isSel ? Color.clear : st.color.opacity(0.25), lineWidth: 1)
                        )
                    }
                    .buttonStyle(PlainButtonStyle())
                }
            }
        }
        .padding(14)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(AdminSurface.hairline))
    }

    // MARK: Official Verification Card

    private var officialVerificationCard: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(red: 0.12, green: 0.50, blue: 0.90).opacity(0.12))
                    .frame(width: 40, height: 40)
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(Color(red: 0.12, green: 0.50, blue: 0.90))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(Language.get("MissionControl_Customers_Verified", alter: "توثيق الحساب رسمياً"))
                    .font(Font.custom("Beiruti-Bold", size: 14.5, relativeTo: .body))
                    .foregroundColor(AdminSurface.primaryText)
                Text(Language.get("MissionControl_Customers_Verified_Desc", alter: "يمنح الحساب علامة التوثيق المعتمدة والأولوية في التعاملات"))
                    .font(Font.custom("Beiruti-Regular", size: 11.5, relativeTo: .caption))
                    .foregroundColor(AdminSurface.secondaryText)
            }

            Spacer()

            Toggle("", isOn: Binding(
                get: { isVerified },
                set: { val in
                    if !val {
                        PPAlertHelper.showConfirmation(
                            in: nil,
                            title: Language.get("Unverify_Customer_Title", alter: "إلغاء توثيق الحساب"),
                            subtitle: String(format: Language.get("Unverify_Customer_Subtitle", alter: "هل ترغب في سحب شارة التوثيق المعتمدة من حساب العميل (%@)؟"), customer.name),
                            confirmButton: Language.get("Confirm", alter: "تأكيد الإلغاء"),
                            cancelButton: Language.get("Cancel", alter: "تراجع"),
                            icon: UIImage(systemName: "shield.slash"),
                            confirmBlock: { _, didConfirm in
                                guard didConfirm else { return }
                                isVerified = false
                                viewModel.toggleVerification(customer: customer)
                            },
                            cancelBlock: nil
                        )
                    } else {
                        isVerified = true
                        viewModel.toggleVerification(customer: customer)
                    }
                }
            ))
            .labelsHidden()
            .accessibilityLabel(Language.get("MissionControl_Customers_Verified", alter: "توثيق الحساب رسمياً"))
            .tint(Color(red: 0.12, green: 0.50, blue: 0.90))
        }
        .padding(14)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(AdminSurface.hairline))
    }

    // MARK: Capabilities Matrix (Features)

    private var sovereignCapabilityGroups: [[PPCustomerFeatureItem]] {
        let items = PPCustomerCatalog.features
        return [Array(items.prefix(3)), Array(items.dropFirst(3).prefix(2)), Array(items.dropFirst(5))]
    }

    private var capabilitiesMatrixSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 12))
                    .foregroundColor(AdminSurface.primary)
                Text(Language.get("MissionControl_UserDetail_Section_Features", alter: "صلاحيات ومزايا المنصة للمستخدم"))
                    .font(Font.custom("Beiruti-Bold", size: 13, relativeTo: .caption))
                    .foregroundColor(AdminSurface.secondaryText)
                Spacer()
            }

            ForEach(sovereignCapabilityGroups.indices, id: \.self) { index in
            VStack(alignment: .leading, spacing: 8) {
                Text([Language.get("SOV11_Customer_AnimalGroup", alter: "الحيوانات والتجارة"),
                      Language.get("SOV11_Customer_ServiceGroup", alter: "الخدمات والتواصل"),
                      Language.get("SOV11_Customer_MarketGroup", alter: "السوق والمحتوى")][index])
                    .font(AdminType.footnoteBold)
                    .foregroundStyle(AdminSurface.secondaryText)
                ForEach(sovereignCapabilityGroups[index]) { item in
                    let isEnabled = features[item.id] ?? false
                    HStack(spacing: 10) {
                        ZStack {
                            Circle()
                                .fill(item.color.opacity(0.12))
                                .frame(width: 32, height: 32)
                            Image(systemName: item.icon)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(item.color)
                        }

                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title)
                                .font(AdminType.bodyBold)
                                .foregroundColor(AdminSurface.primaryText)
                            Text(item.subtitle)
                                .font(AdminType.footnote)
                                .foregroundColor(AdminSurface.secondaryText)
                        }

                        Spacer()

                        Toggle("", isOn: Binding(
                            get: { isEnabled },
                            set: { val in
                                features[item.id] = val
                                viewModel.updateFeature(customer: customer, featureKey: item.id, isEnabled: val)
                            }
                        ))
                        .labelsHidden()
                        .accessibilityLabel(item.title)
                        .tint(item.color)
                    }
                    .padding(.vertical, 4)

                    if item.id != sovereignCapabilityGroups[index].last?.id {
                        Divider().background(AdminSurface.hairline)
                    }
                }
            }
            .padding(14)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(AdminSurface.hairline))
            }
        }
    }

    // MARK: Security & Restriction Matrix

    private var restrictionsMatrixSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 12))
                    .foregroundColor(Color(uiColor: .ppError))
                Text(Language.get("MissionControl_UserDetail_Section_Restrictions", alter: "قيود الأمان والحظر الجزئي"))
                    .font(Font.custom("Beiruti-Bold", size: 13, relativeTo: .caption))
                    .foregroundColor(Color(uiColor: .ppError))
                Spacer()
            }

            VStack(spacing: 8) {
                ForEach(PPCustomerCatalog.restrictions) { item in
                    let isBlocked = restrictions[item.id] ?? false
                    HStack(spacing: 10) {
                        ZStack {
                            Circle()
                                .fill(Color(uiColor: .ppError).opacity(0.10))
                                .frame(width: 32, height: 32)
                            Image(systemName: item.icon)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(Color(uiColor: .ppError))
                        }

                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title)
                                .font(AdminType.bodyBold)
                                .foregroundColor(AdminSurface.primaryText)
                            Text(item.subtitle)
                                .font(AdminType.footnote)
                                .foregroundColor(AdminSurface.secondaryText)
                        }

                        Spacer()

                        Toggle("", isOn: Binding(
                            get: { isBlocked },
                            set: { val in
                                if val {
                                    PPAlertHelper.showConfirmation(
                                        in: nil,
                                        title: Language.get("Customer_Restriction_Apply_Title", alter: "تطبيق قيد الأمان"),
                                        subtitle: String(format: Language.get("Customer_Restriction_Apply_Subtitle", alter: "هل أنت متأكد من تفعيل قيد '%@' على حساب العميل (%@)؟"), item.title, customer.name),
                                        confirmButton: Language.get("Confirm", alter: "تأكيد التفعيل"),
                                        cancelButton: Language.get("Cancel", alter: "إلغاء"),
                                        icon: UIImage(systemName: "lock.shield.fill"),
                                        confirmBlock: { _, didConfirm in
                                            guard didConfirm else { return }
                                            restrictions[item.id] = true
                                            viewModel.updateRestriction(customer: customer, restrictionKey: item.id, isBlocked: true)
                                        },
                                        cancelBlock: nil
                                    )
                                } else {
                                    restrictions[item.id] = false
                                    viewModel.updateRestriction(customer: customer, restrictionKey: item.id, isBlocked: false)
                                }
                            }
                        ))
                        .labelsHidden()
                        .accessibilityLabel(item.title)
                        .tint(Color(uiColor: .ppError))
                    }
                    .padding(.vertical, 4)

                    if item.id != PPCustomerCatalog.restrictions.last?.id {
                        Divider().background(AdminSurface.hairline)
                    }
                }
            }
            .padding(14)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color(uiColor: .ppError).opacity(0.20), lineWidth: 1)
            )
        }
    }

    // MARK: Diagnostic Utilities Section

    private var diagnosticUtilitiesSection: some View {
        VStack(spacing: 8) {
            // Password Reset Button
            Button {
                guard !customer.email.isEmpty else {
                    let msg = Language.get("Error_NoEmail", alter: "العميل لا يمتلك بريداً إلكترونياً مسجلاً")
                    PPAlertHelper.showWarning(in: nil, title: Language.get("Warning", alter: "تنبيه"), subtitle: msg)
                    viewModel.showToast(msg)
                    return
                }
                PPAlertHelper.showConfirmation(
                    in: nil,
                    title: Language.get("Send_Password_Reset", alter: "إرسال رابط استعادة كلمة المرور"),
                    subtitle: String(format: Language.get("PasswordReset_Confirm_Subtitle", alter: "هل ترغب في إرسال رابط إعادة تعيين كلمة المرور إلى البريد الإلكتروني: %@؟"), customer.email),
                    confirmButton: Language.get("Send", alter: "إرسال الرابط"),
                    cancelButton: Language.get("Cancel", alter: "إلغاء"),
                    icon: UIImage(systemName: "key.fill"),
                    confirmBlock: { _, didConfirm in
                        guard didConfirm else { return }
                        viewModel.sendPasswordReset(email: customer.email)
                    },
                    cancelBlock: nil
                )
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "key.fill")
                        .font(.system(size: 13))
                    Text(Language.get("Send_Password_Reset", alter: "إرسال رابط استعادة كلمة المرور"))
                        .font(Font.custom("Beiruti-Bold", size: 14, relativeTo: .callout))
                    Spacer()
                    Image(systemName: Language.isRTL() ? "chevron.left" : "chevron.right")
                        .font(.system(size: 11))
                }
                .foregroundColor(AdminSurface.primary)
                .padding(14)
                .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(AdminSurface.hairline))
            }

            // Copy Full JSON Diagnostics
            Button {
                let diagnostic = "UID: \(customer.id)\nName: \(customer.name)\nEmail: \(customer.email)\nPhone: \(customer.phone)\nStatus: \(customer.status.rawValue)\nVerified: \(isVerified)"
                UIPasteboard.general.string = diagnostic
                viewModel.showToast(Language.get("Diagnostics_Copied", alter: "تم نسخ بيانات التشخيص للحافظة"))
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 13))
                    Text(Language.get("Copy_Diagnostics", alter: "نسخ تقرير الفحص التشخيصي"))
                        .font(Font.custom("Beiruti-Bold", size: 14, relativeTo: .callout))
                    Spacer()
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 11))
                }
                .foregroundColor(AdminSurface.secondaryText)
                .padding(14)
                .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(AdminSurface.hairline))
            }
        }
    }
}

// MARK: - Reimagined Customer Onboarding Chamber (Add Customer)

struct AdminAddCustomerSheet: View {
    @ObservedObject var viewModel: AdminCustomerAccountsViewModel
    var isPushMode: Bool = true
    var onBack: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    init(
        viewModel: AdminCustomerAccountsViewModel,
        isPushMode: Bool = true,
        onBack: (() -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.isPushMode = isPushMode
        self.onBack = onBack
    }

    @State private var name: String = ""
    @State private var phone: String = ""
    @State private var email: String = ""
    @State private var password: String = ""
    @State private var initialStatus: CustomerAccountStatus = .active
    @State private var isVerified: Bool = false
    @State private var isPasswordVisible: Bool = false
    @State private var isSubmitting: Bool = false
    @State private var formError: String? = nil

    var body: some View {
        VStack(spacing: 0) {
            // Sovereign Navigation Bar with balanced back/close action
            navigationBar

            ScrollView {
                VStack(spacing: 16) {
                    // Live Monogram Hero Preview
                    liveMonogramPreview

                    // Error Notification Banner
                    if let error = formError {
                        errorBanner(error)
                    }

                    // Fields Container
                    VStack(spacing: 16) {
                        sovereignRegistrationHeading
                        // Full Name
                        onboardingField(
                            title: Language.get("FullName_Field", alter: "الاسم الكامل للعميل *"),
                            placeholder: Language.get("Customer_Name_Placeholder", alter: "مثال: سالم الكواري"),
                            icon: "person.fill",
                            text: Binding(
                                get: { name },
                                set: { name = $0; if formError != nil { formError = nil } }
                            ),
                            disabled: isSubmitting
                        )

                        // Phone Number with Qatar Prefix
                        VStack(alignment: .leading, spacing: 4) {
                            Text(Language.get("Phone_Field", alter: "رقم الجوال *"))
                                .font(Font.custom("Beiruti-Bold", size: 12.5, relativeTo: .caption))
                                .foregroundColor(AdminSurface.primaryText)

                            HStack(spacing: 8) {
                                Text("🇶🇦 +974")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(AdminSurface.secondaryText)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 8)
                                    .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                                TextField("5512 3456", text: Binding(
                                    get: { phone },
                                    set: { newPhone in
                                        let digits = newPhone.filter { "0123456789".contains($0) }
                                        phone = String(digits.prefix(8))
                                        if formError != nil { formError = nil }
                                    }
                                ))
                                .font(.system(size: 14, weight: .semibold))
                                .monospacedDigit()
                                .keyboardType(.phonePad)
                                .disabled(isSubmitting)
                            }
                            .padding(6)
                            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(AdminSurface.hairline))
                        }

                        // Email
                        onboardingField(
                            title: Language.get("Email_Field", alter: "البريد الإلكتروني *"),
                            placeholder: "customer@example.com",
                            icon: "envelope.fill",
                            text: Binding(
                                get: { email },
                                set: { email = $0; if formError != nil { formError = nil } }
                            ),
                            keyboardType: .emailAddress,
                            disabled: isSubmitting
                        )

                        // Password with Generator and Eye Visibility Toggle
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(Language.get("Password_Field", alter: "كلمة المرور الأولية *"))
                                    .font(Font.custom("Beiruti-Bold", size: 12.5, relativeTo: .caption))
                                    .foregroundColor(AdminSurface.primaryText)
                                Spacer()
                                Button {
                                    password = generateSecurePassword()
                                    isPasswordVisible = true
                                    if formError != nil { formError = nil }
                                } label: {
                                    Text(Language.get("Generate_Password", alter: "توليد كلمة سر آمنة"))
                                        .font(Font.custom("Beiruti-Bold", size: 11, relativeTo: .caption2))
                                        .foregroundColor(AdminSurface.primary)
                                }
                                .disabled(isSubmitting)
                            }

                            HStack(spacing: 8) {
                                Image(systemName: "lock.fill")
                                    .foregroundColor(AdminSurface.secondaryText)
                                    .font(.system(size: 13))
                                    .frame(width: 20)

                                if isPasswordVisible {
                                    TextField("••••••••", text: Binding(
                                        get: { password },
                                        set: { password = $0; if formError != nil { formError = nil } }
                                    ))
                                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                                    .autocorrectionDisabled(true)
                                    .textInputAutocapitalization(.never)
                                    .disabled(isSubmitting)
                                } else {
                                    SecureField("••••••••", text: Binding(
                                        get: { password },
                                        set: { password = $0; if formError != nil { formError = nil } }
                                    ))
                                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                                    .autocorrectionDisabled(true)
                                    .textInputAutocapitalization(.never)
                                    .disabled(isSubmitting)
                                }

                                Button {
                                    isPasswordVisible.toggle()
                                } label: {
                                    Image(systemName: isPasswordVisible ? "eye.slash.fill" : "eye.fill")
                                        .foregroundColor(AdminSurface.secondaryText)
                                        .font(.system(size: 13))
                                        .frame(width: 24, height: 24)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 13)
                            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(AdminSurface.hairline))
                        }
                    }
                    .padding(16)
                    .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(AdminSurface.hairline.opacity(0.5), lineWidth: 0.75))

                    // Initial Verification Option
                    VStack(spacing: 10) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(Language.get("Initial_Verification", alter: "توثيق الحساب فورياً"))
                                    .font(Font.custom("Beiruti-Bold", size: 13.5, relativeTo: .body))
                                    .foregroundColor(AdminSurface.primaryText)
                                Text(Language.get("Initial_Verification_Hint", alter: "يمنح الحساب شارة التوثيق الأزرق ويتيح الوصول المباشر لكافة الخدمات"))
                                    .font(Font.custom("Beiruti-Regular", size: 11, relativeTo: .caption2))
                                    .foregroundColor(AdminSurface.secondaryText)
                            }
                            Spacer()
                            Toggle("", isOn: $isVerified)
                                .labelsHidden()
                                .accessibilityLabel(Language.get("Initial_Verification", alter: "توثيق الحساب فورياً"))
                                .tint(Color(red: 0.12, green: 0.50, blue: 0.90))
                                .disabled(isSubmitting)
                        }
                        .padding(12)
                        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(AdminSurface.hairline))
                    }

                    // Submit Action Button
                    Button {
                        submitForm()
                    } label: {
                        HStack(spacing: 8) {
                            if isSubmitting {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: "person.badge.plus")
                                    .font(.system(size: 15, weight: .bold))
                            }
                            Text(isSubmitting
                                 ? Language.get("Saving", alter: "جاري الحفظ...")
                                 : Language.get("Create_Customer_CTA", alter: "حفظ وإنشاء حساب العميل"))
                                .font(Font.custom("Beiruti-Bold", size: 15, relativeTo: .headline))
                        }
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 52)
                        .background(
                            LinearGradient(
                                colors: [AdminSurface.primary, Color(red: 0.72, green: 0.05, blue: 0.18)],
                                startPoint: .leading,
                                endPoint: .trailing
                            ),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                        )
                        .shadow(color: AdminSurface.primary.opacity(0.25), radius: 8, y: 3)
                    }
                    .disabled(isSubmitting || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .opacity((isSubmitting || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) ? 0.6 : 1.0)
                    .padding(.top, 8)
                }
                .padding(AdminSpacing.screenMargin)
            }
        }
        .background(AdminSurface.background.ignoresSafeArea())
        .navigationBarHidden(true)
        .navigationBarBackButtonHidden(true)
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
    }

    private var sovereignRegistrationHeading: some View {
        HStack(spacing: 10) {
            Image(systemName: "person.text.rectangle")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(AdminSurface.primary)
                .frame(width: 42, height: 42)
                .background(AdminSurface.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 13))
            VStack(alignment: .leading, spacing: 2) {
                Text(Language.get("SOV11_Customer_RegistrationHeading", alter: "بيانات الحساب"))
                    .font(AdminType.headline)
                Text(Language.get("SOV11_Customer_RegistrationHint", alter: "بيانات التواصل وتسجيل الدخول"))
                    .font(AdminType.footnote)
                    .foregroundStyle(AdminSurface.secondaryText)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(AdminSurface.primaryText)
        .accessibilityElement(children: .combine)
    }

    private var navigationBar: some View {
        AdminSovereignNavigationBar(
            title: Language.get("NewCustomer_Title", alter: "تسجيل عميل جديد"),
            subtitle: Language.get("CommandCenter_Customers_Workspace", alter: "عمليات العملاء • بطاقة جديدة"),
            statusDotColor: Color(uiColor: .ppSuccess),
            isModal: !isPushMode,
            onBack: {
                if let onBack = onBack {
                    onBack()
                } else {
                    dismiss()
                }
            }
        )
    }

    private func errorBanner(_ error: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(Color(uiColor: .ppError))

            Text(error)
                .font(Font.custom("Beiruti-Bold", size: 13, relativeTo: .subheadline))
                .foregroundColor(AdminSurface.primaryText)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 4)

            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                    formError = nil
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(AdminSurface.secondaryText)
                    .padding(6)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(uiColor: .ppError).opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color(uiColor: .ppError).opacity(0.25), lineWidth: 1)
        )
        .transition(.opacity.combined(with: .scale(scale: 0.95)))
    }

    private var liveMonogramPreview: some View {
        VStack(spacing: 6) {
            ZStack {
                LinearGradient(
                    colors: [AdminSurface.primary, Color(red: 0.75, green: 0.15, blue: 0.35)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Text(calculatedInitials)
                    .font(Font.custom("Beiruti-Bold", size: 24, relativeTo: .title2))
                    .foregroundColor(.white)
            }
            .frame(width: 84, height: 84)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: AdminSurface.primary.opacity(0.20), radius: 8, y: 3)

            Text(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Language.get("NewCustomer_Preview", alter: "معاينة هوية العميل") : name)
                .font(Font.custom("Beiruti-Bold", size: 15, relativeTo: .headline))
                .foregroundColor(AdminSurface.primaryText)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 4)
        .padding(.bottom, 6)
    }

    private var calculatedInitials: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "PP" }
        let components = trimmed.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        if components.count >= 2,
           let firstChar = components.first?.first,
           let lastChar = components.last?.first {
            return "\(firstChar)\(lastChar)".uppercased()
        }
        return String(trimmed.prefix(2)).uppercased()
    }

    private func onboardingField(
        title: String,
        placeholder: String,
        icon: String,
        text: Binding<String>,
        keyboardType: UIKeyboardType = .default,
        disabled: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(Font.custom("Beiruti-Bold", size: 12.5, relativeTo: .caption))
                .foregroundColor(AdminSurface.primaryText)

            HStack(spacing: 8) {
                Image(systemName: icon)
                    .foregroundColor(AdminSurface.secondaryText)
                    .font(.system(size: 13))
                    .frame(width: 20)

                TextField(placeholder, text: text)
                    .font(Font.custom("Beiruti-Regular", size: 14, relativeTo: .body))
                    .keyboardType(keyboardType)
                    .autocorrectionDisabled(true)
                    .textInputAutocapitalization(.never)
                    .disabled(disabled)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 13)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(AdminSurface.hairline))
        }
    }

    private func generateSecurePassword() -> String {
        let chars = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!@#$%"
        return String((0..<10).compactMap { _ in chars.randomElement() })
    }

    private func submitForm() {
        guard !isSubmitting else { return }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let digitsOnly = phone.filter { "0123456789".contains($0) }

        guard trimmedName.count >= 2 else {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                formError = Language.get("Error_NameRequired", alter: "يرجى كتابة اسم العميل بالكامل (حرفين على الأقل)")
            }
            return
        }
        guard trimmedEmail.contains("@") && trimmedEmail.contains(".") else {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                formError = Language.get("Error_Customer_InvalidEmail", alter: "يرجى كتابة بريد إلكتروني صالح")
            }
            return
        }
        guard password.count >= 6 else {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                formError = Language.get("Error_Customer_WeakPassword", alter: "كلمة المرور يجب أن تكون ٦ خانات على الأقل")
            }
            return
        }

        let fullPhone = digitsOnly.isEmpty ? "" : "+974" + digitsOnly

        formError = nil
        isSubmitting = true
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()

        viewModel.createCustomer(
            name: trimmedName,
            email: trimmedEmail,
            phone: fullPhone,
            password: password,
            initialStatus: initialStatus,
            isVerified: isVerified
        ) { success, errDesc in
            isSubmitting = false
            if success {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                if let onBack = onBack {
                    onBack()
                } else {
                    dismiss()
                }
            } else {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                    formError = errDesc ?? Language.get("Error_Customer_Failed", alter: "تعذر إنشاء الحساب")
                }
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
    }
}

// MARK: - Skeleton & Empty State Helpers

private struct CustomerSkeletonCard: View {
    @State private var isShimmering: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(AdminSurface.control)
                    .frame(width: 52, height: 52)

                VStack(alignment: .leading, spacing: 6) {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(AdminSurface.control)
                        .frame(width: 140, height: 15)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(AdminSurface.control)
                        .frame(width: 170, height: 12)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(AdminSurface.control)
                        .frame(width: 90, height: 10)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 8) {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(AdminSurface.control)
                        .frame(width: 60, height: 20)
                    RoundedRectangle(cornerRadius: 10)
                        .fill(AdminSurface.control)
                        .frame(width: 68, height: 28)
                }
            }
        }
        .padding(13)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(AdminSurface.hairline))
        .opacity(isShimmering ? 0.85 : 0.45)
        .onAppear {
            withAnimation(Animation.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                isShimmering = true
            }
        }
    }
}

private struct CustomerEmptyStateView: View {
    let query: String
    let onReset: () -> Void

    private var emptyBodyText: String {
        if query.isEmpty {
            return Language.get("MissionControl_Customers_SourceEmpty_Body", alter: "لا توجد سجلات عملاء نشطة في قاعدة البيانات حالياً.")
        }
        let template = Language.get("MissionControl_Customers_FilteredEmpty_Body", alter: "لم نجد حساباً يطابق البحث '%@'.")
        return template.contains("%@") ? String(format: template, query) : template
    }

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: query.isEmpty ? "person.2.slash" : "magnifyingglass")
                .font(.system(size: 42, weight: .light))
                .foregroundColor(AdminSurface.secondaryText.opacity(0.6))
                .padding(.top, 36)

            VStack(spacing: 4) {
                Text(query.isEmpty
                     ? Language.get("MissionControl_Customers_SourceEmpty_Title", alter: "لا توجد حسابات عملاء")
                     : Language.get("MissionControl_Customers_FilteredEmpty_Title", alter: "لا توجد نتائج مطابقة"))
                    .font(Font.custom("Beiruti-Bold", size: 16, relativeTo: .headline))
                    .foregroundColor(AdminSurface.primaryText)

                Text(emptyBodyText)
                    .font(Font.custom("Beiruti-Regular", size: 12.5, relativeTo: .caption))
                    .foregroundColor(AdminSurface.secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }

            if !query.isEmpty {
                Button(action: onReset) {
                    Text(Language.get("Clear_Search", alter: "إلغاء التصفية وإظهار الكل"))
                        .font(Font.custom("Beiruti-Bold", size: 13, relativeTo: .callout))
                        .foregroundColor(AdminSurface.primary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                        .background(AdminSurface.primary.opacity(0.10), in: Capsule())
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }
}

// MARK: - Legacy Wrappers & Exported Hosting Controllers

private struct AdminLegacyViewControllerWrapper: UIViewControllerRepresentable {
    let factory: () -> UIViewController
    func makeUIViewController(context: Context) -> UIViewController { factory() }
    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
}

struct AdminUserManagementView: View {
    let controllerFactory: () -> UIViewController
    var titleText: String
    var onDismiss: (() -> Void)? = nil
    
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            AdminSurface.background.ignoresSafeArea()

            AdminLegacyViewControllerWrapper { controllerFactory() }
                .ignoresSafeArea()
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
    }
}

struct AdminSupportThreadView: View {
    let controllerFactory: () -> UIViewController
    var onDismiss: (() -> Void)? = nil
    
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            AdminSurface.background.ignoresSafeArea()

            VStack(spacing: 0) {
                dossierHeaderView
                AdminLegacyViewControllerWrapper { controllerFactory() }
            }
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
    }

    private var dossierHeaderView: some View {
        AdminSovereignNavigationBar(
            title: Language.get("Support_Thread", alter: "محادثة الدعم"),
            subtitle: Language.get("Chats", alter: "المحادثات"),
            onBack: {
                if let onDismiss {
                    onDismiss()
                } else {
                    dismiss()
                }
            }
        )
    }
}

@objc(PPAdminUsersListHostingController)
public final class PPAdminUsersListHostingController: UIViewController {
    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppBackground
        extendedLayoutIncludesOpaqueBars = true
        edgesForExtendedLayout = .all

        let host = UIHostingController(
            rootView: AdminUsersListView(onDismiss: { [weak self] in
                guard let self = self else {
                    PPAdminNavigationFallback.popOrDismiss()
                    return
                }
                PPAdminNavigationFallback.popOrDismiss(from: self)
            }).ignoresSafeArea()
        )
        host.extendedLayoutIncludesOpaqueBars = true
        host.edgesForExtendedLayout = .all
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        self.navigationController?.setNavigationBarHidden(true, animated: animated)
    }
}

@available(iOS 16.0, *)
@objc(PPAdminChatsHostingController)
public final class PPAdminChatsHostingController: UIViewController {
    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppBackground
        extendedLayoutIncludesOpaqueBars = true
        edgesForExtendedLayout = .all

        let host = UIHostingController(
            rootView: AdminChatsView(onDismiss: { [weak self] in
                guard let self = self else {
                    PPAdminNavigationFallback.popOrDismiss()
                    return
                }
                PPAdminNavigationFallback.popOrDismiss(from: self)
            }).ignoresSafeArea()
        )
        host.extendedLayoutIncludesOpaqueBars = true
        host.edgesForExtendedLayout = .all
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        self.navigationController?.setNavigationBarHidden(true, animated: animated)
    }
}

@objc(PPAdminUserManagementHostingController)
public final class PPAdminUserManagementHostingController: UIViewController {
    private let contentController: UIViewController
    private let titleText: String

    @objc(initWithController:titleText:)
    public init(controller: UIViewController, titleText: String) {
        contentController = controller
        self.titleText = titleText
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PPAdminUserManagementHostingController must be created programmatically.")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppBackground

        let controller = contentController
        let host = UIHostingController(
            rootView: AdminUserManagementView(
                controllerFactory: { controller },
                titleText: titleText,
                onDismiss: { [weak self] in
                    guard let self = self else {
                        PPAdminNavigationFallback.popOrDismiss()
                        return
                    }
                    PPAdminNavigationFallback.popOrDismiss(from: self)
                }
            )
        )
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        self.navigationController?.setNavigationBarHidden(true, animated: animated)
    }
}

@objc(PPAdminSupportThreadHostingController)
public final class PPAdminSupportThreadHostingController: UIViewController {
    private let contentController: UIViewController

    @objc(initWithController:)
    public init(controller: UIViewController) {
        contentController = controller
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PPAdminSupportThreadHostingController must be created programmatically.")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppBackground

        let controller = contentController
        let host = UIHostingController(
            rootView: AdminSupportThreadView(
                controllerFactory: { controller },
                onDismiss: { [weak self] in
                    guard let self = self else {
                        PPAdminNavigationFallback.popOrDismiss()
                        return
                    }
                    PPAdminNavigationFallback.popOrDismiss(from: self)
                }
            )
        )
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        self.navigationController?.setNavigationBarHidden(true, animated: animated)
    }
}
