//
//  UsersListView.swift
//  PurePetsAdmin
//

import SwiftUI
import UIKit
import FirebaseFirestore
import FirebaseAuth
import FirebaseCore
import FirebaseFunctions

// MARK: - Customer Status Model

enum CustomerAccountStatus: String, CaseIterable, Identifiable, Sendable {
    case active = "active"
    case pendingReview = "pending_review"
    case disabled = "disabled"
    case blocked = "blocked"

    // Display-only states must never be sent to an account-management callable.
    case suspended, deleted, needsReview
    static let manageable: [Self] = [.active, .pendingReview, .disabled, .blocked]

    var id: String { rawValue }

    var title: String {
        switch self {
        case .active:
            return Language.get("MissionControl_Customers_Status_Active", alter: "نشط")
        case .pendingReview:
            return Language.get("MissionControl_Customers_Status_PendingReview", alter: "قيد المراجعة")
        case .disabled:
            return Language.get("MissionControl_Customers_Status_Disabled", alter: "معطّل")
        case .blocked:
            return Language.get("MissionControl_Customers_Status_Blocked", alter: "محظور")
        case .suspended: return Language.get("CustomerProfile_Suspended", alter: nil)
        case .deleted: return Language.get("CustomerProfile_Deleted", alter: nil)
        case .needsReview: return Language.get("CustomerProfile_NeedsReview", alter: nil)
        }
    }

    var icon: String {
        switch self {
        case .active: return "checkmark.seal.fill"
        case .pendingReview: return "clock.badge.exclamationmark.fill"
        case .disabled: return "slash.circle.fill"
        case .blocked: return "nosign"
        case .suspended, .needsReview: return "exclamationmark.triangle"
        case .deleted: return "person.crop.circle.badge.minus"
        }
    }

    var color: Color {
        switch self {
        case .active: return Color(uiColor: .ppSuccess)
        case .pendingReview: return Color(uiColor: .ppWarning)
        case .disabled: return Color(uiColor: .ppTextSecondary)
        case .blocked, .deleted: return Color(uiColor: .ppError)
        case .suspended, .needsReview: return Color(uiColor: .ppWarning)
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
    let lifecycleReadOnly: Bool
    let isVerified: Bool
    let isOnline: Bool
    let hasPresence: Bool
    let lastSeen: Date?
    let createdAt: Date?
    let lastLogin: Date?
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
        guard let digits = dialNumber else { return phone }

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

    // Only the eight customer settings belong in this count. Provider grants are separate.
    fileprivate func enabled(_ feature: CustomerFeature) -> Bool {
        features[feature.rawValue] ?? feature.defaultValue
    }

    fileprivate func restricted(_ restriction: CustomerRestriction) -> Bool {
        restrictions[restriction.rawValue] == true
    }

    var activeFeaturesCount: Int {
        CustomerFeature.allCases.filter { enabled($0) }.count
    }

    fileprivate var dialNumber: String? {
        let trimmed = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        var digits = ""
        for (index, character) in trimmed.enumerated() {
            if let digit = character.wholeNumberValue, (0...9).contains(digit) {
                digits.append(String(digit))
            } else if character.isWhitespace || "().-".contains(character) || (index == 0 && character == "+") {
                continue
            } else {
                return nil
            }
        }
        let international = trimmed.hasPrefix("+") || digits.hasPrefix("00")
        if digits.hasPrefix("00") { digits.removeFirst(2) }
        guard (5...15).contains(digits.count), digits.contains(where: { $0 != "0" }) else { return nil }
        return international ? "+" + digits : digits
    }

    fileprivate var contactEmail: String? {
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty,
              email.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              !email.contains(where: { ",;<>".contains($0) }) else { return nil }
        return email
    }

    var supportsAccountEdits: Bool { accountType == "user" && !lifecycleReadOnly }

    var requiresAttention: Bool {
        status != .active || lifecycleReadOnly || hasRestrictions
    }
}

// MARK: - Customer filters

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

// MARK: - Customer settings supported by the existing userAccess callables

private enum CustomerFeature: String, CaseIterable, Identifiable, Sendable {
    case canPostPetAds, canPostAdoption, canSellAccessories, canOfferServices
    case canUseChat, canUseStories, canAccessPremiumMarketplace, canAccessProviderMarketplace

    var id: String { rawValue }

    // Matches DEFAULT_USER_FEATURES. An explicit false must override a missing-key default.
    var defaultValue: Bool {
        switch self {
        case .canPostPetAds, .canPostAdoption, .canSellAccessories, .canUseChat, .canUseStories: true
        case .canOfferServices, .canAccessPremiumMarketplace, .canAccessProviderMarketplace: false
        }
    }

    var title: String { Language.get("SOV11_Customer_\(rawValue)_Title", alter: nil) }

    var icon: String {
        switch self {
        case .canPostPetAds: "pawprint"
        case .canPostAdoption: "heart"
        case .canSellAccessories: "tag"
        case .canOfferServices: "briefcase"
        case .canUseChat: "bubble.left.and.bubble.right"
        case .canUseStories: "camera"
        case .canAccessPremiumMarketplace: "star"
        case .canAccessProviderMarketplace: "building.2"
        }
    }
}

private enum CustomerRestriction: String, CaseIterable, Identifiable, Sendable {
    case postingBlocked, chatBlocked, purchaseBlocked, withdrawalBlocked

    var id: String { rawValue }
    var title: String { Language.get("SOV11_Customer_\(rawValue)_Title", alter: nil) }
    var activeDescription: String { Language.get("SOV11_Customer_\(rawValue)_Detail", alter: nil) }

    var icon: String {
        switch self {
        case .postingBlocked: "rectangle.and.pencil.and.ellipsis"
        case .chatBlocked: "bubble.left"
        case .purchaseBlocked: "cart"
        case .withdrawalBlocked: "banknote"
        }
    }
}

private enum CustomerContact: CaseIterable, Identifiable {
    case call, whatsApp, email
    var id: Self { self }

    var title: String {
        switch self {
        case .call: Language.get("Call", alter: nil)
        case .whatsApp: Language.get("WhatsApp", alter: nil)
        case .email: Language.get("Email", alter: nil)
        }
    }

    var image: UIImage? {
        switch self {
        case .call: UIImage(systemName: "phone.fill")
        case .whatsApp: UIImage(named: "whatsapp") ?? UIImage(systemName: "message.fill")
        case .email: UIImage(systemName: "envelope.fill")
        }
    }

    func destination(for customer: PPCustomerAccountModel) -> URL? {
        switch self {
        case .call:
            guard let number = customer.dialNumber else { return nil }
            return URL(string: "tel:\(number)")
        case .whatsApp:
            guard let number = customer.dialNumber else { return nil }
            return URL(string: "https://wa.me/\(number.filter(\.isNumber))")
        case .email:
            guard let email = customer.contactEmail else { return nil }
            var address = URLComponents()
            address.scheme = "mailto"
            address.path = email
            return address.url
        }
    }
}

private enum CustomerPermission: String {
    case account = "users.manage"
    case features = "users.features.manage"
    case restrictions = "users.restrictions.manage"
}

private enum CustomerChange: Equatable, Sendable {
    case status(CustomerAccountStatus)
    case verification(Bool)
    case feature(CustomerFeature, Bool)
    case restriction(CustomerRestriction, Bool)
    case resetPassword(String)

    var permission: CustomerPermission {
        switch self {
        case .status, .verification, .resetPassword: .account
        case .feature: .features
        case .restriction: .restrictions
        }
    }

    func matches(_ customer: PPCustomerAccountModel) -> Bool {
        switch self {
        case .status(let value): customer.status == value
        case .verification(let value): customer.isVerified == value
        case .feature(let key, let value): customer.enabled(key) == value
        case .restriction(let key, let value): customer.restricted(key) == value
        case .resetPassword: false
        }
    }

    func canApply(to current: PPCustomerAccountModel, from original: PPCustomerAccountModel) -> Bool {
        guard current.id == original.id, current.name == original.name, current.status == original.status,
              !matches(current) else { return false }
        switch self {
        case .status(let value): return CustomerAccountStatus.manageable.contains(value)
        case .verification: return original.isVerified == current.isVerified
        case .feature(let key, _):
            return original.enabled(key) == current.enabled(key) && original.restrictions == current.restrictions
        case .restriction(let key, _): return original.restricted(key) == current.restricted(key)
        case .resetPassword(let address): return current.contactEmail == address
        }
    }

    func accepted(_ result: [AnyHashable: Any]?, uid: String) -> Bool {
        guard let result, result["ok"] as? Bool == true, result["uid"] as? String == uid else { return false }
        switch self {
        case .status(let status):
            return (result["updates"] as? [String: Any])?["accountStatus"] as? String == status.rawValue
        case .verification(let value):
            return result["verified"] as? Bool == value
        case .feature(let key, let value):
            return (result["features"] as? [String: Any])?[key.rawValue] as? Bool == value
        case .restriction(let key, let value):
            return (result["restrictions"] as? [String: Any])?[key.rawValue] as? Bool == value
        case .resetPassword:
            return false
        }
    }

    func confirmation(for customer: PPCustomerAccountModel) -> (title: String, message: String, action: String, icon: String) {
        let who = "\(customer.displayTitle) · \u{2066}\(customer.shortUID)\u{2069}"
        switch self {
        case .status(let status):
            let message = String(format: Language.get("CustomerProfile_ChangeStatus", alter: nil),
                                 who, customer.status.title, status.title)
            let action = status == .blocked ? "Block" : (customer.status == .blocked ? "Unblock" : "Apply")
            return (Language.get("CustomerProfile_Status", alter: nil), message, Language.get(action, alter: nil), status.icon)
        case .verification(let value):
            let action = Language.get(value ? "Verify" : "Unverify", alter: nil)
            let message = Language.get(value ? "CustomerProfile_AddBadge" : "CustomerProfile_RemoveBadge", alter: nil)
            return (action, String(format: message, who), action, value ? "checkmark.seal" : "shield.slash")
        case .feature(let key, let value):
            let message = Language.get(value ? "CustomerProfile_EnableFor" : "CustomerProfile_DisableFor", alter: nil)
            let action = Language.get(value ? "CustomerProfile_Enable" : "CustomerProfile_Disable", alter: nil)
            return (key.title, String(format: message, who), action, key.icon)
        case .restriction(let key, let value):
            let message = Language.get(value ? "CustomerProfile_ApplyTo" : "CustomerProfile_LiftFor", alter: nil)
            let action = Language.get(value ? "CustomerProfile_Restrict" : "CustomerProfile_Lift", alter: nil)
            return (key.title, String(format: message, who), action, value ? "lock" : "lock.open")
        case .resetPassword(let email):
            let message = String(format: Language.get("CustomerProfile_ResetFor", alter: nil), who, "\u{2066}\(email)\u{2069}")
            return (Language.get("Send_Password_Reset", alter: nil), message, Language.get("Send", alter: nil), "key")
        }
    }

    var successMessage: String {
        switch self {
        case .status: Language.get("Customer_Status_Updated", alter: nil)
        case .verification(let verified):
            Language.get(verified ? "Customer_Verified_Success" : "Customer_Unverified_Success", alter: nil)
        case .feature: Language.get("Customer_Feature_Updated", alter: nil)
        case .restriction: Language.get("Customer_Restriction_Updated", alter: nil)
        case .resetPassword: Language.get("PasswordReset_Sent", alter: nil)
        }
    }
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
    struct ProfileSelection: Identifiable {
        let id: String
    }

    fileprivate struct Notice: Identifiable {
        let id = UUID()
        let text: String
        let isError: Bool
        let needsRefresh: Bool
    }

    private struct PendingChange {
        let id = UUID()
        let change: CustomerChange
        var accepted = false
    }

    @Published var activeDossierCustomer: ProfileSelection?
    @Published var isAddCustomerSheetPresented = false
    @Published private(set) var serverCurrent = false
    @Published fileprivate private(set) var notices: [String: Notice] = [:]
    @Published private var pending: [String: PendingChange] = [:]

    // This projection only invalidates a previous read. Firestore authorizes the new
    // query and the existing callables remain responsible for every account change.
    private struct StaffContext: Equatable {
        let revision: Int
        let mode: String?
        let role: String
        let explicit: [String]
        let global: [String]
        let hasGlobalScope: Bool

        init(_ staff: PPStaffDoc) {
            revision = staff.revision
            mode = staff.authorizationMode
            role = staff.roleIdentifier
            explicit = staff.explicitPermissions
            global = staff.authorizationGlobalPermissions
            hasGlobalScope = staff.hasGlobalScope()
        }
    }

    private var readContext: StaffContext?
    private var refreshRequired: [String: UUID] = [:]
    private var actorID: String?
    private var generation = UUID()
    private var staffObservation: NSKeyValueObservation?
    private nonisolated(unsafe) var authObservation: AuthStateDidChangeListenerHandle?
    private nonisolated(unsafe) var listener: (any ListenerRegistration)?

    init() {
        // Reuse the session bridge's staff observation, including the UIKit entry point.
        staffObservation = PPStaffAuth.shared().observe(\.cachedCurrentStaff, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.sessionChanged() }
        }
        authObservation = Auth.auth().addStateDidChangeListener { [weak self] _, _ in
            DispatchQueue.main.async { self?.sessionChanged() }
        }
        startListening()
    }

    deinit {
        listener?.remove()
        if let authObservation { Auth.auth().removeStateDidChangeListener(authObservation) }
    }

    private var currentStaff: PPStaffDoc? {
        guard let uid = Auth.auth().currentUser?.uid, !uid.isEmpty,
              actorID == nil || actorID == uid,
              let staff = PPStaffAuth.shared().cachedCurrentStaff,
              staff.uid == uid, staff.isActive(),
              ["legacy", "shadow", "prepared", "enforced"].contains(staff.authorizationMode ?? "legacy")
        else { return nil }
        return staff
    }

    fileprivate func permits(_ permission: CustomerPermission) -> Bool {
        guard let staff = currentStaff, staff.hasPermission(permission.rawValue) else { return false }
        switch staff.authorizationMode {
        case "enforced": return staff.authorizationGlobalPermissions.contains(permission.rawValue)
        case nil, "legacy", "shadow", "prepared": return staff.explicitPermissions.contains(permission.rawValue)
        default: return false
        }
    }

    fileprivate func customer(_ id: String) -> PPCustomerAccountModel? {
        guard let staff = currentStaff, readContext == StaffContext(staff) else { return nil }
        return allCustomers.first { $0.id == id }
    }

    fileprivate func isSaving(_ id: String) -> Bool { pending[id] != nil }

    fileprivate func actionsAvailable(_ id: String) -> Bool {
        serverCurrent && !isSaving(id) && refreshRequired[id] == nil
    }

    fileprivate func canEdit(_ customer: PPCustomerAccountModel, _ permission: CustomerPermission) -> Bool {
        actionsAvailable(customer.id) && customer.supportsAccountEdits && permits(permission)
    }

    private func sessionChanged() {
        guard let staff = currentStaff else {
            invalidateSession()
            return
        }
        if readContext != StaffContext(staff) {
            invalidateSession()
            startListening()
        }
    }

    private func invalidateSession() {
        generation = UUID()
        listener?.remove()
        listener = nil
        readContext = nil
        pending.removeAll()
        refreshRequired.removeAll()
        notices.removeAll()
        serverCurrent = false
        allCustomers = []
        filteredCustomers = []
        isLoading = false
        isRefreshing = false
        errorMessage = Language.get("CustomerProfile_AccessDenied", alter: nil)
    }

    // Telemetry stats
    var totalCount: Int { allCustomers.count }
    var activeCount: Int { allCustomers.filter { $0.status == .active }.count }
    var verifiedCount: Int { allCustomers.filter { $0.isVerified }.count }
    var attentionCount: Int { allCustomers.filter { $0.requiresAttention }.count }
    var blockedCount: Int { allCustomers.filter { $0.status == .blocked }.count }

    func startListening() {
        guard let staff = currentStaff else {
            invalidateSession()
            return
        }
        // A UIKit host can exist before Auth restoration. Bind the first confirmed
        // staff session once and never transfer this presentation to another actor.
        if actorID == nil { actorID = staff.uid }
        let context = StaffContext(staff)
        if readContext != context {
            allCustomers = []
            filteredCustomers = []
        }
        readContext = context
        let generation = UUID()
        self.generation = generation
        listener?.remove()
        serverCurrent = false
        isLoading = allCustomers.isEmpty
        isRefreshing = !isLoading
        errorMessage = nil

        listener = Firestore.firestore().collection("UsersCol")
            .addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
                DispatchQueue.main.async {
                    guard let self, self.generation == generation else { return }
                    guard let staff = self.currentStaff, StaffContext(staff) == context else {
                        self.sessionChanged()
                        return
                    }
                    guard let snapshot, error == nil else {
                        self.isLoading = false
                        self.isRefreshing = false

                        self.serverCurrent = false
                        self.allCustomers = []
                        self.filteredCustomers = []
                        let denied = (error as NSError?)?.code == FirestoreErrorCode.permissionDenied.rawValue
                        self.errorMessage = Language.get(denied ? "CustomerProfile_AccessDenied" : "CustomerProfile_LoadFailed", alter: nil)
                        return
                    }

                    // Never disclose a previous session's disk cache. A previously confirmed
                    // profile may stay visible, read-only, while connectivity recovers.
                    guard !snapshot.metadata.isFromCache, !snapshot.metadata.hasPendingWrites else {
                        self.serverCurrent = false
                        self.scheduleOfflineState(generation)
                        return
                    }
                    self.isLoading = false
                    self.isRefreshing = false
                    self.errorMessage = nil
                    let refreshed = self.refreshRequired.filter { $0.value != generation }
                    for uid in refreshed.keys {
                        self.refreshRequired[uid] = nil
                        self.notices[uid] = nil
                    }

                    self.allCustomers = snapshot.documents.compactMap { Self.parseCustomer($0) }
                    self.serverCurrent = true
                    self.applyFilter()
                    self.reconcileChanges()
                }
            }
    }

    private func scheduleOfflineState(_ generation: UUID) {
        // An initial local snapshot usually precedes a server snapshot, even online.
        guard isLoading || isRefreshing else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.generation == generation, !self.serverCurrent, self.errorMessage == nil else { return }
            self.isLoading = false
            self.isRefreshing = false
            if self.allCustomers.isEmpty {
                self.errorMessage = Language.get("CustomerProfile_Offline", alter: nil)
            }
        }
    }

    /// The status callable controls accountStatus, blocked and isBlocked only. A second
    /// lifecycle flag cannot be cleared by choosing Active in this screen.
    private static func lifecycle(_ data: [String: Any]) -> (status: CustomerAccountStatus, readOnly: Bool) {
        let primary = data["accountStatus"] as? String
        let legacy = data["status"] as? String
        let values = [primary, legacy].compactMap { $0 }
        func asserted(_ keys: String...) -> Bool { keys.contains { data[$0] as? Bool == true } }

        if asserted("isDeleted", "deleted") || values.contains("deleted") { return (.deleted, true) }
        if asserted("isSuspended", "suspended") || values.contains("suspended") { return (.suspended, true) }
        if asserted("banned") || values.contains("banned") { return (.blocked, true) }
        if asserted("deactivated", "disabled", "isDisabled") || values.contains("deactivated") {
            return (.disabled, true)
        }
        if data["status"] != nil, legacy != "active" {
            return (legacy.flatMap(CustomerAccountStatus.init(rawValue:)) ?? .needsReview, true)
        }

        let blocked = asserted("isBlocked", "blocked")
        let blockedFlagsDisagree = (data["isBlocked"] as? Bool) == false || (data["blocked"] as? Bool) == false
        if blocked || primary == "blocked" {
            let conflict = blockedFlagsDisagree || (data["accountStatus"] != nil && primary != "blocked")
            return (.blocked, conflict)
        }
        guard data["accountStatus"] != nil else { return (.active, false) }
        guard let primary, let status = CustomerAccountStatus(rawValue: primary),
              CustomerAccountStatus.manageable.contains(status) else { return (.needsReview, true) }
        return (status, false)
    }

    private static func parseCustomer(_ document: QueryDocumentSnapshot) -> PPCustomerAccountModel? {
        let data = document.data()
        func text(_ keys: String...) -> String? {
            for key in keys {
                if let value = (data[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !value.isEmpty { return value }
            }
            return nil
        }
        func flags(_ key: String) -> [String: Bool] {
            // An unrelated legacy field must not cause the complete map to disappear.
            let values = data[key] as? [String: Any] ?? [:]
            // Match the server distinction between a missing key and a present
            // value that is not true. Only absent customer features inherit defaults.
            return values.mapValues { $0 as? Bool == true }
        }

        let type = text("accountType")?.lowercased() ?? "user"
        guard type != "staff" else { return nil }
        let state = lifecycle(data)
        let fullName = [text("FirstName"), text("LastName")].compactMap { $0 }.joined(separator: " ")
        let fallback = fullName.isEmpty ? Language.get("MissionControl_Customers_Unknown_Identity", alter: nil) : fullName
        return PPCustomerAccountModel(
            id: document.documentID,
            name: text("UserName", "displayName", "name") ?? fallback,
            email: text("UserEmail", "email") ?? "",
            phone: text("MobileNo", "phone", "phoneNumber") ?? "",
            photoURL: text("photoURL", "photoUrl", "UserImageUrl", "UserImageName"),
            status: state.status,
            lifecycleReadOnly: state.readOnly,
            isVerified: (data["verified"] as? Bool) ?? (data["isVerified"] as? Bool) ?? false,
            isOnline: data["onlineStatus"] as? Int == 1 || data["isOnline"] as? Bool == true,
            hasPresence: data["isOnline"] is Bool || data["onlineStatus"] is Int || data["lastSeen"] is Timestamp,
            lastSeen: (data["lastSeen"] as? Timestamp)?.dateValue(),
            createdAt: (data["createdAt"] as? Timestamp)?.dateValue(),
            lastLogin: ((data["lastLoginAt"] as? Timestamp) ?? (data["loginDate"] as? Timestamp))?.dateValue(),
            accountType: type,
            features: flags("features"),
            restrictions: flags("restrictions")
        )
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
                let dateA = a.lastSeen ?? a.createdAt ?? a.lastLogin ?? Date.distantPast
                let dateB = b.lastSeen ?? b.createdAt ?? b.lastLogin ?? Date.distantPast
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

    // MARK: - Confirm one change against the actor and the current record

    fileprivate func request(_ change: CustomerChange, for original: PPCustomerAccountModel) {
        let uid = original.id
        guard let latest = customer(uid), canEdit(latest, change.permission),
              change.canApply(to: latest, from: original) else {
            changedNotice(for: uid)
            return
        }

        let prompt = change.confirmation(for: latest)
        let screen = activeDossierCustomer?.id
        let revision = generation
        PPAlertHelper.showConfirmation(
            in: nil, title: prompt.title, subtitle: prompt.message, confirmButton: prompt.action,
            cancelButton: Language.get("Cancel", alter: nil), icon: UIImage(systemName: prompt.icon),
            confirmBlock: { [weak self] _, confirmed in
                guard confirmed, let self, self.activeDossierCustomer?.id == screen else { return }
                guard self.generation == revision, let current = self.customer(uid),
                      self.canEdit(current, change.permission), change.canApply(to: current, from: original) else {
                    self.changedNotice(for: uid)
                    return
                }
                self.submit(change, uid: uid)
            },
            cancelBlock: nil
        )
    }

    private func submit(_ change: CustomerChange, uid: String) {
        let operation = PendingChange(change: change)
        let token = operation.id
        notices[uid] = nil
        pending[uid] = operation
        let complete: AdminServiceCompletion = { [weak self] result, error in
            let accepted = error == nil && change.accepted(result, uid: uid)
            let code = (error as NSError?)?.code
            let denied = code == FunctionsErrorCode.permissionDenied.rawValue || code == FunctionsErrorCode.unauthenticated.rawValue
            DispatchQueue.main.async {
                self?.received(uid: uid, token: token, accepted: accepted, denied: denied)
            }
        }
        switch change {
        case .status(let value):
            AdminService.updateUserStatus(uid, status: value.rawValue, reason: "admin_console_update", duration: nil, completion: complete)
        case .verification(let value):
            AdminService.updateUserVerified(uid, verified: value, completion: complete)
        case .feature(let key, let value):
            AdminService.updateUserFeatures(uid, features: [key.rawValue: value], completion: complete)
        case .restriction(let key, let value):
            AdminService.updateUserRestrictions(uid, restrictions: [key.rawValue: value], completion: complete)
        case .resetPassword(let email):
            Auth.auth().sendPasswordReset(withEmail: email) { [weak self] error in
                let accepted = error == nil
                DispatchQueue.main.async {
                    self?.received(uid: uid, token: token, accepted: accepted, denied: false)
                }
            }
        }
    }

    private func received(uid: String, token: UUID, accepted: Bool, denied: Bool) {
        guard let operation = pending[uid], operation.id == token else { return }
        guard currentStaff != nil, customer(uid) != nil else {
            pending[uid] = nil
            return
        }
        if case .resetPassword = operation.change {
            pending[uid] = nil
            let text = accepted ? operation.change.successMessage : Language.get("CustomerProfile_ResetFailed", alter: nil)
            notify(uid, text, error: !accepted)
        } else if !accepted {
            pending[uid] = nil
            let key = denied ? "CustomerProfile_EditDenied" : "CustomerProfile_Unconfirmed"
            notify(uid, Language.get(key, alter: nil), error: true, refresh: true)
        } else {
            pending[uid]?.accepted = true
            reconcileChanges()
            // The callable and listener can complete in either order. Do not manufacture
            // success from a callback if the saved value never appears in the query.
            guard pending[uid]?.id == token else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                guard let self, self.pending[uid]?.id == token else { return }
                self.pending[uid] = nil
                self.notify(uid, Language.get("CustomerProfile_Unconfirmed", alter: nil), error: true, refresh: true)
            }
        }
    }

    private func reconcileChanges() {
        guard serverCurrent else { return }
        for (uid, operation) in pending {
            guard let current = customer(uid) else {
                pending[uid] = nil
                notices[uid] = nil
                continue
            }
            if operation.accepted && operation.change.matches(current) {
                pending[uid] = nil
                notify(uid, operation.change.successMessage)
            }
        }
    }

    // MARK: - Feedback in the current presentation

    private func changedNotice(for uid: String) {
        notify(uid, Language.get("CustomerProfile_Changed", alter: nil), error: true)
    }

    private func notify(_ uid: String, _ text: String, error: Bool = false, refresh: Bool = false) {
        guard currentStaff != nil else { return }
        if refresh {
            refreshRequired[uid] = generation
        } else if refreshRequired[uid] != nil {
            return
        }
        let notice = Notice(text: text, isError: error, needsRefresh: refresh)
        notices[uid] = notice
        if activeDossierCustomer?.id == uid {
            UIAccessibility.post(notification: .announcement, argument: text)
        } else if activeDossierCustomer == nil && !isAddCustomerSheetPresented {
            if error {
                PPAlertHelper.showError(in: nil, title: Language.get("Error", alter: nil), subtitle: text)
            } else {
                showToast(text)
            }
        }
        guard !refresh else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + (error ? 6 : 3)) { [weak self] in
            if self?.notices[uid]?.id == notice.id { self?.notices[uid] = nil }
        }
    }

    // MARK: - Contact and clipboard actions shared by the profile and list shortcuts

    fileprivate func contact(_ method: CustomerContact, for original: PPCustomerAccountModel) {
        let uid = original.id
        guard actionsAvailable(uid), let current = customer(uid),
              let destination = method.destination(for: current),
              method.destination(for: original) == destination else {
            changedNotice(for: uid)
            return
        }
        let address = method == .email ? current.email : current.prettyPhone
        let screen = activeDossierCustomer?.id
        let revision = generation
        PPAlertHelper.showConfirmation(
            in: nil, title: method.title,
            subtitle: "\(current.displayTitle)\n\u{2066}\(address)\u{2069}",
            confirmButton: method.title, cancelButton: Language.get("Cancel", alter: nil), icon: method.image,
            confirmBlock: { [weak self] _, confirmed in
                guard confirmed, let self, self.activeDossierCustomer?.id == screen else { return }
                guard self.generation == revision, self.actionsAvailable(uid),
                      let latest = self.customer(uid), current.name == latest.name,
                      method.destination(for: latest) == destination else {
                    self.changedNotice(for: uid)
                    return
                }
                UIApplication.shared.open(destination, options: [:]) { [weak self] opened in
                    if !opened {
                        self?.notify(uid, Language.get("CustomerProfile_OpenFailed", alter: nil), error: true)
                    }
                }
            },
            cancelBlock: nil
        )
    }

    fileprivate func copyID(_ uid: String) {
        guard actionsAvailable(uid), let current = customer(uid) else { return }
        copyLocally(current.id)
        notify(uid, Language.get("UID_Copied", alter: nil))
    }

    fileprivate func copyDiagnostics(_ original: PPCustomerAccountModel) {
        let uid = original.id
        guard actionsAvailable(uid), activeDossierCustomer?.id == uid, customer(uid) != nil else { return }
        let revision = generation
        PPAlertHelper.showConfirmation(
            in: nil, title: Language.get("Copy_Diagnostics", alter: nil),
            subtitle: String(format: Language.get("CustomerProfile_CopyWarning", alter: nil), original.displayTitle),
            confirmButton: Language.get("Copy", alter: nil), cancelButton: Language.get("Cancel", alter: nil),
            icon: UIImage(systemName: "doc.on.doc"),
            confirmBlock: { [weak self] _, confirmed in
                guard confirmed, let self, self.activeDossierCustomer?.id == uid else { return }
                guard self.generation == revision, self.actionsAvailable(uid),
                      let current = self.customer(uid), current.name == original.name,
                      current.email == original.email, current.phone == original.phone else {
                    self.changedNotice(for: uid)
                    return
                }
                // Retain the existing six-field support format. Never copy all of UsersCol.
                let report = "UID: \(uid)\nName: \(current.name)\nEmail: \(current.email)\nPhone: \(current.phone)\nStatus: \(current.status.rawValue)\nVerified: \(current.isVerified)"
                self.copyLocally(report)
                self.notify(uid, Language.get("Diagnostics_Copied", alter: nil))
            },
            cancelBlock: nil
        )
    }

    private func copyLocally(_ text: String) {
        UIPasteboard.general.setItems([["public.utf8-plain-text": text]], options: [
            .localOnly: true, .expirationDate: Date().addingTimeInterval(120)
        ])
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

// MARK: - Customer directory

struct AdminUsersListView: View {
    let onDismiss: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var viewModel = AdminCustomerAccountsViewModel()
    @State private var ambiguousIDs = Set<String>()
    @FocusState private var searching: Bool
    @AccessibilityFocusState private var focusedID: String?
    @State private var returnID: String?

    init(onDismiss: (() -> Void)? = nil) {
        self.onDismiss = onDismiss
    }

    private var directoryTitle: String { Language.get("MissionControl_Customers_Title", alter: nil) }
    private var query: String { viewModel.searchText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var unavailable: Bool {
        !viewModel.serverCurrent && !viewModel.isLoading && !viewModel.isRefreshing && viewModel.errorMessage == nil
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            GeometryReader { space in directory(in: space.size) }
        }
        .background(AdminSurface.background.ignoresSafeArea())
        .overlay(alignment: .bottom) {
            if let toast = viewModel.toastMessage {
                Label(toast, systemImage: "checkmark.circle.fill")
                    .font(AdminType.calloutBold)
                    .foregroundStyle(AdminSurface.surface)
                    .padding(.horizontal, AdminSpacing.base)
                    .padding(.vertical, AdminSpacing.sm)
                    .background(AdminSurface.primaryText, in: RoundedRectangle(cornerRadius: AdminRadius.card))
                    .padding()
                    .allowsHitTesting(false)
                    .transition(reduceMotion ? AnyTransition.identity : .opacity)
            }
        }
        .onChange(of: viewModel.toastMessage) { _, text in
            if let text { UIAccessibility.post(notification: .announcement, argument: text) }
        }
        .onReceive(viewModel.$allCustomers) { customers in
            // Keep exceptional IDs distinguishable when a search hides their namesakes.
            var seen = Set<String>()
            var collisions = Set<String>()
            for customer in customers {
                let key = customer.shortUID
                if !seen.insert(key).inserted { collisions.insert(key) }
            }
            ambiguousIDs = collisions
        }
        .fullScreenCover(item: $viewModel.activeDossierCustomer, onDismiss: {
            if let id = returnID, viewModel.filteredCustomers.contains(where: { $0.id == id }) {
                focusedID = id
            }
            returnID = nil
        }) { selection in
            AdminCustomerDossierView(customerID: selection.id, viewModel: viewModel) {
                viewModel.activeDossierCustomer = nil
            }
        }
        .fullScreenCover(isPresented: $viewModel.isAddCustomerSheetPresented) {
            AdminAddCustomerSheet(viewModel: viewModel, isPushMode: false) {
                viewModel.isAddCustomerSheetPresented = false
            }
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
    }

    private func directory(in size: CGSize) -> some View {
        let pinControls = size.height > 360 && verticalSize != .compact && !typeSize.isAccessibilitySize
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: pinControls ? [.sectionHeaders] : []) {
                    Color.clear.frame(height: 1).id("customer-directory-top")
                    Section {
                        results(narrow: size.width < 380 || typeSize >= .xxLarge)
                    } header: {
                        controls
                    }
                }
                .padding(.bottom, AdminSpacing.lg)
            }
            .background(AdminSurface.surface)
            .scrollDismissesKeyboard(.interactively)
            .refreshable { viewModel.startListening() }
            // Jump only for intentional scope changes, never for a live snapshot.
            .onChange(of: viewModel.activeTab) { _, _ in proxy.scrollTo("customer-directory-top", anchor: .top) }
            .onChange(of: viewModel.activeSort) { _, _ in proxy.scrollTo("customer-directory-top", anchor: .top) }
            .onChange(of: viewModel.searchText) { _, _ in
                viewModel.applyFilter()
                proxy.scrollTo("customer-directory-top", anchor: .top)
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 0) {
            if typeSize.isAccessibilitySize {
                heading
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, AdminSpacing.sm)
            }
            searchAndSort
            filters
            if unavailable && !viewModel.allCustomers.isEmpty {
                Label(Language.get("CustomerProfile_Offline", alter: nil), systemImage: "wifi.slash")
                    .font(AdminType.callout)
                    .foregroundStyle(AdminSurface.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, AdminSpacing.sm)
            }
        }
        .padding(.horizontal, AdminSpacing.screenMargin)
        .frame(maxWidth: 800)
        .frame(maxWidth: .infinity)
        .background(AdminSurface.background)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var heading: some View {
        Text(directoryTitle)
            .font(AdminType.title3)
            .foregroundStyle(AdminSurface.primaryText)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private var header: some View {
        HStack(spacing: AdminSpacing.sm) {
            AdminSquircleBackButton {
                if let onDismiss { onDismiss() } else { dismiss() }
            }
            if !typeSize.isAccessibilitySize { heading.padding(.leading, AdminSpacing.xs) }
            Spacer(minLength: 0)
            AdminSquircleActionButton(
                systemImage: "arrow.clockwise",
                isLoading: viewModel.isLoading || viewModel.isRefreshing,
                accessibilityLabel: Language.get(
                    viewModel.isLoading || viewModel.isRefreshing ? "MissionControl_Customers_Signal_Loading" : "Refresh",
                    alter: nil
                )
            ) {
                viewModel.startListening()
            }
            AdminPrimaryPillButton(title: Language.get("Add", alter: nil), systemImage: "plus") {
                searching = false
                viewModel.isAddCustomerSheetPresented = true
            }
        }
        .padding(.horizontal, AdminSpacing.screenMargin)
        .padding(.top, AdminSpacing.sm)
        .padding(.bottom, AdminSpacing.md)
        .frame(maxWidth: 800)
    }

    private var searchAndSort: some View {
        HStack(spacing: AdminSpacing.sm) {
            HStack(spacing: AdminSpacing.sm) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(AdminSurface.secondaryText)
                    .accessibilityHidden(true)
                TextField(
                    Language.get("CustomerDirectory_Search", alter: nil),
                    text: $viewModel.searchText,
                    prompt: Text(Language.get("CustomerDirectory_Search", alter: nil))
                        .foregroundColor(AdminSurface.secondaryText)
                )
                .font(AdminType.callout)
                .foregroundStyle(AdminSurface.primaryText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { searching = false }
                .focused($searching)
                .accessibilityLabel(Language.get("MissionControl_Customers_Search_Placeholder", alter: nil))
                if !viewModel.searchText.isEmpty {
                    Button {
                        viewModel.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(AdminSurface.secondaryText)
                    .accessibilityLabel(Language.get("CustomerDirectory_ClearQuery", alter: nil))
                }
            }
            .padding(.leading, AdminSpacing.md)
            .padding(.trailing, viewModel.searchText.isEmpty ? AdminSpacing.md : 0)
            .frame(minHeight: 44)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: AdminRadius.button))
            .overlay {
                RoundedRectangle(cornerRadius: AdminRadius.button)
                    .strokeBorder(searching ? AdminSurface.primary : AdminSurface.hairline, lineWidth: 1)
                    .allowsHitTesting(false)
            }

            Menu {
                ForEach(CustomerSortOption.allCases) { option in
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        viewModel.activeSort = option
                        viewModel.applyFilter()
                    } label: {
                        if viewModel.activeSort == option {
                            Label(option.title, systemImage: "checkmark")
                        } else {
                            Text(option.title)
                        }
                    }
                }
            } label: {
                let custom = viewModel.activeSort != .recent
                Image(systemName: custom ? "arrow.up.arrow.down.circle.fill" : "arrow.up.arrow.down")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(custom ? Color(uiColor: .ppAccentText) : AdminSurface.primaryText)
                    .frame(width: 44, height: 44)
                    .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: AdminRadius.button))
                    .overlay { RoundedRectangle(cornerRadius: AdminRadius.button).strokeBorder(AdminSurface.hairline) }
            }
            .accessibilityLabel(Language.get("Sort", alter: nil))
            .accessibilityValue(viewModel.activeSort.title)
        }
        .padding(.bottom, AdminSpacing.xs)
    }

    private func select(_ tab: CustomerFilterTab) {
        searching = false
        guard viewModel.activeTab != tab else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        viewModel.activeTab = tab
        viewModel.applyFilter()
    }

    private var filters: some View {
        CustomerDirectoryFilters(
            selection: viewModel.activeTab,
            counts: [.all: viewModel.totalCount, .active: viewModel.activeCount,
                     .verified: viewModel.verifiedCount, .needsAttention: viewModel.attentionCount,
                     .blocked: viewModel.blockedCount],
            loading: viewModel.isLoading || viewModel.errorMessage != nil,
            select: select
        )
    }

    @ViewBuilder private func results(narrow: Bool) -> some View {
        if viewModel.isLoading {
            ForEach(0..<6, id: \.self) { _ in CustomerSkeletonCard() }
        } else if let error = viewModel.errorMessage {
            CustomerLoadFailure(message: error, retry: viewModel.startListening)
                .padding(.horizontal, AdminSpacing.screenMargin)
        } else if unavailable && viewModel.allCustomers.isEmpty {
            CustomerLoadFailure(message: Language.get("CustomerProfile_Offline", alter: nil), retry: viewModel.startListening)
                .padding(.horizontal, AdminSpacing.screenMargin)
        } else {
            if viewModel.filteredCustomers.isEmpty {
                CustomerEmptyStateView(filtered: !query.isEmpty || viewModel.activeTab != .all) {
                    searching = false
                    viewModel.searchText = ""
                    viewModel.activeTab = .all
                    viewModel.applyFilter()
                }
            } else {
                ForEach(viewModel.filteredCustomers) { customer in
                    CustomerAccountCardView(
                        customer: customer,
                        narrow: narrow,
                        isCurrent: viewModel.actionsAvailable(customer.id),
                        canManage: viewModel.canEdit(customer, .account),
                        showFullID: ambiguousIDs.contains(customer.shortUID) ||
                            (!query.isEmpty && customer.id.localizedCaseInsensitiveContains(query)
                             && !customer.shortUID.localizedCaseInsensitiveContains(query)),
                        focusedID: $focusedID,
                        onTap: {
                            searching = false
                            returnID = customer.id
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            viewModel.activeDossierCustomer = .init(id: customer.id)
                        },
                        onCopyUID: { viewModel.copyID(customer.id) },
                        onContact: { viewModel.contact($0, for: customer) },
                        onToggleVerify: {
                            viewModel.request(.verification(!customer.isVerified), for: customer)
                        },
                        onToggleBlock: {
                            let status: CustomerAccountStatus = customer.status == .blocked ? .active : .blocked
                            viewModel.request(.status(status), for: customer)
                        }
                    )
                    .frame(maxWidth: 800)
                }
            }
        }
    }
}

// One control per cohort. Collapse to a menu and a direct review shortcut only
// when the localized labels or the real counts no longer fit side by side.
private struct CustomerDirectoryFilters: View {
    let selection: CustomerFilterTab
    let counts: [CustomerFilterTab: Int]
    let loading: Bool
    let select: (CustomerFilterTab) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var typeSize
    @Namespace private var marker

    private func title(_ tab: CustomerFilterTab) -> String {
        tab == .needsAttention ? Language.get("CustomerDirectory_Review", alter: nil) : tab.title
    }

    private func count(_ tab: CustomerFilterTab) -> String {
        if loading { return "–" }
        let locale = Locale(identifier: Language.isRTL() ? "ar_QA" : "en_QA")
        return counts[tab, default: 0].formatted(.number.locale(locale))
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            if !typeSize.isAccessibilitySize {
                HStack(spacing: 0) {
                    ForEach(CustomerFilterTab.allCases) { tab in
                        Button { select(tab) } label: {
                            VStack(spacing: 0) {
                                countLabel(tab)
                                Text(title(tab)).font(AdminType.footnoteBold)
                            }
                            .fixedSize()
                            .padding(.horizontal, 4)
                            .frame(minWidth: 44, maxWidth: .infinity, minHeight: 54)
                            .padding(.bottom, 5)
                            .contentShape(Rectangle())
                            .overlay(alignment: .bottom) {
                                if selection == tab {
                                    Capsule().fill(Color(uiColor: .ppAccentText))
                                        .frame(width: 36, height: 3)
                                        .matchedGeometryEffect(id: "cohort", in: marker)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(selection == tab ? Color(uiColor: .ppAccentText) : AdminSurface.secondaryText)
                        .accessibilityLabel(tab.title)
                        .accessibilityValue(count(tab))
                        .accessibilityAddTraits(selection == tab ? .isSelected : [])
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: selection)
            }
            compactFilters
        }
    }

    private func countLabel(_ tab: CustomerFilterTab) -> some View {
        HStack(spacing: 4) {
            if tab == .needsAttention && !loading && counts[tab, default: 0] > 0 {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(contrast == .increased ? AdminSurface.primaryText : AdminSurface.amber)
                    .colorMultiply(scheme == .light && contrast != .increased ? Color(white: 0.66) : .white)
                    .accessibilityHidden(true)
            }
            Text(count(tab))
                .font(AdminType.title3.monospacedDigit())
                .foregroundStyle(selection == tab ? Color(uiColor: .ppAccentText) : AdminSurface.primaryText)
        }
    }

    private var compactFilters: some View {
        let shortcut: CustomerFilterTab = selection == .needsAttention ? .all : .needsAttention
        let layout = typeSize >= .accessibility3
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: AdminSpacing.sm))
        return layout {
            Menu {
                ForEach(CustomerFilterTab.allCases) { tab in
                    Button { select(tab) } label: {
                        Label("\(tab.title) · \(count(tab))", systemImage: selection == tab ? "checkmark" : tab.icon)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Text("\(title(selection)) · \(count(selection))")
                    Image(systemName: "chevron.down").font(.caption)
                }
                .foregroundStyle(Color(uiColor: .ppAccentText))
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            Button { select(shortcut) } label: {
                HStack(spacing: 5) {
                    Text(title(shortcut))
                    countLabel(shortcut)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(AdminSurface.primaryText)
        }
        .font(AdminType.subheadlineBold)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 4)
    }
}

// MARK: - Customer identity and actions

private struct CustomerAccountCardView: View {
    let customer: PPCustomerAccountModel
    let narrow: Bool
    let isCurrent: Bool
    let canManage: Bool
    let showFullID: Bool
    let focusedID: AccessibilityFocusState<String?>.Binding
    let onTap: () -> Void
    let onCopyUID: () -> Void
    let onContact: (CustomerContact) -> Void
    let onToggleVerify: () -> Void
    let onToggleBlock: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    private var portraitSize: CGFloat { 50 }
    private var textInset: CGFloat { portraitSize + AdminSpacing.md }
    private var newCustomer: Bool {
        customer.isGeneratedPlaceholderName ||
            customer.name == Language.get("MissionControl_Customers_Unknown_Identity", alter: nil)
    }
    private var showsNumberFirst: Bool { newCustomer && customer.dialNumber != nil }
    private var showsEmailFirst: Bool { newCustomer && !showsNumberFirst && customer.contactEmail != nil }
    private var identifier: String { showFullID ? customer.id : customer.shortUID }
    private var secondaryInk: Color {
        contrast == .increased ? AdminSurface.primaryText : AdminSurface.primaryText.opacity(0.77)
    }

    // Local isolation keeps '+' and the UID ends in reading order without
    // changing the layout direction of the customer row or the copied value.
    private func isolated(_ text: String) -> String { "\u{2066}\(text)\u{2069}" }

    private var headline: String {
        if showsNumberFirst { return isolated(customer.prettyPhone) }
        if showsEmailFirst { return isolated(customer.email) }
        if newCustomer { return isolated(identifier) }
        return customer.displayTitle
    }

    private var spokenIdentity: String {
        var parts = [newCustomer ? Language.get("MissionControl_Customers_NewClient", alter: nil) : customer.displayTitle]
        if !customer.phone.isEmpty { parts.append(isolated(customer.prettyPhone)) }
        if !customer.email.isEmpty { parts.append(isolated(customer.email)) }
        parts.append(isolated(identifier))
        return parts.joined(separator: ", ")
    }

    private var spokenStatus: String {
        var parts = [customer.status.title]
        if customer.isVerified { parts.append(Language.get("MissionControl_Customers_Verified", alter: nil)) }
        if customer.hasPresence {
            parts.append(Language.get(customer.isOnline ? "CustomerProfile_Online" : "CustomerProfile_OfflinePresence", alter: nil))
        }
        if customer.hasRestrictions { parts.append(restrictionsText) }
        return parts.joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Navigation, copying and contacting have separate hit targets.
            Button(action: onTap) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: AdminSpacing.md) {
                        avatar
                        identity
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if !narrow {
                            status
                                .frame(maxWidth: 108, alignment: .trailing)
                                .padding(.top, 2)
                        }
                    }
                    if narrow {
                        status
                            .padding(.leading, typeSize.isAccessibilitySize ? 0 : textInset)
                            .padding(.top, 4)
                    }
                    if customer.hasRestrictions {
                        Label(restrictionsText, systemImage: "exclamationmark.triangle")
                            .font(AdminType.footnoteBold)
                            .foregroundStyle(AdminSurface.primaryText)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(AdminSurface.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                            .padding(.top, 6)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: spokenIdentity))
            .accessibilityValue(Text(verbatim: spokenStatus))
            .accessibilityHint(Language.get("View_Dossier", alter: nil))
            .accessibilityFocused(focusedID, equals: customer.id)

            actionLine
        }
        .padding(.top, 9)
        .padding(.bottom, 5)
        .overlay(alignment: .bottom) {
            Divider().padding(.leading, typeSize.isAccessibilitySize ? 0 : textInset)
        }
        .padding(.horizontal, AdminSpacing.screenMargin)
        .contextMenu { contextMenuItems }
    }

    private var avatar: some View {
        AdminRemoteImage(
            urlString: customer.photoURL, contentMode: .fill,
            targetSize: CGSize(width: portraitSize, height: portraitSize),
            loading: { fallback }
        ) { fallback }
        .id(customer.photoURL)
        .frame(width: portraitSize, height: portraitSize)
        .clipShape(Circle())
        .overlay(alignment: .bottomTrailing) {
            if customer.hasPresence {
                Circle()
                    .fill(customer.isOnline ? AdminSurface.emerald : Color(uiColor: .systemGray3))
                    .frame(width: 10, height: 10)
                    .overlay(Circle().stroke(AdminSurface.surface, lineWidth: 2))
            }
        }
        .accessibilityHidden(true)
    }

    private var fallback: some View {
        Image("UserAvatarBerry").resizable().scaledToFill()
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(verbatim: headline)
                    .font(AdminType.title3.monospacedDigit())
                    .foregroundStyle(AdminSurface.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if customer.isVerified {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.subheadline)
                        .foregroundStyle(contrast == .increased ? AdminSurface.primaryText : Color(uiColor: .ppInfo))
                        .colorMultiply(scheme == .light && contrast != .increased ? Color(white: 0.85) : .white)
                }
            }
            if newCustomer || !customer.phone.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    if let flag = customer.countryFlag { Text(verbatim: flag).font(.caption) }
                    Text(verbatim: newCustomer
                         ? Language.get("MissionControl_Customers_NewClient", alter: nil)
                         : isolated(customer.prettyPhone))
                        .font(AdminType.calloutBold.monospacedDigit())
                        .foregroundStyle(newCustomer ? secondaryInk : AdminSurface.primaryText)
                }
            }
            if newCustomer && !customer.phone.isEmpty && !showsNumberFirst {
                Text(verbatim: isolated(customer.prettyPhone))
                    .font(AdminType.callout)
                    .foregroundStyle(secondaryInk)
            }
            if !customer.email.isEmpty && !showsEmailFirst {
                Text(verbatim: isolated(customer.email))
                    .font(AdminType.subheadline)
                    .foregroundStyle(secondaryInk)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    .truncationMode(.middle)
            }
        }
    }

    private var status: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: customer.status == .active ? "checkmark.circle" : customer.status.icon)
                .foregroundStyle(contrast == .increased ? AdminSurface.primaryText : customer.status.color)
                .colorMultiply(scheme == .light && contrast != .increased ? Color(white: 0.68) : .white)
            Text(customer.status.title)
                .foregroundStyle(AdminSurface.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Image(systemName: "chevron.forward")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(secondaryInk)
        }
        .font(AdminType.footnoteBold)
    }

    private var actionLine: some View {
        let stack = typeSize.isAccessibilitySize || showFullID
        let layout = stack
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            Button(action: onCopyUID) {
                HStack(spacing: 6) {
                    Image(systemName: "doc.on.doc")
                        .font(.caption)
                    Text(verbatim: isolated(identifier))
                        .font(.system(.caption, design: .monospaced).weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(secondaryInk)
                .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!isCurrent)
            .accessibilityLabel(Language.get("Copy_UID", alter: nil))
            .accessibilityValue(Text(verbatim: isolated(identifier)))

            if customer.dialNumber != nil && isCurrent {
                HStack(spacing: 4) {
                    Spacer(minLength: 0)
                    channel(.call)
                    channel(.whatsApp)
                }
            }
        }
        .padding(.leading, stack || narrow ? 0 : textInset)
    }

    private func channel(_ method: CustomerContact) -> some View {
        let call = method == .call
        let ink = call ? Color(uiColor: .ppAccentText) : AdminSurface.emerald
        let label = [method.title, newCustomer ? "" : customer.displayTitle, isolated(customer.prettyPhone)]
            .filter { !$0.isEmpty }.joined(separator: ", ")
        return Button { onContact(method) } label: {
            Image(uiImage: method.image ?? UIImage())
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: call ? 17 : 20, height: call ? 17 : 20)
                .foregroundStyle(contrast == .increased ? AdminSurface.primaryText : ink)
                .colorMultiply(!call && scheme == .light && contrast != .increased ? Color(white: 0.60) : .white)
                .frame(width: 38, height: 38)
                .background((call ? AdminSurface.primary : AdminSurface.emerald).opacity(0.11), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: label))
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

        if customer.dialNumber != nil && isCurrent {
            Button { onContact(.call) } label: {
                Label(Language.get("Call", alter: "اتصال هاتفي"), systemImage: "phone.fill")
            }
            Button { onContact(.whatsApp) } label: {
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
        .disabled(!isCurrent)

        Button(action: onToggleVerify) {
            Label(
                customer.isVerified ? Language.get("Unverify", alter: "إلغاء التوثيق") : Language.get("Verify", alter: "توثيق الحساب"),
                systemImage: customer.isVerified ? "shield.slash" : "shield.checkmark"
            )
        }
        .disabled(!canManage)

        Button(action: onToggleBlock) {
            Label(
                customer.status == .blocked ? Language.get("Unblock", alter: "رفع الحظر") : Language.get("Block", alter: "حظر الحساب"),
                systemImage: customer.status == .blocked ? "lock.open" : "nosign"
            )
        }
        .disabled(!canManage)
    }

}

// MARK: - Customer profile

typealias AdminCustomerDossierSheet = AdminCustomerDossierView

private struct CustomerLoadFailure: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "person.crop.circle.badge.exclamationmark")
                .font(.largeTitle)
                .foregroundStyle(AdminSurface.secondaryText)
                .accessibilityHidden(true)
            Text(message)
                .font(AdminType.body)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: retry) {
                Label(Language.get("Retry", alter: nil), systemImage: "arrow.clockwise")
                    .font(AdminType.headline)
                    .frame(minHeight: AdminTouchTarget.minimum)
                    .padding(.horizontal, AdminSpacing.cardPadding)
            }
            .buttonStyle(.bordered)
            .tint(AdminSurface.primary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }
}

struct AdminCustomerDossierView: View {
    let customerID: String
    @ObservedObject var viewModel: AdminCustomerAccountsViewModel
    let onDismiss: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private var profileTitle: some View {
        Text(Language.get("CustomerProfile_Title", alter: nil))
            .font(AdminType.title3)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                AdminSquircleBackButton(action: onDismiss)
                if typeSize.isAccessibilitySize {
                    Spacer()
                } else {
                    profileTitle.multilineTextAlignment(.center).frame(maxWidth: .infinity)
                }

                AdminSquircleActionButton(
                    systemImage: "arrow.clockwise",
                    isLoading: viewModel.isRefreshing || viewModel.isLoading,
                    accessibilityLabel: Language.get("Refresh", alter: nil),
                    action: viewModel.startListening
                )
                .disabled(viewModel.isRefreshing || viewModel.isLoading || viewModel.isSaving(customerID))
            }
            .frame(maxWidth: 620)
            .padding(.horizontal, AdminSpacing.screenMargin)
            .padding(.vertical, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if typeSize.isAccessibilitySize { profileTitle }
                    if viewModel.isLoading {
                        ProgressView(Language.get("CustomerProfile_Loading", alter: nil))
                            .frame(maxWidth: .infinity)
                            .padding(.top, 56)
                    } else if let error = viewModel.errorMessage {
                        CustomerLoadFailure(message: error, retry: viewModel.startListening)
                    } else if let customer = viewModel.customer(customerID) {
                        if !viewModel.serverCurrent {
                            Label(Language.get(viewModel.isRefreshing ? "CustomerProfile_Loading" : "CustomerProfile_Offline", alter: nil),
                                  systemImage: viewModel.isRefreshing ? "arrow.clockwise" : "wifi.slash")
                                .font(AdminType.callout)
                                .foregroundStyle(AdminSurface.secondaryText)
                        }
                        CustomerIdentityView(customer: customer, viewModel: viewModel)
                        CustomerAccessView(customer: customer, viewModel: viewModel)
                        CustomerToolsView(customer: customer, viewModel: viewModel)
                    } else {
                        CustomerLoadFailure(message: Language.get("CustomerProfile_Unavailable", alter: nil),
                                            retry: viewModel.startListening)
                    }
                }
                .frame(maxWidth: 620, alignment: .leading)
                .padding(.horizontal, AdminSpacing.screenMargin)
                .padding(.top, 14)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if viewModel.customer(customerID) != nil {
                    operationFeedback
                }
            }
        }
        .foregroundStyle(AdminSurface.primaryText)
        .background(AdminSurface.background.ignoresSafeArea())
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .environment(\.locale, Locale(identifier: Language.isRTL() ? "ar_QA" : "en_QA"))
    }

    @ViewBuilder private var operationFeedback: some View {
        if viewModel.isSaving(customerID) {
            HStack(spacing: 10) {
                ProgressView().tint(AdminSurface.primary)
                Text(Language.get("CustomerProfile_Saving", alter: nil))
                    .font(AdminType.headline)
            }
            .accessibilityElement(children: .combine)
            .padding(16)
            .frame(maxWidth: .infinity)
            .background(AdminSurface.surface)
        } else if let notice = viewModel.notices[customerID] {
            HStack(spacing: 12) {
                Image(systemName: notice.isError ? "exclamationmark.circle" : "checkmark.circle.fill")
                    .foregroundStyle(notice.isError ? AdminSurface.danger : AdminSurface.emerald)
                    .accessibilityHidden(true)
                let message = Text(notice.text)
                    .font(AdminType.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ViewThatFits(in: .vertical) {
                    message
                    ScrollView { message }.frame(height: 140)
                }
                .frame(maxHeight: 140)
                if notice.needsRefresh {
                    AdminSquircleActionButton(systemImage: "arrow.clockwise",
                                               accessibilityLabel: Language.get("Refresh", alter: nil),
                                               action: viewModel.startListening)
                }
            }
            .padding(.horizontal, AdminSpacing.screenMargin)
            .padding(.vertical, 12)
            .background(AdminSurface.surface)
        }
    }
}

private struct CustomerIdentityView: View {
    let customer: PPCustomerAccountModel
    @ObservedObject var viewModel: AdminCustomerAccountsViewModel
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.locale) private var locale

    private var contacts: [CustomerContact] {
        CustomerContact.allCases.filter { $0.destination(for: customer) != nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 16))
            layout {
                avatar
                VStack(alignment: .leading, spacing: 3) {
                    Text(customer.displayTitle)
                        .font(AdminType.title)
                        .accessibilityAddTraits(.isHeader)
                    if customer.hasPresence { presence }
                    if customer.dialNumber != nil {
                        Text(verbatim: "\u{2066}\(customer.prettyPhone)\u{2069}")
                            .font(AdminType.bodyBold)
                            .monospacedDigit()
                    }
                    if let address = customer.contactEmail {
                        let displayAddress = address.replacingOccurrences(of: "@", with: "@\u{200B}")
                        Text(verbatim: "\u{2066}\(displayAddress)\u{2069}")
                            .font(AdminType.callout)
                            .accessibilityLabel(address)
                    }
                    if let joined = customer.createdAt {
                        Text(String(format: Language.get("CustomerProfile_Joined", alter: nil),
                                    joined.formatted(.dateTime.day().month(.abbreviated).year().locale(locale))))
                            .font(AdminType.subheadline)
                            .foregroundStyle(AdminSurface.secondaryText)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, 6)

            if contacts.isEmpty {
                Label(Language.get("CustomerProfile_NoContact", alter: nil), systemImage: "phone.down")
                    .font(AdminType.callout)
                    .foregroundStyle(AdminSurface.secondaryText)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        ForEach(contacts) { contact in
                            contactButton(contact, compact: true)
                        }
                    }
                    VStack(spacing: 8) {
                        ForEach(contacts) { contact in
                            contactButton(contact, compact: false)
                        }
                    }
                }
                .disabled(!viewModel.actionsAvailable(customer.id))
            }

            Button { viewModel.copyID(customer.id) } label: {
                HStack(spacing: 10) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) {
                            idLabel
                            idValue
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        VStack(alignment: .leading, spacing: 4) {
                            idLabel
                            idValue
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "doc.on.doc")
                        .font(.body.weight(.medium))
                        .foregroundStyle(Color(uiColor: .ppAccentText))
                }
                .frame(minHeight: AdminTouchTarget.minimum)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Language.get("Copy_UID", alter: nil))
            .accessibilityValue(customer.id)
            .disabled(!viewModel.actionsAvailable(customer.id))
        }
    }

    private var avatar: some View {
        AdminRemoteImage(
            urlString: customer.photoURL, contentMode: .fill, targetSize: CGSize(width: 78, height: 78),
            loading: { monogram }
        ) { monogram }
        .frame(width: 78, height: 78)
        .clipShape(RoundedRectangle(cornerRadius: AdminRadius.hero, style: .continuous))
        .accessibilityHidden(true)
    }

    private var monogram: some View {
        LinearGradient(colors: customer.gradientColors, startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay {
                Text(customer.initials)
                    .font(AdminType.title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(6)
                    .foregroundStyle(.white)
            }
    }

    private var presence: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(customer.isOnline ? AdminSurface.emerald : AdminSurface.secondaryText)
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
            if customer.isOnline {
                Text(Language.get("CustomerProfile_Online", alter: nil))
            } else if let seen = customer.lastSeen {
                Text(String(format: Language.get("CustomerProfile_LastSeen", alter: nil),
                            seen.formatted(.dateTime.day().month(.abbreviated).year().hour().minute().locale(locale))))
            } else {
                Text(Language.get("CustomerProfile_OfflinePresence", alter: nil))
            }
        }
        .font(AdminType.subheadline)
        .foregroundStyle(AdminSurface.secondaryText)
    }

    private var idLabel: some View {
        Text(Language.get("CustomerProfile_ID", alter: nil))
            .font(AdminType.subheadlineBold)
            .foregroundStyle(AdminSurface.secondaryText)
    }

    private var idValue: some View {
        Text(verbatim: "\u{2066}\(customer.id)\u{2069}")
            .font(.system(.footnote, design: .monospaced))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func contactButton(_ method: CustomerContact, compact: Bool) -> some View {
        Button {
            viewModel.contact(method, for: customer)
        } label: {
            HStack(spacing: 7) {
                if let image = method.image {
                    Image(uiImage: image)
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 18, height: 18)
                        .accessibilityHidden(true)
                }
                Text(method == .email ? Language.get("CustomerProfile_Mail", alter: nil) : method.title)
                    .font(AdminType.headline)
            }
            .fixedSize(horizontal: compact, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: AdminTouchTarget.comfortable)
            .foregroundStyle(Color(uiColor: .ppAccentText))
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: AdminRadius.button, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(method.title)
    }
}

private struct CustomerSettingLabel: View {
    let icon: String
    let title: String
    var detail: String? = nil
    var highlighted = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(highlighted ? Color(uiColor: .ppAccentText) : AdminSurface.secondaryText)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(AdminType.headline)
                    .foregroundStyle(AdminSurface.primaryText)
                if let detail {
                    Text(detail)
                        .font(AdminType.subheadline)
                        .foregroundStyle(highlighted ? Color(uiColor: .ppAccentText) : AdminSurface.secondaryText)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .combine)
    }
}

private struct CustomerAccessView: View {
    let customer: PPCustomerAccountModel
    @ObservedObject var viewModel: AdminCustomerAccountsViewModel
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var restrictionsExpanded = false
    @State private var featuresExpanded = false
    @State private var switchRevisions: [CustomerFeature: Int] = [:]

    private var restrictionSummary: String {
        var descriptions = CustomerRestriction.allCases
            .filter { customer.restricted($0) }
            .map(\.activeDescription)
        if customer.activeRestrictionsCount > descriptions.count {
            descriptions.append(Language.get("CustomerProfile_AdditionalRestrictions", alter: nil))
        }
        return descriptions.isEmpty
            ? Language.get("CustomerProfile_NoRestrictions", alter: nil)
            : descriptions.joined(separator: "\n")
    }

    private var featureSummary: String {
        String(format: Language.get("CustomerProfile_FeatureCount", alter: nil),
               customer.activeFeaturesCount.formatted(.number.locale(locale)),
               CustomerFeature.allCases.count.formatted(.number.locale(locale)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 0) {
                statusRow
                if !customer.supportsAccountEdits {
                    Text(Language.get("CustomerProfile_ReviewWarning", alter: nil))
                        .font(AdminType.callout)
                        .foregroundStyle(AdminSurface.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 14)
                }
                Divider()
                verificationRow
            }
            .padding(.horizontal, AdminSpacing.cardPadding)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: AdminRadius.large, style: .continuous))

            Text(Language.get("CustomerProfile_Access", alter: nil))
                .font(AdminType.title3)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 22)
                .padding(.bottom, 10)

            VStack(spacing: 0) {
                disclosure(icon: customer.hasRestrictions ? "lock.fill" : "lock.open",
                           title: Language.get("CustomerProfile_Restrictions", alter: nil),
                           summary: restrictionSummary, highlighted: customer.hasRestrictions,
                           expanded: $restrictionsExpanded)
                if restrictionsExpanded {
                    restrictionRows
                }
                Divider()
                disclosure(icon: "slider.horizontal.3",
                           title: Language.get("CustomerProfile_Features", alter: nil),
                           summary: featureSummary, expanded: $featuresExpanded)
                if featuresExpanded {
                    featureRows
                }
            }
            .padding(.horizontal, AdminSpacing.cardPadding)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: AdminRadius.large, style: .continuous))
        }
    }

    private func canManage(_ permission: CustomerPermission) -> Bool {
        customer.supportsAccountEdits && viewModel.permits(permission)
    }

    private var valueLayout: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
    }

    @ViewBuilder private var statusRow: some View {
        if canManage(.account) {
            Menu {
                ForEach(CustomerAccountStatus.manageable) { status in
                    Button(role: status == .blocked || status == .disabled ? .destructive : nil) {
                        viewModel.request(.status(status), for: customer)
                    } label: {
                        Label(status.title, systemImage: customer.status == status ? "checkmark" : status.icon)
                    }
                    .disabled(customer.status == status)
                }
            } label: {
                statusLabel
            }
            .menuOrder(.fixed)
            .buttonStyle(.plain)
            .accessibilityLabel(Language.get("CustomerProfile_Status", alter: nil))
            .accessibilityValue(customer.status.title)
            .disabled(!viewModel.canEdit(customer, .account))
        } else {
            statusLabel.accessibilityElement(children: .combine)
        }
    }

    private var statusLabel: some View {
        valueLayout {
            CustomerSettingLabel(icon: "person.crop.circle", title: Language.get("CustomerProfile_Status", alter: nil))
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                Image(systemName: customer.status == .active ? "checkmark.circle.fill" : customer.status.icon)
                    .foregroundStyle(customer.status.color)
                    .accessibilityHidden(true)
                Text(customer.status.title)
                    .font(AdminType.headline)
                    .foregroundStyle(AdminSurface.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if canManage(.account) {
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(AdminSurface.secondaryText)
                        .accessibilityHidden(true)
                }
            }
            .layoutPriority(1)
        }
        .frame(minHeight: AdminTouchTarget.minimum)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private var verificationRow: some View {
        let verified = customer.isVerified
        let value = Language.get(verified ? "CustomerProfile_Verified" : "CustomerProfile_Unverified", alter: nil)
        return valueLayout {
            CustomerSettingLabel(icon: verified ? "checkmark.shield.fill" : "shield",
                                 title: Language.get("CustomerProfile_Verification", alter: nil),
                                 detail: value, highlighted: verified)
                .frame(maxWidth: .infinity, alignment: .leading)
            if canManage(.account) {
                Button {
                    viewModel.request(.verification(!verified), for: customer)
                } label: {
                    Text(Language.get(verified ? "CustomerProfile_UnverifyAction" : "CustomerProfile_VerifyAction", alter: nil))
                        .font(AdminType.headline)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minWidth: AdminTouchTarget.minimum, minHeight: AdminTouchTarget.minimum)
                        .contentShape(Rectangle())
                }
                .foregroundStyle(Color(uiColor: .ppAccentText))
                .buttonStyle(.plain)
                .accessibilityLabel(Language.get(verified ? "Unverify" : "Verify", alter: nil))
                .disabled(!viewModel.canEdit(customer, .account))
            } else {
                readOnly
            }
        }
        .padding(.vertical, 11)
    }

    private func disclosure(icon: String, title: String, summary: String, highlighted: Bool = false,
                            expanded: Binding<Bool>) -> some View {
        Button {
            withAnimation(AdminAnimation.motion(AdminAnimation.disclosure, reduceMotion: reduceMotion)) {
                expanded.wrappedValue.toggle()
            }
        } label: {
            HStack(spacing: 10) {
                CustomerSettingLabel(icon: icon, title: title, detail: summary, highlighted: highlighted)
                Spacer(minLength: 0)
                Image(systemName: expanded.wrappedValue ? "chevron.up" : "chevron.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(AdminSurface.secondaryText)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: AdminTouchTarget.minimum)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(summary)")
        .accessibilityValue(Language.get(expanded.wrappedValue ? "CustomerProfile_Expanded" : "CustomerProfile_Collapsed", alter: nil))
    }

    private var readOnly: some View {
        Label(Language.get("CustomerProfile_ReadOnly", alter: nil), systemImage: "lock")
            .font(AdminType.subheadline)
            .foregroundStyle(AdminSurface.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var restrictionRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !canManage(.restrictions) { readOnly.padding(.bottom, 10) }
            ForEach(CustomerRestriction.allCases) { key in
                let restricted = customer.restricted(key)
                let state = Language.get(restricted ? "CustomerProfile_Restricted" : "CustomerProfile_Unrestricted", alter: nil)
                Divider()
                valueLayout {
                    CustomerSettingLabel(icon: key.icon, title: key.title, detail: state, highlighted: restricted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if canManage(.restrictions) {
                        let action = Language.get(restricted ? "CustomerProfile_Lift" : "CustomerProfile_Restrict", alter: nil)
                        Button {
                            viewModel.request(.restriction(key, !restricted), for: customer)
                        } label: {
                            Text(action)
                                .font(AdminType.headline)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(minWidth: AdminTouchTarget.minimum, minHeight: AdminTouchTarget.minimum)
                                .contentShape(Rectangle())
                        }
                        .foregroundStyle(Color(uiColor: .ppAccentText))
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(action), \(key.title)")
                        .disabled(!viewModel.canEdit(customer, .restrictions))
                    }
                }
                .padding(.vertical, 10)
            }
        }
    }

    private var featureRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !canManage(.features) { readOnly.padding(.bottom, 8) }
            Text(Language.get("CustomerProfile_FeatureNote", alter: nil))
                .font(AdminType.subheadline)
                .foregroundStyle(AdminSurface.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 12)
            ForEach(CustomerFeature.allCases) { feature in
                Divider()
                featureRow(feature)
            }
        }
    }

    @ViewBuilder private func featureRow(_ feature: CustomerFeature) -> some View {
        let enabled = customer.enabled(feature)
        let label = CustomerSettingLabel(icon: feature.icon, title: feature.title, detail: featureNote(feature))
        if canManage(.features) {
            Toggle(isOn: Binding(
                get: { enabled },
                set: { value in
                    guard value != enabled else { return }
                    // A UIKit-backed switch can move before its binding is updated. Rebind
                    // just this control to the saved flag while its proposal is reviewed.
                    switchRevisions[feature, default: 0] += 1
                    viewModel.request(.feature(feature, value), for: customer)
                }
            )) {
                label
            }
            .id("\(feature.id)-\(switchRevisions[feature, default: 0])")
            .tint(AdminSurface.primary)
            .frame(minHeight: AdminTouchTarget.minimum)
            .padding(.vertical, 9)
            .accessibilityHint(Language.get("CustomerProfile_ReviewHint", alter: nil))
            .disabled(!viewModel.canEdit(customer, .features))
        } else {
            valueLayout {
                label.frame(maxWidth: .infinity, alignment: .leading)
                Text(Language.get(enabled ? "CustomerProfile_On" : "CustomerProfile_Off", alter: nil))
                    .font(AdminType.bodyBold)
            }
            .frame(minHeight: AdminTouchTarget.minimum)
            .padding(.vertical, 9)
            .accessibilityElement(children: .combine)
        }
    }

    private func featureNote(_ feature: CustomerFeature) -> String? {
        switch feature {
        case .canUseChat where customer.restricted(.chatBlocked):
            return CustomerRestriction.chatBlocked.activeDescription
        case .canPostPetAds where customer.restricted(.postingBlocked):
            return CustomerRestriction.postingBlocked.activeDescription
        case .canOfferServices:
            return Language.get("SOV11_Customer_canOfferServices_Detail", alter: nil)
        default:
            return nil
        }
    }
}

private struct CustomerToolsView: View {
    let customer: PPCustomerAccountModel
    @ObservedObject var viewModel: AdminCustomerAccountsViewModel

    private var resetInfo: String? {
        if customer.contactEmail == nil {
            return Language.get(customer.email.isEmpty ? "Error_NoEmail" : "CustomerProfile_InvalidEmail", alter: nil)
        }
        if !viewModel.permits(.account) || !customer.supportsAccountEdits {
            return Language.get("CustomerProfile_ReadOnly", alter: nil)
        }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            Button {
                guard let email = customer.contactEmail else { return }
                viewModel.request(.resetPassword(email), for: customer)
            } label: {
                CustomerSettingLabel(icon: "key", title: Language.get("Send_Password_Reset", alter: nil), detail: resetInfo)
                    .frame(maxWidth: .infinity, minHeight: AdminTouchTarget.minimum, alignment: .leading)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
            }
            .disabled(resetInfo != nil || !viewModel.canEdit(customer, .account))

            Divider()

            Button {
                viewModel.copyDiagnostics(customer)
            } label: {
                CustomerSettingLabel(icon: "doc.on.doc", title: Language.get("Copy_Diagnostics", alter: nil))
                    .frame(maxWidth: .infinity, minHeight: AdminTouchTarget.minimum, alignment: .leading)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
            }
            .disabled(!viewModel.actionsAvailable(customer.id))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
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

// MARK: - Directory loading and empty states

private struct CustomerSkeletonCard: View {
    var body: some View {
        HStack(alignment: .top, spacing: AdminSpacing.md) {
            Circle().frame(width: 50, height: 50)
            VStack(alignment: .leading, spacing: 9) {
                Capsule().frame(maxWidth: 132, maxHeight: 15)
                Capsule().frame(maxWidth: 108, maxHeight: 12)
                Capsule().frame(maxWidth: 84, maxHeight: 10)
            }
            Spacer(minLength: 0)
            Capsule().frame(width: 54, height: 14)
        }
        .foregroundStyle(AdminSurface.secondaryText.opacity(0.12))
        .padding(20)
        .accessibilityHidden(true)
    }
}

private struct CustomerEmptyStateView: View {
    let filtered: Bool
    let onReset: () -> Void

    var body: some View {
        VStack(spacing: AdminSpacing.md) {
            Image(systemName: filtered ? "magnifyingglass" : "person.2.slash")
                .font(.largeTitle)
                .foregroundStyle(AdminSurface.secondaryText)
                .accessibilityHidden(true)
            Text(Language.get(filtered ? "MissionControl_Customers_FilteredEmpty_Title" :
                                "MissionControl_Customers_SourceEmpty_Title", alter: nil))
                .font(AdminType.title3)
                .foregroundStyle(AdminSurface.primaryText)
            Text(Language.get(filtered ? "CustomerDirectory_NoMatches" :
                                "MissionControl_Customers_SourceEmpty_Body", alter: nil))
                .font(AdminType.callout)
                .foregroundStyle(AdminSurface.secondaryText)
            if filtered {
                Button(action: onReset) {
                    Text(Language.get("Clear_Search", alter: nil))
                        .font(AdminType.headline)
                        .frame(minHeight: 44)
                        .foregroundStyle(Color(uiColor: .ppAccentText))
                }
                .buttonStyle(.plain)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, AdminSpacing.screenMargin)
        .padding(.vertical, AdminSpacing.xxl)
        .frame(maxWidth: .infinity)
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
            })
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
