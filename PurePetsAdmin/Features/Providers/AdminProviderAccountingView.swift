//
//  AdminProviderAccountingView.swift
//  PurePetsAdmin
//
//  Reimagined from absolute first principles for PurePets Flagship Admin.
//  Category-defining Server Ledger & Commission Accounting Interface (MIS-CTL).
//

import SwiftUI
import UIKit
import FirebaseAuth
import FirebaseFunctions
import UniformTypeIdentifiers

// Keep the untyped Firebase dictionary inside the service callback. Decode
// a frozen JSON value on the main actor before checking the current session.
@MainActor
private func requestPartnerLedger(
    _ operation: String,
    parameters: [String: Any],
    completion: @escaping @MainActor @Sendable ([String: Any]?, Error?) -> Void
) {
    PPProviderService.shared().accounting(operation, parameters: parameters) { reply, error in
        deliverPartnerReply(reply, error, completion: completion)
    }
}

nonisolated func deliverPartnerReply(
    _ reply: [String: Any]?,
    _ error: Error?,
    completion: @escaping @MainActor @Sendable ([String: Any]?, Error?) -> Void
) {
    let encoded: Result<Data, Error> = Result {
        if let error { throw error }
        guard let reply, JSONSerialization.isValidJSONObject(reply) else {
            throw URLError(.cannotParseResponse)
        }
        return try JSONSerialization.data(withJSONObject: reply)
    }
    Task { @MainActor in
        do {
            let data = try encoded.get()
            guard let response = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw URLError(.cannotParseResponse)
            }
            completion(response, nil)
        } catch {
            completion(nil, error)
        }
    }
}

// MARK: - Models

public struct ProviderLedgerSummary: Sendable {
    public let currency: String
    public let totalSales: Double
    public let platformShare: Double
    public let providerNet: Double
    public let pendingBalance: Double
    public let settledBalance: Double
    public let voidedSales: Double
    public let voidedPlatformShare: Double
    public let count: Int

    public var effectiveTakeRate: Double {
        totalSales > 0 ? (platformShare / totalSales) * 100.0 : 0.0
    }

    public var providerRatio: Double {
        totalSales > 0 ? min(max(providerNet / totalSales, 0.0), 1.0) : 0
    }

    public static func parse(from totals: [[AnyHashable: Any]], currency: String, rowCount: Int) -> ProviderLedgerSummary {
        var totalSales = 0.0
        var platformShare = 0.0
        var providerNet = 0.0
        var pendingBalance = 0.0
        var settledBalance = 0.0
        var voidedSales = 0.0
        var voidedPlatformShare = 0.0
        for dict in totals where dict["currency"] as? String == currency {
            totalSales += (dict["totalSales"] as? NSNumber)?.doubleValue ?? 0.0
            platformShare += (dict["platformShare"] as? NSNumber)?.doubleValue ?? 0.0
            providerNet += (dict["providerNet"] as? NSNumber)?.doubleValue ?? 0.0
            pendingBalance += (dict["pendingBalance"] as? NSNumber)?.doubleValue ?? 0.0
            settledBalance += (dict["settledBalance"] as? NSNumber)?.doubleValue ?? 0.0
            voidedSales += (dict["voidedSales"] as? NSNumber)?.doubleValue ?? 0.0
            voidedPlatformShare += (dict["voidedPlatformShare"] as? NSNumber)?.doubleValue ?? 0.0
        }

        return ProviderLedgerSummary(
            currency: currency,
            totalSales: totalSales,
            platformShare: platformShare,
            providerNet: providerNet,
            pendingBalance: pendingBalance,
            settledBalance: settledBalance,
            voidedSales: voidedSales,
            voidedPlatformShare: voidedPlatformShare,
            count: rowCount
        )
    }
}

// Validate the server projection before rendering or selecting an entry.
// Refund adjustments have a signed amount and always retain their source sale.
enum PartnerLedgerContract {
    static func amount(_ raw: Any?) -> Decimal? {
        guard let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              n.doubleValue.isFinite else { return nil }
        return Decimal(string: n.stringValue, locale: Locale(identifier: "en_US_POSIX"))
    }

    static func eligible(_ row: [String: Any], provider: String) -> Bool {
        guard row["providerID"] as? String == provider, row["immutable"] as? Bool == true,
              let profile = row["profileId"] as? String, !profile.isEmpty,
              let id = row["id"] as? String, !id.isEmpty, row["ledgerId"] as? String == id,
              let code = row["currency"] as? String, !code.isEmpty,
              let kind = row["ledgerType"] as? String, ["provider_refund", "provider_sale_commission"].contains(kind),
              let status = row["status"] as? String, ["pending", "settled", "voided"].contains(status),
              let rate = amount(row["commissionRatePercent"]), rate >= 0, rate <= 100,
              let gross = amount(row["grossSaleAmount"]), let commission = amount(row["platformCommissionAmount"]),
              let net = amount(row["providerNetAmount"]), gross == commission + net,
              let lines = row["commissionLines"] as? [[String: Any]], !lines.isEmpty,
              lines.count <= 500, lines.allSatisfy({ entry in
                  guard let bps = entry["rateBps"] as? Int, (0...10_000).contains(bps),
                        let key = entry["itemId"] as? String, !key.isEmpty else { return false }
                  return true
              }) else { return false }
        if kind == "provider_refund" {
            let source = row["refundOf"] as? String ?? ""
            return !source.isEmpty && gross < 0 && commission <= 0 && net <= 0
        }
        return gross > 0 && commission >= 0 && net >= 0
    }
}

struct ProviderPayoutRecord: Identifiable, Sendable {
    let id: String
    let currency: String
    let reference: String
    let net: Double
    let method: String
    let entryCount: Int
    let date: Date?
    let hasReceipt: Bool

    init?(_ row: [String: Any], provider: String, profile: String) {
        guard row["providerID"] as? String == provider,
              profile.isEmpty || row["profileId"] as? String == profile,
              row["status"] as? String == "completed",
              let id = row["settlementId"] as? String, !id.isEmpty,
              let code = row["currency"] as? String, !code.isEmpty,
              let ref = row["transferReference"] as? String, !ref.isEmpty,
              let amount = row["netPayoutAmount"] as? NSNumber, amount.doubleValue.isFinite else { return nil }
        self.id = id
        currency = code
        reference = ref
        net = amount.doubleValue
        let method = row["paymentMethod"] as? String ?? "other"
        self.method = ["bank_transfer", "instapay", "wallet", "cash_office"].contains(method) ? method : "other"
        entryCount = (row["entryCount"] as? NSNumber)?.intValue ?? 0
        hasReceipt = row["hasReceipt"] as? Bool == true
        date = (row["settledAt"] as? String).flatMap { try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse($0) }
    }
}

public struct ProviderIdentityItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let providerType: String
    public let status: String
    public let phone: String?
    public let email: String?
    public let photoURL: String?
    let profile: String
    let currency: String
    let balance: Double
    var accountKey: String { [id, profile, currency].joined(separator: "|") }

    public init(id: String, name: String, providerType: String, status: String,
                phone: String? = nil, email: String? = nil, photoURL: String? = nil,
                profile: String = "", currency: String = "", balance: Double = 0) {
        self.profile = profile
        self.currency = currency
        self.balance = balance
        self.id = id
        self.name = name
        self.providerType = providerType
        self.status = status
        self.phone = phone
        self.email = email
        self.photoURL = photoURL
    }
}

public enum LedgerStatusFilter: String, CaseIterable, Sendable {
    case all
    case settled
    case pending
    case voided

    public var title: String {
        switch self {
        case .all: return Language.get("All", alter: "الكل")
        case .settled: return Language.get("Settled", alter: "مسواة")
        case .pending: return Language.get("Pending", alter: "قيد المعالجة")
        case .voided: return Language.get("Voided", alter: "ملغاة")
        }
    }

    public var icon: String {
        switch self {
        case .all: return "tray.full.fill"
        case .settled: return "checkmark.seal.fill"
        case .pending: return "clock.arrow.circlepath"
        case .voided: return "xmark.octagon.fill"
        }
    }

    public var color: Color {
        switch self {
        case .all: return AdminSurface.primary
        case .settled: return Color(red: 0.08, green: 0.74, blue: 0.48)
        case .pending: return Color(red: 0.96, green: 0.62, blue: 0.14)
        case .voided: return Color(red: 0.94, green: 0.28, blue: 0.34)
        }
    }
}

public enum LedgerSortOption: String, CaseIterable, Sendable {
    case newest
    case highest
    case oldest

    public var title: String {
        switch self {
        case .newest: return Language.get("Sort_Newest", alter: "الأحدث أولاً")
        case .highest: return Language.get("Sort_HighestValue", alter: "الأعلى قيمة")
        case .oldest: return Language.get("Sort_Oldest", alter: "الأقدم")
        }
    }
}

// MARK: - View Model

@MainActor
public final class ProviderAccountingViewModel: ObservableObject {
    @Published public var inputProviderID: String = ""
    @Published public var currentProviderID: String = ""
    @Published public var currentIdentity: ProviderIdentityItem? = nil
    @Published public var records: [PPProviderCommissionRecord] = []
    @Published public var summary: ProviderLedgerSummary? = nil
    @Published public var isLoading: Bool = false
    @Published public var isRefreshing: Bool = false
    @Published public var errorMessage: String? = nil
    @Published public var selectedFilter: LedgerStatusFilter = .all
    @Published public var inLedgerSearchText: String = ""
    @Published public var sortOption: LedgerSortOption = .newest
    @Published public var verifiedProviders: [ProviderIdentityItem] = []
    @Published public var isLoadingProviderDirectory = false
    @Published public var providerDirectoryError: String? = nil
    @Published public var isChangingProvider: Bool = false
    @Published public var expandedRecordIDs: Set<String> = []
    @Published public var toastMessage: String? = nil
    @Published public var showToast: Bool = false
    @Published private(set) var toastIsWarning = false

    private var ledgerRequestGeneration = 0

    public init(initialProviderID: String? = nil, initialProfile: String = "") {
        accountProfile = initialProfile.isEmpty ? nil : initialProfile

        let target = initialProviderID?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let target, !target.isEmpty {
            inputProviderID = target
            fetchApprovedProviders()
            loadReport(for: target)
        } else {
            isChangingProvider = true
        }
    }

    @Published var directoryCursor: String?
    @Published var currencyOptions: [String] = []
    @Published var currency = ""
    @Published var range = "All"
    @Published var startDate = Date()
    @Published var endDate = Date()
    @Published private(set) var settlements: [ProviderPayoutRecord] = []
    var visiblePayouts: [ProviderPayoutRecord] {
        guard selectedFilter == .all || selectedFilter == .settled else { return [] }
        return settlements.filter { $0.currency == currency }
    }
    private var directoryGeneration = 0
    private(set) var directoryQuery: String?
    private var sourceRows: [PPProviderCommissionRecord] = []
    private var sourceTotals: [[AnyHashable: Any]] = []
    // nil means a provider-wide lookup. An empty ID from the directory is
    // a specific group of legacy ledger entries without a bound profile.
    private(set) var accountProfile: String?
    var selectedProfile: String { accountProfile ?? "" }
    private let actor = Auth.auth().currentUser?.uid ?? ""

    var authorized: Bool {
        !actor.isEmpty && actor == Auth.auth().currentUser?.uid && PPProviderService.canViewAccounting
    }

    var canPay: Bool {
        authorized && PPStaffAuth.shared().cachedCurrentStaff?.hasPermission("payments.manage") == true
    }

    var isDirectorySearchValid: Bool {
        let term = directoryQuery ?? ""
        return term.utf16.count <= 160 && !term.unicodeScalars.contains(where: { $0.value < 32 })
    }

    public func fetchApprovedProviders(search: String = "", more: Bool = false) {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard authorized else { directoryQuery = term; resetForAccessLoss(); return }
        guard !isLoadingProviderDirectory || directoryQuery != term else { return }
        directoryGeneration += 1
        let generation = directoryGeneration
        var query: [String: Any] = ["sortBy": "pending_desc", "pageSize": 40]
        if more, let directoryCursor, directoryQuery == term {
            query["cursor"] = directoryCursor
        } else {
            directoryCursor = nil
            verifiedProviders = []
        }
        directoryQuery = term
        guard isDirectorySearchValid else {
            isLoadingProviderDirectory = false
            providerDirectoryError = fin("DirectorySearch")
            return
        }
        if !term.isEmpty { query["search"] = term }
        isLoadingProviderDirectory = true
        providerDirectoryError = nil
        requestPartnerLedger("getAdminProviderBalancesDirectory", parameters: query) { @MainActor [weak self] result, error in
            guard let self else { return }
            guard generation == self.directoryGeneration else { return }
            self.isLoadingProviderDirectory = false
            guard self.authorized else { self.resetForAccessLoss(); return }
            if let failure = error as NSError? {
                self.handleDirectoryFailure(failure)
                return
            }
            guard result?["ok"] as? Bool == true, result?["contractVersion"] as? Int == 1,
                  let rows = result?["rows"] as? [[String: Any]] else {
                self.providerDirectoryError = fin("DirectoryFailure")
                return
            }
            let page = rows.compactMap { row -> ProviderIdentityItem? in
                guard let id = row["providerID"] as? String, !id.isEmpty,
                      let profile = row["profileId"] as? String,
                      let code = row["currency"] as? String, !code.isEmpty,
                      let balance = row["pendingBalance"] as? NSNumber, balance.doubleValue.isFinite else { return nil }
                let name = row["name"] as? String ?? ""
                let reference = profile.isEmpty ? id : profile
                return ProviderIdentityItem(id: id, name: name.isEmpty ? reference : name,
                    providerType: row["providerType"] as? String ?? "", status: row["status"] as? String ?? "unknown",
                    phone: row["phone"] as? String, photoURL: row["photoURL"] as? String,
                    profile: profile, currency: code,
                    balance: balance.doubleValue)
            }
            guard page.count == rows.count else {
                self.providerDirectoryError = fin("DirectoryFailure")
                return
            }
            var seen = Set(self.verifiedProviders.map(\.accountKey))
            self.verifiedProviders += page.filter { seen.insert($0.accountKey).inserted }
            self.directoryCursor = (result?["nextCursor"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            if self.currentProviderID.isEmpty { self.errorMessage = nil }
            self.correlateCurrentIdentity()
        }
    }

    private func handleDirectoryFailure(_ failure: NSError) {
        if failure.domain == "PPProviderService", failure.code == 403 {
            resetForAccessLoss()
            return
        }
        guard failure.domain == FunctionsErrorDomain || failure.domain == "com.firebase.functions" else {
            providerDirectoryError = fin("DirectoryFailure")
            return
        }
        switch failure.code {
        case FunctionsErrorCode.unauthenticated.rawValue, FunctionsErrorCode.permissionDenied.rawValue:
            resetForAccessLoss()
        case FunctionsErrorCode.notFound.rawValue, FunctionsErrorCode.unimplemented.rawValue:
            providerDirectoryError = fin("DirectoryUnavailable")
        case FunctionsErrorCode.aborted.rawValue:
            // A changed ledger can invalidate the cursor. Retry from the first page.
            directoryCursor = nil
            verifiedProviders = []
            providerDirectoryError = fin("DirectoryChanged")
        default:
            providerDirectoryError = fin("DirectoryFailure")
        }
    }

    private func resetForAccessLoss() {
        directoryGeneration += 1
        ledgerRequestGeneration += 1
        sourceRows = []; sourceTotals = []; records = []; settlements = []
        currentIdentity = nil; summary = nil; currentProviderID = ""; accountProfile = nil
        inputProviderID = ""; currencyOptions = []; currency = ""; inLedgerSearchText = ""
        expandedRecordIDs = []; isRefreshing = false; directoryCursor = nil
        verifiedProviders = []; isLoadingProviderDirectory = false; isLoading = false
        errorMessage = fin("Access"); providerDirectoryError = errorMessage
    }

    public func correlateCurrentIdentity() {
        guard !currentProviderID.isEmpty else { currentIdentity = nil; return }
        if let match = verifiedProviders.first(where: {
            $0.id == currentProviderID && $0.profile == accountProfile
                && (currency.isEmpty || $0.currency == currency)
        }) {
            currentIdentity = match
        } else if currentIdentity?.id != currentProviderID {
            currentIdentity = ProviderIdentityItem(id: currentProviderID, name: fin("Partner"), providerType: "", status: "unknown")
        }
    }

    func selectAccount(_ account: ProviderIdentityItem) {
        accountProfile = account.profile
        currency = account.currency
        currentIdentity = account
        selectedFilter = .all
        range = "All"
        inLedgerSearchText = ""
        loadReport(for: account.id)
    }

    func useCurrency(_ iso: String) {
        guard currencyOptions.contains(iso) else { return }
        currency = iso
        records = sourceRows.filter { $0.currency == iso }
        let scoped = sourceTotals.filter { ($0["currency"] as? String) == iso }
        summary = scoped.isEmpty ? nil : ProviderLedgerSummary.parse(from: scoped, currency: iso, rowCount: records.count)
        expandedRecordIDs = []
    }

    public func loadReport(for providerID: String, resetProfile: Bool = false) {
        let cleanID = providerID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard authorized else { resetForAccessLoss(); return }
        guard !cleanID.isEmpty else { return }
        if resetProfile { accountProfile = nil; currency = ""; currentIdentity = nil }
        ledgerRequestGeneration += 1
        let requestGeneration = ledgerRequestGeneration
        isLoading = true
        errorMessage = nil
        currentProviderID = cleanID
        inputProviderID = cleanID
        isChangingProvider = false
        records = []; sourceRows = []; sourceTotals = []; summary = nil; settlements = []
        currencyOptions = []; expandedRecordIDs = []
        correlateCurrentIdentity()
        var query: [String: Any] = ["providerID": cleanID]
        if !selectedProfile.isEmpty { query["profileId"] = selectedProfile }
        if selectedFilter != .all { query["status"] = selectedFilter.rawValue }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let from: Date?
        switch range {
        case "Week": from = calendar.date(byAdding: .day, value: -6, to: today)
        case "Month": from = calendar.date(byAdding: .day, value: -29, to: today)
        case "CurrentMonth": from = calendar.dateInterval(of: .month, for: today)?.start
        case "Custom": from = calendar.startOfDay(for: startDate)
        default: from = nil
        }
        if let from, let until = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: range == "Custom" ? endDate : today)) {
            query["fromDate"] = formatter.string(from: from)
            query["toDate"] = formatter.string(from: until.addingTimeInterval(-0.001))
        }
        requestPartnerLedger("getProviderCommissionReport", parameters: query) { @MainActor [weak self] result, error in
            guard let self else { return }
            guard requestGeneration == self.ledgerRequestGeneration else { return }
            self.isLoading = false
            self.isRefreshing = false
            guard self.authorized else { self.resetForAccessLoss(); return }
            guard error == nil, let rows = result?["rows"] as? [[String: Any]],
                  let totals = result?["totals"] as? [[AnyHashable: Any]] else {
                self.errorMessage = fin("Failure")
                return
            }
            // A report without a profile is a read-only overview. A payout always needs one profile.
            let payouts = result?["settlements"] as? [[String: Any]]
            if let profile = self.accountProfile {
                let matches: ([String: Any]) -> Bool = { row in
                    row["providerID"] as? String == cleanID && row["profileId"] as? String == profile
                }
                guard result?["providerID"] as? String == cleanID,
                      result?["profileId"] as? String == profile,
                      rows.allSatisfy(matches), payouts?.allSatisfy(matches) == true else {
                    self.errorMessage = fin("ProfileReportUnavailable")
                    return
                }
            }
            guard result?["ok"] as? Bool == true, result?["contractVersion"] as? Int == 1,
                  result?["providerID"] as? String == cleanID,
                  Set(rows.compactMap { $0["id"] as? String }).count == rows.count,
                  rows.allSatisfy({ PartnerLedgerContract.eligible($0, provider: cleanID) }),
                  let confirmedPayouts = payouts,
                  confirmedPayouts.allSatisfy({ ProviderPayoutRecord($0, provider: cleanID, profile: self.selectedProfile) != nil })
            else { self.errorMessage = fin("Failure"); return }
            self.sourceRows = rows.map { PPProviderCommissionRecord(dictionary: $0) }
            self.sourceTotals = totals
            self.settlements = (payouts ?? []).compactMap {
                ProviderPayoutRecord($0, provider: cleanID, profile: self.selectedProfile)
            }
            self.currencyOptions = Array(Set(totals.compactMap { $0["currency"] as? String }).filter { !$0.isEmpty }).sorted()
            if let code = self.currencyOptions.contains(self.currency) ? self.currency : self.currencyOptions.first {
                self.useCurrency(code)
            }
        }
    }

    public func refreshCurrent() {
        guard !currentProviderID.isEmpty else { return }
        isRefreshing = true
        loadReport(for: currentProviderID)
    }

    public var filteredRecords: [PPProviderCommissionRecord] {
        var list = records

        switch selectedFilter {
        case .all:
            break
        case .settled:
            list = list.filter { $0.status.lowercased() == "settled" }
        case .pending:
            list = list.filter { $0.status.lowercased() == "pending" }
        case .voided:
            list = list.filter { $0.status.lowercased() == "voided" }
        }

        let query = inLedgerSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !query.isEmpty {
            list = list.filter { record in
                record.orderID.lowercased().contains(query)
                    || record.recordID.lowercased().contains(query)
                    || (record.fulfillmentID.lowercased().contains(query))
            }
        }

        switch sortOption {
        case .newest:
            list.sort { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
        case .oldest:
            list.sort { ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast) }
        case .highest:
            list.sort { $0.grossSaleAmount > $1.grossSaleAmount }
        }

        return list
    }

    public func toggleExpansion(for recordID: String) {
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
            if expandedRecordIDs.contains(recordID) {
                expandedRecordIDs.remove(recordID)
            } else {
                expandedRecordIDs.insert(recordID)
            }
        }
    }

    private func copyToClipboard(_ lines: [String]) {
        guard authorized else { return }
        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: lines.joined(separator: "\n")]],
                                      options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
        triggerToast(Language.get("Copied_To_Clipboard", alter: ""))
    }

    public func copyRecordSummary(_ record: PPProviderCommissionRecord) {
        guard record.currency == currency else { return }
        copyToClipboard([fin("Deck"), fin("Sale") + "  " + record.orderID,
            fin("Gross") + "  " + formatMoney(record.grossSaleAmount, currency: record.currency),
            fin("Commission") + "  " + formatMoney(record.platformCommissionAmount, currency: record.currency),
            fin("Net") + "  " + formatMoney(record.providerNetAmount, currency: record.currency),
            LedgerStatusFilter(rawValue: record.status)?.title ?? record.status, formatDate(record.createdAt)])
    }

    public func copyExecutiveSummary() {
        guard let s = summary else { return }
        copyToClipboard([fin("Deck"), currentIdentity?.name ?? fin("Partner"),
            fin("Gross") + "  " + formatMoney(s.totalSales, currency: s.currency),
            fin("Net") + "  " + formatMoney(s.providerNet, currency: s.currency),
            fin("Commission") + "  " + formatMoney(s.platformShare, currency: s.currency),
            fin("Settled") + "  " + formatMoney(s.settledBalance, currency: s.currency),
            fin("PendingBalance") + "  " + formatMoney(s.pendingBalance, currency: s.currency)])
    }

    public func triggerToast(_ message: String, warning: Bool = false) {
        toastIsWarning = warning
        UINotificationFeedbackGenerator().notificationOccurred(warning ? .warning : .success)
        withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
            toastMessage = message
            showToast = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            withAnimation(.easeOut(duration: 0.25)) {
                self.showToast = false
            }
        }
    }

    public func formatMoney(_ amount: Double, currency: String? = nil) -> String {
        let curr = currency ?? summary?.currency ?? "QAR"
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        let precision = ["BHD", "KWD", "OMR", "JOD", "IQD", "LYD", "TND"].contains(curr.uppercased()) ? 3 : 2
        formatter.minimumFractionDigits = precision
        formatter.maximumFractionDigits = precision
        let formatted = formatter.string(from: NSNumber(value: amount)) ?? String(format: "%.*f", precision, amount)
        return "\(formatted) \(curr)"
    }

    public func formatDate(_ date: Date?) -> String {
        guard let date = date else { return "—" }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.locale = Locale(identifier: Language.isRTL() ? "ar_QA" : "en_US")
        return formatter.string(from: date)
    }
}

// Keep currency amounts and audit references readable at accessibility sizes.
private struct LedgerValueLine: View {
    let title: String
    let value: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(title).foregroundStyle(.secondary).fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                Text(verbatim: value).fontWeight(.semibold).fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).foregroundStyle(.secondary)
                Text(verbatim: value).fontWeight(.semibold)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.subheadline.monospacedDigit())
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Accounting

public struct AdminProviderAccountingView: View {
    @StateObject private var viewModel: ProviderAccountingViewModel
    @State private var isProviderPickerPresented = false
    @State private var providerSearchText = ""
    @State private var showManualProviderIDEntry = false
    @FocusState private var providerSearchFocused: Bool
    private let isEmbeddedInTab: Bool
    private let onDismiss: (() -> Void)?

    public init(
        initialProviderID: String? = nil,
        initialProfile: String = "",
        isEmbeddedInTab: Bool = false,
        onDismiss: (() -> Void)? = nil
    ) {
        _viewModel = StateObject(wrappedValue: ProviderAccountingViewModel(initialProviderID: initialProviderID, initialProfile: initialProfile))
        self.isEmbeddedInTab = isEmbeddedInTab
        self.onDismiss = onDismiss
    }

    public var body: some View {
        GeometryReader { geometry in
            let isRegular = geometry.size.width >= 700
            let maxDeckWidth: CGFloat = isRegular ? 980 : geometry.size.width
            let horizontalMargin: CGFloat = isRegular ? max((geometry.size.width - maxDeckWidth) / 2, AdminSpacing.screenMargin) : AdminSpacing.screenMargin

            ZStack(alignment: .bottom) {
                AdminSurface.background.ignoresSafeArea()

                VStack(spacing: 0) {
                    if !isEmbeddedInTab {
                        sovereignNavigationBar
                    }

                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 16) {
                            if !viewModel.currentProviderID.isEmpty {
                                accountHeader
                                reportActions
                            }
                            if viewModel.isLoading {
                                shimmerLoadingSkeleton
                            } else if let error = viewModel.errorMessage {
                                errorStateCard(message: error)
                            } else if viewModel.currentProviderID.isEmpty {
                                zeroStateWelcomeHero
                            } else if viewModel.records.isEmpty && !viewModel.visiblePayouts.isEmpty {
                                Text(fin("TransfersOnly")).font(.subheadline).foregroundStyle(.secondary)
                                payoutHistory
                            } else if let summary = viewModel.summary {
                                balanceStatement(summary)
                                payoutHistory
                                ledgerControlsStrip(isRegular: isRegular)
                                ledgerStreamSection(isRegular: isRegular && !dynamicTypeSize.isAccessibilitySize)
                            } else {
                                emptyLedgerStateCard
                                recordTransferAction
                                payoutHistory
                            }
                        }
                        .padding(.horizontal, horizontalMargin)
                        .padding(.top, 8)
                        .padding(.bottom, 60)
                    }
                    .refreshable {
                        viewModel.refreshCurrent()
                    }
                }

                if viewModel.showToast, let msg = viewModel.toastMessage {
                    floatingToastPill(msg)
                        .transition(reduceMotion ? .identity : .move(edge: .bottom).combined(with: .opacity))
                        .padding(.bottom, 24)
                }
            }
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .privacySensitive()
        .sheet(isPresented: $showingSettlement) {
            AdminSettlementSheet(model: viewModel, provider: viewModel.currentProviderID, profile: viewModel.selectedProfile,
                name: viewModel.currentIdentity?.name ?? fin("Partner"), currency: viewModel.currency, candidates: pendingRows)
                .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        }
        .sheet(isPresented: $showingPlan) {
            PPSSubscriptionDetailWrapper(profileId: viewModel.selectedProfile, actorUid: PPStaffAuth.shared().cachedCurrentStaff?.uid ?? "") {
                showingPlan = false
            }
        }
        .sheet(isPresented: $showingDocuments) { PPPartnerFile(initialID: viewModel.selectedProfile) }
        .sheet(isPresented: $showingRange) { rangeSheet.environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight) }
        .sheet(item: $exported) { AdminLedgerShare(export: $0) }
        .onChange(of: phase) { _, state in if state == .active && !showingSettlement { viewModel.refreshCurrent() } }
        .sheet(isPresented: $isProviderPickerPresented) {
            providerPickerSheet
                .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        }
    }


    @State private var showingSettlement = false
    @State private var showingTransfers = false
    @State private var showingPlan = false
    @State private var showingDocuments = false
    @State private var showingRange = false
    @State private var exported: AdminLedgerExport?
    @Environment(\.scenePhase) private var phase

    private var pendingRows: [PPProviderCommissionRecord] {
        viewModel.records.filter { $0.currency == viewModel.currency && !$0.recordID.isEmpty && $0.status == "pending" }
    }
    private var reportActions: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    if viewModel.currencyOptions.count > 1 {
                        Menu {
                            ForEach(viewModel.currencyOptions, id: \.self) { code in
                                Button(code) { viewModel.useCurrency(code) }
                            }
                        } label: { Label(viewModel.currency, systemImage: "banknote") }
                    }
                    Menu {
                        ForEach(["All", "Week", "Month", "CurrentMonth", "Custom"], id: \.self) { range in
                            Button(fin(range)) {
                                if range == "Custom" { showingRange = true }
                                else { viewModel.range = range; viewModel.refreshCurrent() }
                            }
                        }
                    } label: { Label(fin(viewModel.range), systemImage: "calendar") }
                    if viewModel.selectedFilter != .all {
                        Button { viewModel.selectedFilter = .all; viewModel.refreshCurrent() } label: {
                            Label(viewModel.selectedFilter.title, systemImage: "xmark.circle")
                        }
                    }
                    if !viewModel.records.isEmpty || !viewModel.visiblePayouts.isEmpty || (isEmbeddedInTab && viewModel.summary != nil) {
                        Menu {
                            if isEmbeddedInTab && viewModel.authorized && viewModel.summary != nil {
                                Button {
                                    viewModel.copyExecutiveSummary()
                                } label: {
                                    Label(Language.get("Copy", alter: "نسخ") + " · " +
                                          Language.get("Providers_Accounting_HeroTitle", alter: "ملخص الرصيد"),
                                          systemImage: "doc.on.doc")
                                }
                            }
                            Button(fin("Csv")) { exportRows(pdf: false) }
                                .disabled(viewModel.filteredRecords.isEmpty)
                            Button(fin("Pdf")) { exportRows(pdf: true) }
                                .disabled(viewModel.filteredRecords.isEmpty && viewModel.visiblePayouts.isEmpty)
                        } label: { Label(fin("Export"), systemImage: "square.and.arrow.up") }
                    }
                }.buttonStyle(.bordered).frame(minHeight: 48)
            }
            if !viewModel.selectedProfile.isEmpty,
               let staff = PPStaffAuth.shared().cachedCurrentStaff,
               staff.hasPermission("providers.view") || staff.hasPermission("providers.manage") {
                ViewThatFits {
                    HStack { dossierLinks }
                    VStack(alignment: .leading) { dossierLinks }
                }.buttonStyle(.bordered)
            }
        }
        .font(.subheadline)
        .disabled(!viewModel.authorized || viewModel.isLoading)
    }

    @ViewBuilder private var recordTransferAction: some View {
        if viewModel.canPay && !pendingRows.isEmpty && viewModel.selectedProfile.isEmpty {
            Button(fin("RulesPickBusiness"), action: showProviderPicker)
                .frame(minHeight: 44)
        } else if viewModel.canPay && !pendingRows.isEmpty && viewModel.range != "All" {
            Button(fin("RulesShowAll")) {
                viewModel.range = "All"
                viewModel.refreshCurrent()
            }.frame(minHeight: 44)
        } else if viewModel.canPay && !pendingRows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(fin("RecordedOnly"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button { showingSettlement = true } label: {
                    Text(fin("Settle"))
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(AdminSurface.primary)
                .accessibilityIdentifier("AdminSettlePayout")
                .accessibilityHint(fin("RecordedOnly"))
            }
        }
    }

    @ViewBuilder private var payoutHistory: some View {
        if viewModel.authorized && !viewModel.visiblePayouts.isEmpty {
            let history = viewModel.visiblePayouts.sorted {
                ($0.date ?? .distantPast) > ($1.date ?? .distantPast)
            }
            VStack(alignment: .leading, spacing: 12) {
                Text(fin("Transfers"))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                ForEach(history.prefix(2)) { payout in
                    payoutEntry(payout)
                }
                if history.count > 2 {
                    DisclosureGroup(isExpanded: $showingTransfers) {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(history.dropFirst(2)) { payout in
                                payoutEntry(payout)
                            }
                        }
                    } label: {
                        Text(Language.get(showingTransfers ? "Less_Details" : "More_Details",
                            alter: showingTransfers ? "إخفاء التفاصيل" : "عرض التفاصيل"))
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                    }
                }
            }
            .tint(AdminSurface.primary)
            .padding(16)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: AdminRadius.card, style: .continuous))
            .accessibilityIdentifier("AdminPayoutHistory")
        }
    }

    private func payoutEntry(_ payout: ProviderPayoutRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            DisclosureGroup {
                LedgerValueLine(title: fin("Reference"), value: payout.reference)
                    .textSelection(.enabled)
                if payout.hasReceipt {
                    Label(fin("Attached"), systemImage: "paperclip")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(viewModel.formatMoney(payout.net, currency: payout.currency))
                        .font(.headline.monospacedDigit())
                    Text(payoutDetails(payout))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder private var dossierLinks: some View {
        Button(fin("Subscription")) { showingPlan = true }
        Button(fin("Documents")) { showingDocuments = true }
    }

    private var rangeSheet: some View {
        NavigationStack {
            Form {
                DatePicker(fin("From"), selection: $viewModel.startDate, in: ...viewModel.endDate, displayedComponents: .date)
                DatePicker(fin("To"), selection: $viewModel.endDate, in: viewModel.startDate...max(viewModel.startDate, Date()), displayedComponents: .date)
                Button(fin("Apply")) {
                    viewModel.range = "Custom"
                    showingRange = false
                    viewModel.refreshCurrent()
                }
            }.navigationTitle(fin("Custom"))
        }
    }

    private func payoutDetails(_ payout: ProviderPayoutRecord) -> String {
        [viewModel.formatDate(payout.date), fin(payout.method), fin("SalesCount") + " " + String(payout.entryCount)]
            .joined(separator: " · ")
    }

    private func exportRows(pdf: Bool) {
        guard viewModel.authorized, let summary = viewModel.summary else { return }
        let code = summary.currency
        let rows = viewModel.filteredRecords.filter { $0.currency == code }
        let payouts = viewModel.visiblePayouts
        guard !rows.isEmpty || (pdf && !payouts.isEmpty) else { return }
        let headers = ["Date", "Sale", "Gross", "Commission", "Net", "State", "Currency"].map(fin)
        let data = rows.map { row in
            [viewModel.formatDate(row.createdAt), row.orderID, String(row.grossSaleAmount),
                String(row.platformCommissionAmount), String(row.providerNetAmount), statusTitleFor(row.status), code]
        }
        let name = viewModel.currentIdentity?.name ?? fin("Partner")
        let content: Data
        if pdf {
            let bounds = CGRect(x: 0, y: 0, width: 595, height: 842)
            content = UIGraphicsPDFRenderer(bounds: bounds).pdfData { renderer in
                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = Language.isRTL() ? .right : .left
                paragraph.baseWritingDirection = Language.isRTL() ? .rightToLeft : .leftToRight
                var y: CGFloat = 0
                func line(_ value: String, bold: Bool = false) {
                    let font = bold ? UIFont.boldSystemFont(ofSize: 15) : UIFont.systemFont(ofSize: 11)
                    let attributes: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: paragraph]
                    let text = value as NSString
                    let rect = text.boundingRect(with: CGSize(width: 523, height: 600), options: [.usesLineFragmentOrigin], attributes: attributes, context: nil)
                    let height = ceil(rect.height) + 8
                    if y + height > 802 { renderer.beginPage(); y = 36 }
                    text.draw(in: CGRect(x: 36, y: y, width: 523, height: height), withAttributes: attributes)
                    y += height
                }
                renderer.beginPage()
                y = 36
                line(fin("Pdf") + " · " + name + " · " + code, bold: true)
                for record in data {
                    if y > 706 { renderer.beginPage(); y = 36 }
                    line(record[0] + "   " + record[1] + "   " + record[5], bold: true)
                    line((2...4).map { headers[$0] + "  " + record[$0] }.joined(separator: "      "))
                }
                if !rows.isEmpty {
                    let net = rows.filter { $0.status != "voided" }.reduce(0.0) { $0 + $1.providerNetAmount }
                    line(fin("Net") + "  " + viewModel.formatMoney(net, currency: code), bold: true)
                }
                if !payouts.isEmpty { line(fin("Transfers"), bold: true) }
                for payout in payouts {
                    if y > 700 { renderer.beginPage(); y = 36 }
                    line(payoutDetails(payout) + "   " + viewModel.formatMoney(payout.net, currency: code), bold: true)
                    line(fin("Reference") + "  " + payout.reference)
                    if payout.hasReceipt { line(fin("Attached")) }
                }
            }
        } else {
            let csv = ([headers] + data).map { columns in
                columns.map { raw -> String in
                    let value = raw.replacingOccurrences(of: "\"", with: "\"\"")
                    let first = value.trimmingCharacters(in: .whitespacesAndNewlines).first ?? " "
                    return "\"" + ("=+-@".contains(first) ? "'" : "") + value + "\""
                }.joined(separator: ",")
            }.joined(separator: "\r\n")
            content = Data(("\u{FEFF}" + csv).utf8)
        }
        exported = AdminLedgerExport(data: content, fileName: "\(code)-\(pdf ? "statement.pdf" : "ledger.csv")", pdf: pdf)
    }

    // MARK: - Navigation Bar

    private var sovereignNavigationBar: some View {
        AdminSovereignNavigationBar(
            title: Language.get("Providers_Accounting_Title", alter: "دفتر العمولات المحاسبي"),
            subtitle: fin("Deck"),
            statusDotColor: Color(red: 0.08, green: 0.74, blue: 0.48),
            customTopSpacing: 0,
            onBack: {
                if let onDismiss = onDismiss {
                    onDismiss()
                } else {
                    PPAdminNavigationFallback.popOrDismiss()
                }
            }
        ) {
            HStack(spacing: 8) {
                // Live Refresh Action Button
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    viewModel.refreshCurrent()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(AdminSurface.primary)
                        .rotationEffect(.degrees(viewModel.isRefreshing ? 360 : 0))
                        .animation(viewModel.isRefreshing ? Animation.linear(duration: 0.8).repeatForever(autoreverses: false) : .default, value: viewModel.isRefreshing)
                        .frame(width: 38, height: 38)
                        .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.3), lineWidth: 0.5)
                        )
                }
                .accessibilityLabel(Language.get("DC_Refresh", alter: "تحديث"))

                // Copy the summary. File exports stay in the report menu.
                if viewModel.authorized && viewModel.summary != nil {
                    Button {
                        viewModel.copyExecutiveSummary()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "doc.on.doc.fill")
                                .font(.system(size: 12, weight: .bold))
                            Text(Language.get("Copy", alter: "نسخ"))
                                .font(AdminType.captionBold)
                        }
                        .foregroundColor(AdminSurface.primary)
                        .padding(.horizontal, 10)
                        .frame(height: 38)
                        .background(AdminSurface.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }

                // Switch / Change Provider Quick Button
                Button {
                    showProviderPicker()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "building.2.crop.circle")
                            .font(.system(size: 13, weight: .semibold))
                        Text(Language.get("Switch", alter: "تغيير"))
                            .font(AdminType.captionBold)
                    }
                    .foregroundColor(AdminSurface.primaryText)
                    .padding(.horizontal, 10)
                    .frame(height: 38)
                    .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.3), lineWidth: 0.5)
                    )
                }
            }
        }
    }

    private var embeddedTabBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(Language.get("Providers_Accounting_Title", alter: "دفتر العمولات المحاسبي"))
                    .font(AdminType.title3)
                    .foregroundColor(AdminSurface.primaryText)
                HStack(spacing: 4) {
                    Circle()
                        .fill(Color(red: 0.08, green: 0.74, blue: 0.48))
                        .frame(width: 6, height: 6)
                    Text(fin("Deck"))
                        .font(AdminType.caption2)
                        .foregroundColor(AdminSurface.secondaryText)
                }
            }
            Spacer()
            HStack(spacing: 8) {
                // Live Refresh Action Button
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    viewModel.refreshCurrent()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(AdminSurface.primary)
                        .rotationEffect(.degrees(viewModel.isRefreshing ? 360 : 0))
                        .animation(viewModel.isRefreshing ? Animation.linear(duration: 0.8).repeatForever(autoreverses: false) : .default, value: viewModel.isRefreshing)
                        .frame(width: 36, height: 36)
                        .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.3), lineWidth: 0.5)
                        )
                }
                .accessibilityLabel(Language.get("DC_Refresh", alter: "تحديث"))

                if viewModel.summary != nil {
                    Button {
                        viewModel.copyExecutiveSummary()
                    } label: {
                        Image(systemName: "doc.on.doc.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(AdminSurface.primary)
                            .frame(width: 36, height: 36)
                            .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.3), lineWidth: 0.5)
                            )
                    }
                    .accessibilityLabel(Language.get("Export", alter: "تصدير"))
                }

                Button {
                    showProviderPicker()
                } label: {
                    Image(systemName: "building.2.crop.circle")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(AdminSurface.primaryText)
                        .frame(width: 36, height: 36)
                        .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.3), lineWidth: 0.5)
                        )
                }
                .accessibilityLabel(Language.get("Switch", alter: "تغيير المزود"))
            }
        }
        .padding(.horizontal, AdminSpacing.screenMargin)
        .padding(.vertical, 8)
    }

    // MARK: - Provider identity and searchable directory

    private func showProviderPicker() {
        providerSearchText = ""
        showManualProviderIDEntry = false
        isProviderPickerPresented = true
    }

    private func selectProvider(_ provider: ProviderIdentityItem) {
        providerSearchFocused = false
        isProviderPickerPresented = false
        viewModel.selectAccount(provider)
    }

    private var providerSearchTerm: String {
        providerSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredProviderDirectory: [ProviderIdentityItem] {
        guard viewModel.directoryQuery == providerSearchTerm else { return [] }
        return viewModel.verifiedProviders
    }

    private func providerTypeTitle(_ type: String) -> String {
        switch type.lowercased() {
        case "veterinarian", "vet": return Language.get("Veterinarian", alter: "طبيب بيطري")
        case "pharmacy": return Language.get("Pharmacy", alter: "صيدلية")
        case "organization": return fin("Organization")
        case "delivery", "delivery_company": return Language.get("Delivery", alter: "توصيل")
        case "store", "shop", "marketplace": return Language.get("Store", alter: "متجر")
        case "services", "service": return Language.get("Services", alter: "خدمات")
        default: return type.isEmpty
            ? Language.get("Provider", alter: "مزود")
            : type
        }
    }

    @ViewBuilder
    private func providerAvatar(_ identity: ProviderIdentityItem, size: CGFloat) -> some View {
        let initials = String(identity.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2))
        ZStack {
            RoundedRectangle(cornerRadius: max(12, size * 0.26), style: .continuous)
                .fill(AdminSurface.primary.opacity(0.09))
            if let photo = identity.photoURL,
               let url = URL(string: photo),
               ["https", "http"].contains(url.scheme?.lowercased() ?? "") {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Text(initials)
                        .font(.system(size: size * 0.33, weight: .bold))
                        .foregroundColor(AdminSurface.primary)
                }
            } else {
                Text(initials.isEmpty ? "PP" : initials)
                    .font(.system(size: size * 0.33, weight: .bold))
                    .foregroundColor(AdminSurface.primary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: max(12, size * 0.26), style: .continuous))
        .accessibilityHidden(true)
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var accountHeader: some View {
        Button(action: showProviderPicker) {
            HStack(alignment: .center, spacing: 12) {
                if let identity = viewModel.currentIdentity {
                    providerAvatar(identity, size: 52)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(identity.name)
                            .font(.title3.bold())
                            .foregroundStyle(AdminSurface.primaryText)
                        HStack(spacing: 6) {
                            Text(providerTypeTitle(identity.providerType))
                            if identity.status.lowercased() == "approved" {
                                Image(systemName: "checkmark.seal")
                                    .accessibilityLabel(Language.get("Approved", alter: "معتمد"))
                            }
                        }
                        .font(.subheadline)
                        if let phone = identity.phone, !phone.isEmpty {
                            Text(verbatim: "\u{2066}\(phone)\u{2069}").font(.footnote)
                        }
                        if identity.status.lowercased() == "unknown" {
                            Text(verbatim: identity.id).font(.footnote.monospaced())
                        }
                    }
                    .foregroundStyle(AdminSurface.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AdminSurface.primary)
                        .accessibilityHidden(true)
                } else {
                    Label(Language.get("Providers_Accounting_PickProvider", alter: "اختيار مزود"),
                          systemImage: "magnifyingglass")
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(Language.get("Providers_Accounting_SearchByNameHint", alter: "البحث عن شريك بالاسم"))
    }

    private var providerPickerSheet: some View {
        NavigationView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Language.get("Providers_Accounting_PickProvider", alter: "اختيار مزود"))
                            .font(AdminType.title2)
                            .foregroundColor(AdminSurface.primaryText)
                        Text(Language.get("Providers_Accounting_DirectorySubtitle",
                             alter: "دليل المزودين المعتمدين وحساباتهم"))
                            .font(AdminType.caption1)
                            .foregroundColor(AdminSurface.secondaryText)
                    }
                    Spacer()
                    Button {
                        providerSearchFocused = false
                        isProviderPickerPresented = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(AdminSurface.primaryText)
                            .frame(width: 44, height: 44)
                            .background(AdminSurface.control,
                                        in: RoundedRectangle(cornerRadius: 14))
                    }
                    .accessibilityLabel(Language.get("Close", alter: "إغلاق"))
                }

                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(AdminSurface.primary)
                    TextField("", text: $providerSearchText)
                    .focused($providerSearchFocused)
                    .multilineTextAlignment(.leading)
                    .font(AdminType.body)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .background(alignment: .leading) {
                        if providerSearchText.isEmpty {
                            Text(Language.get("Providers_Accounting_SearchProviders", alter: nil))
                                .font(AdminType.body)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                    .submitLabel(.search)
                    .accessibilityLabel(Language.get("Providers_Accounting_SearchProviders", alter: "البحث عن مزود"))
                    if !providerSearchText.isEmpty {
                        Button {
                            providerSearchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(AdminSurface.secondaryText)
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(Language.get("Clear", alter: "مسح البحث"))
                    }
                }
                .padding(.leading, 14)
                .padding(.trailing, 6)
                .frame(minHeight: 52)
                .background(AdminSurface.control,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                Text(fin("DirectoryAccounts"))
                    .font(AdminType.captionBold)
                    .foregroundColor(AdminSurface.primaryText)
                    .accessibilityAddTraits(.isHeader)

                ScrollView {
                    LazyVStack(spacing: 9) {
                        ForEach(filteredProviderDirectory, id: \.accountKey) { provider in
                            providerDirectoryRow(provider)
                        }
                        directoryFooter
                    }
                    .padding(.bottom, 10)
                }

                // Manual lookup remains available for staff-authorized legacy
                // provider IDs absent from the approved application directory.
                DisclosureGroup(
                    isExpanded: $showManualProviderIDEntry,
                    content: {
                        VStack(alignment: .leading, spacing: 10) {
                            TextField(
                                Language.get("Providers_Accounting_ProviderPlaceholder",
                                             alter: "معرّف المزود"),
                                text: $viewModel.inputProviderID
                            )
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                            .font(AdminType.body)
                            .padding(12)
                            .background(AdminSurface.control,
                                        in: RoundedRectangle(cornerRadius: 12))
                            Button {
                                let id = viewModel.inputProviderID.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !id.isEmpty else { return }
                                providerSearchFocused = false
                                isProviderPickerPresented = false
                                viewModel.loadReport(for: id, resetProfile: true)
                            } label: {
                                Text(Language.get("Providers_Accounting_LoadReport", alter: "عرض دفتر المزود"))
                                    .font(AdminType.captionBold)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .foregroundColor(.white)
                                    .background(AdminSurface.primary,
                                                in: RoundedRectangle(cornerRadius: 12))
                            }
                            .disabled(viewModel.inputProviderID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        .padding(.top, 10)
                    },
                    label: {
                        Label(Language.get("Providers_Accounting_ManualLookup",
                                           alter: "بحث مباشر بمعرّف مزود"),
                              systemImage: "number")
                            .font(AdminType.captionBold)
                            .foregroundColor(AdminSurface.secondaryText)
                    }
                )
            }
            .padding(18)
            .background(AdminSurface.background.ignoresSafeArea())
            .navigationBarHidden(true)
        }
        .navigationViewStyle(.stack)
        .task(id: providerSearchTerm) {
            let term = providerSearchTerm
            if !term.isEmpty { try? await Task.sleep(nanoseconds: 300_000_000) }
            guard !Task.isCancelled, term == providerSearchTerm else { return }
            viewModel.fetchApprovedProviders(search: term)
        }
    }

    @ViewBuilder
    private var directoryFooter: some View {
        if viewModel.isLoadingProviderDirectory || viewModel.directoryQuery != providerSearchTerm {
            ProgressView(Language.get("Loading", alter: "جارٍ التحميل"))
                .frame(maxWidth: .infinity, minHeight: filteredProviderDirectory.isEmpty ? 140 : 44)
        } else if let error = viewModel.providerDirectoryError {
            VStack(spacing: 8) {
                Text(error)
                    .font(.body)
                    .foregroundStyle(AdminSurface.primaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    if viewModel.isDirectorySearchValid {
                        viewModel.fetchApprovedProviders(search: providerSearchTerm, more: viewModel.directoryCursor != nil)
                    } else {
                        providerSearchText = ""
                        providerSearchFocused = true
                    }
                } label: {
                    Text(Language.get(viewModel.isDirectorySearchValid ? "Retry" : "Clear", alter: nil))
                        .font(.body.weight(.semibold))
                        .frame(minWidth: 120, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .tint(AdminSurface.primary)
            }
            .frame(maxWidth: .infinity, minHeight: 140)
        } else if filteredProviderDirectory.isEmpty {
            VStack(spacing: 6) {
                if providerSearchTerm.isEmpty {
                    Text(fin("DirectoryEmpty"))
                } else {
                    Text(Language.get("Providers_Accounting_NoProviderMatch", alter: nil))
                    Text(Language.get("Providers_Accounting_SearchAgain", alter: nil))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .font(.body)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 140)
        } else if viewModel.directoryCursor != nil {
            Button(fin("More")) {
                viewModel.fetchApprovedProviders(search: providerSearchTerm, more: true)
            }
            .frame(minHeight: 44)
            .tint(AdminSurface.primary)
        }
    }

    private func providerDirectoryRow(_ provider: ProviderIdentityItem) -> some View {
        let selected = viewModel.currentProviderID == provider.id && viewModel.accountProfile == provider.profile && viewModel.currency == provider.currency
        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            selectProvider(provider)
        } label: {
            HStack(spacing: 12) {
                providerAvatar(provider, size: 50)
                VStack(alignment: .leading, spacing: 5) {
                    Text(provider.name)
                        .font(.headline)
                        .foregroundStyle(AdminSurface.primaryText)
                    Text(providerTypeTitle(provider.providerType))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if let phone = provider.phone, !phone.isEmpty {
                        Text(verbatim: "\u{2066}\(phone)\u{2069}")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    LedgerValueLine(title: fin("PendingBalance"),
                                    value: viewModel.formatMoney(provider.balance, currency: provider.currency))
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "chevron.forward")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundColor(AdminSurface.primary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 78, alignment: .leading)
            .background(selected ? AdminSurface.primary.opacity(0.08) : AdminSurface.surface,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(AdminSurface.primary.opacity(selected ? 0.28 : 0.06),
                                  lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityLabel("\(provider.name), \(providerTypeTitle(provider.providerType)), \(fin("PendingBalance")), \(viewModel.formatMoney(provider.balance, currency: provider.currency))")
        .accessibilityHint(Language.get("Providers_Accounting_SelectAccountHint",
                                       alter: "عرض السجل المالي لهذا المزود"))
    }

    // MARK: - Balance and sales reconciliation

    private func balanceStatement(_ summary: ProviderLedgerSummary) -> some View {
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text(fin("PendingBalance"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(viewModel.formatMoney(summary.pendingBalance, currency: summary.currency))
                    .font(.largeTitle.bold().monospacedDigit())
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            Divider()
            if dynamicTypeSize.isAccessibilitySize {
                reportBreakdown(summary)
                balanceBreakdown(summary)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 24) {
                        reportBreakdown(summary).frame(minWidth: 300)
                        balanceBreakdown(summary).frame(minWidth: 300)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        reportBreakdown(summary)
                        balanceBreakdown(summary)
                    }
                }
            }
            recordTransferAction
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: AdminRadius.card, style: .continuous))
    }

    private func reportBreakdown(_ summary: ProviderLedgerSummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            LedgerValueLine(title: fin("Gross"), value: viewModel.formatMoney(summary.totalSales, currency: summary.currency))
            LedgerValueLine(title: fin("Commission"), value: viewModel.formatMoney(summary.platformShare, currency: summary.currency))
            LedgerValueLine(title: fin("Net"), value: viewModel.formatMoney(summary.providerNet, currency: summary.currency))
            if summary.totalSales > 0 {
                let net = summary.providerRatio
                let fee = min(max(summary.platformShare / summary.totalSales, 0), 1 - net)
                GeometryReader { proxy in
                    HStack(spacing: 0) {
                        AdminSurface.primaryText.frame(width: proxy.size.width * CGFloat(net))
                        AdminSurface.secondaryText.frame(width: proxy.size.width * CGFloat(fee))
                    }
                    .clipShape(Capsule())
                }
                .frame(height: 5)
                .accessibilityHidden(true)
                Text(fin("Net") + " " + String(format: "%.1f%%", net * 100)
                    + " · " + fin("Commission") + " " + String(format: "%.1f%%", summary.effectiveTakeRate))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
            } else {
                Text(Language.get("Providers_Accounting_NoSalesSplit", alter: "لا توجد مبيعات لتحديد نسب التوزيع بعد"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func balanceBreakdown(_ summary: ProviderLedgerSummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            LedgerValueLine(title: fin("Settled"), value: viewModel.formatMoney(summary.settledBalance, currency: summary.currency))
            if summary.voidedSales > 0 {
                LedgerValueLine(title: Language.get("Voided_Sales", alter: "مبيعات ملغاة"),
                                value: viewModel.formatMoney(summary.voidedSales, currency: summary.currency))
            }
            LedgerValueLine(title: Language.get("Providers_Accounting_Entries", alter: "الحركات المالية"),
                            value: String(summary.count))
        }
    }

    // MARK: - Ledger Controls & Filter Strip

    private func ledgerControlsStrip(isRegular: Bool) -> some View {
        let tools = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(Language.get("Providers_Accounting_Entries", alter: "الحركات المالية"))
                    .font(AdminType.title3)
                    .foregroundColor(AdminSurface.primaryText)
                Spacer()
                Text("\(viewModel.filteredRecords.count)")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundColor(AdminSurface.secondaryText)
                    .monospacedDigit()
            }
            tools {
                // In-Ledger Search Field
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.subheadline)
                        .foregroundColor(AdminSurface.secondaryText)

                    TextField(Language.get("Search_In_Ledger", alter: "بحث برقم الطلب أو القيد…"), text: $viewModel.inLedgerSearchText)
                        .font(.body)
                        .foregroundColor(AdminSurface.primaryText)

                    if !viewModel.inLedgerSearchText.isEmpty {
                        Button {
                            viewModel.inLedgerSearchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.body)
                                .frame(width: 44, height: 44)
                                .foregroundColor(AdminSurface.secondaryText)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                // Sort Menu
                Menu {
                    ForEach(LedgerSortOption.allCases, id: \.self) { option in
                        Button {
                            viewModel.sortOption = option
                        } label: {
                            HStack {
                                Text(option.title)
                                if viewModel.sortOption == option {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 12, weight: .semibold))
                        Text(viewModel.sortOption.title)
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundColor(AdminSurface.primaryText)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }

            // Status Filter Chips
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(LedgerStatusFilter.allCases, id: \.self) { filter in
                        let isSelected = viewModel.selectedFilter == filter
                        let count = countForFilter(filter)

                        Button {
                            UISelectionFeedbackGenerator().selectionChanged()
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                                viewModel.selectedFilter = filter
                                viewModel.refreshCurrent()
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(filter.title)
                                if viewModel.selectedFilter == .all || isSelected {
                                    Text("\(count)").monospacedDigit()
                                }
                            }
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? AdminSurface.primary : AdminSurface.primaryText)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(isSelected ? AdminSurface.primary.opacity(0.09) : AdminSurface.control,
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 2)
                .padding(.vertical, 2)
            }
        }
    }

    private func countForFilter(_ filter: LedgerStatusFilter) -> Int {
        switch filter {
        case .all: return viewModel.records.count
        case .settled: return viewModel.records.filter { $0.status.lowercased() == "settled" }.count
        case .pending: return viewModel.records.filter { $0.status.lowercased() == "pending" }.count
        case .voided: return viewModel.records.filter { $0.status.lowercased() == "voided" }.count
        }
    }

    // MARK: - Ledger Stream Section

    private func ledgerStreamSection(isRegular: Bool) -> some View {
        let items = viewModel.filteredRecords

        return VStack(spacing: 12) {
            if items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 32))
                        .foregroundColor(AdminSurface.secondaryText.opacity(0.5))
                    Text(Language.get("No_Matching_Records", alter: "لا توجد قيود تطابق الفلتر الحالي"))
                        .font(AdminType.body)
                        .foregroundColor(AdminSurface.primaryText)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
                .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: AdminRadius.card, style: .continuous))
            } else {
                if isRegular {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(items) { record in
                            auditedLedgerCard(record: record)
                        }
                    }
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(items) { record in
                            auditedLedgerCard(record: record)
                        }
                    }
                }
            }
        }
    }

    private func auditedLedgerCard(record: PPProviderCommissionRecord) -> some View {
        let isExpanded = viewModel.expandedRecordIDs.contains(record.recordID)
        let statusColor = statusColorFor(record.status)
        let statusTitle = (record.ledgerType == "provider_refund" ? fin("RulesRefund") + " · " : "") + statusTitleFor(record.status)

        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(record.orderID.isEmpty ? record.recordID : "#\(record.orderID)")
                            .font(.headline)
                        Text(viewModel.formatDate(record.createdAt))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text(statusTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(statusColor)
                    }
                    .accessibilityElement(children: .combine)
                    Spacer(minLength: 0)
                    Button {
                        UIPasteboard.general.string = record.orderID.isEmpty ? record.recordID : record.orderID
                        viewModel.triggerToast(Language.get("Copied_To_Clipboard", alter: "تم نسخ معرّف الطلب"))
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(Language.get("Copy", alter: "نسخ"))
                    .accessibilityValue(record.orderID.isEmpty ? record.recordID : record.orderID)
                }
                Divider()
                LedgerValueLine(title: fin("Gross"), value: viewModel.formatMoney(record.grossSaleAmount, currency: record.currency))
                LedgerValueLine(title: fin(record.blended ? "RulesBlended" : "Commission") + " · " + String(format: "%.2f%%", record.commissionRate * 100),
                                value: viewModel.formatMoney(record.platformCommissionAmount, currency: record.currency))
                LedgerValueLine(title: fin("Net"), value: viewModel.formatMoney(record.providerNetAmount, currency: record.currency))
            }
            .padding(14)

            // Expandable Audit Drawer
            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    Divider()
                        .background(Color(uiColor: .ppSurfaceBorder).opacity(0.3))

                    VStack(alignment: .leading, spacing: 6) {
                        auditInfoRow(
                            label: Language.get("Ledger_Record_ID", alter: "قيد الأستاذ:"),
                            value: record.recordID
                        )

                        if !record.fulfillmentID.isEmpty {
                            auditInfoRow(
                                label: Language.get("Fulfillment_ID", alter: "رمز التجهيز:"),
                                value: record.fulfillmentID
                            )
                        }

                        auditInfoRow(label: fin("RulesVersion"), value: String(record.rulesVersion))
                        if !record.refundOf.isEmpty {
                            auditInfoRow(label: fin("RulesOriginal"), value: record.refundOf)
                        }
                        ForEach(record.commissionLines.indices, id: \.self) { index in
                            let line = record.commissionLines[index]
                            if let key = line["itemId"] as? String, let rate = line["rateBps"] as? Int {
                                let kind = (line["kind"] as? String) == "service" ? "RulesServiceID" : "RulesProductID"
                                auditInfoRow(label: fin(kind) + " · \u{2068}\(key)\u{2069}",
                                             value: PartnerCommissionTerms.percent(rate) + "%")
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 4)

                    // Action Button inside Drawer
                    Button {
                        viewModel.copyRecordSummary(record)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "doc.on.doc.fill")
                                .font(.system(size: 11))
                            Text(Language.get("Copy_Audit_Evidence", alter: "نسخ بطاقة الإثبات المحاسبي"))
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundColor(AdminSurface.primary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.vertical, 8)
                        .background(AdminSurface.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
                }
            }

            // Expansion Handle
            Button {
                viewModel.toggleExpansion(for: record.recordID)
            } label: {
                HStack(spacing: 4) {
                    Text(isExpanded ? Language.get("Less_Details", alter: "إخفاء التفاصيل") : Language.get("More_Details", alter: "تفاصيل القيد الخادم"))
                        .font(.subheadline)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
                .foregroundColor(AdminSurface.secondaryText)
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.vertical, 7)
                .background(AdminSurface.surface)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(AdminSurface.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.35), lineWidth: 0.75)
        )
    }

    private func auditInfoRow(label: String, value: String) -> some View {
        LedgerValueLine(title: label, value: value)
    }

    private func statusColorFor(_ status: String) -> Color {
        switch status.lowercased() {
        case "settled": return Color(red: 0.08, green: 0.74, blue: 0.48)
        case "pending": return Color(red: 0.96, green: 0.62, blue: 0.14)
        case "voided": return Color(red: 0.94, green: 0.28, blue: 0.34)
        default: return AdminSurface.secondaryText
        }
    }

    private func statusTitleFor(_ status: String) -> String {
        switch status.lowercased() {
        case "settled": return Language.get("Settled", alter: "مسواة")
        case "pending": return Language.get("Pending", alter: "قيد المعالجة")
        case "voided": return Language.get("Voided", alter: "ملغاة")
        default: return status
        }
    }

    // MARK: - States & Zero States

    private var zeroStateWelcomeHero: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 28, weight: .light))
                .foregroundColor(AdminSurface.primary)
                .frame(width: 55, height: 55)
                .background(AdminSurface.primary.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 17, style: .continuous))

            Text(Language.get("Providers_Accounting_WelcomeTitle", alter: "ابدأ باختيار حساب مزود"))
                .font(AdminType.title3)
                .foregroundColor(AdminSurface.primaryText)

            Text(Language.get(
                "Providers_Accounting_WelcomeSubtitle",
                alter: "اعثر على المزود بالاسم أو المعرّف لعرض مبيعاته وعمولاته وسجل التسويات المقروء من الخادم."
            ))
            .font(AdminType.body)
            .foregroundColor(AdminSurface.secondaryText)
            .fixedSize(horizontal: false, vertical: true)

            Button(action: showProviderPicker) {
                Label(Language.get("Providers_Accounting_PickProvider", alter: "البحث عن مزود"),
                      systemImage: "magnifyingglass")
                    .font(AdminType.captionBold)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .foregroundColor(.white)
                    .background(AdminSurface.primary,
                                in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(AdminSurface.surface,
                    in: RoundedRectangle(cornerRadius: AdminRadius.card, style: .continuous))
    }

    private func highlightBullet(icon: String, title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16))
                .foregroundColor(AdminSurface.primary)
                .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(AdminType.subheadlineBold)
                    .foregroundColor(AdminSurface.primaryText)
                Text(subtitle)
                    .font(AdminType.caption2)
                    .foregroundColor(AdminSurface.secondaryText)
            }
            Spacer()
        }
        .padding(10)
        .background(AdminSurface.control.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var emptyLedgerStateCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 40))
                .foregroundColor(AdminSurface.secondaryText.opacity(0.6))
            Text(Language.get("Providers_Accounting_Empty", alter: "لا توجد سجلات عمولات"))
                .font(AdminType.title3)
                .foregroundColor(AdminSurface.primaryText)
            Text(Language.get("Providers_Accounting_Empty_Subtitle", alter: "لم يتم العثور على قيود عمولة غير قابلة للتعديل لهذا المزود حتى الآن."))
                .font(AdminType.caption1)
                .foregroundColor(AdminSurface.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
        }
        .padding(.vertical, 48)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: AdminRadius.card, style: .continuous)
                .fill(AdminSurface.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AdminRadius.card, style: .continuous)
                .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.35), lineWidth: 0.75)
        )
    }

    private func errorStateCard(message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 34))
                .foregroundColor(Color(uiColor: .systemRed))
            Text(Language.get("Providers_Accounting_LoadFailed", alter: "تعذر تحميل تقرير العمولات"))
                .font(AdminType.headline)
                .foregroundColor(AdminSurface.primaryText)
            Text(message)
                .font(.body)
                .foregroundColor(AdminSurface.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)

            if viewModel.currentProviderID.isEmpty {
                if viewModel.authorized {
                    Button(action: showProviderPicker) {
                        Text(Language.get("Providers_Accounting_PickProvider", alter: nil))
                            .font(.headline)
                            .frame(minHeight: 44)
                    }
                    .tint(AdminSurface.primary)
                }
            } else {
                Button {
                    viewModel.refreshCurrent()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .bold))
                        Text(Language.get("Retry", alter: "إعادة المحاولة"))
                            .font(.headline)
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 20)
                    .frame(minHeight: 44)
                    .background(AdminSurface.primary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
        .padding(.vertical, 32)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: AdminRadius.card, style: .continuous)
                .fill(AdminSurface.surface)
        )
    }

    private var shimmerLoadingSkeleton: some View {
        ProgressView {
            Text(Language.get("Providers_Accounting_Loading", alter: "جارٍ تحميل تقرير العمولات"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 160)
    }

    // MARK: - Toast Pill

    private func floatingToastPill(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: viewModel.toastIsWarning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(viewModel.toastIsWarning ? Color.yellow : Color(red: 0.08, green: 0.74, blue: 0.48))
                .accessibilityHidden(true)
            Text(message)
                .font(AdminType.captionBold)
                .foregroundColor(.white)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(
            Capsule()
                .fill(Color.black.opacity(0.85))
                .shadow(color: Color.black.opacity(0.15), radius: 10, x: 0, y: 5)
        )
    }
}

// MARK: - Hosting Controller Bridges

@objc(AdminProviderAccountingHostingController)
public final class AdminProviderAccountingHostingController: UIViewController {
    private let initialProviderID: String?

    // Dashboard and route factory construct this controller with Objective-C +new.
    @objc public convenience init() {
        self.init(providerID: nil)
    }

    @objc public init(providerID: String?) {
        self.initialProviderID = providerID
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppBackground
        extendedLayoutIncludesOpaqueBars = true
        edgesForExtendedLayout = .all

        let accountingView = AdminProviderAccountingView(
            initialProviderID: initialProviderID,
            isEmbeddedInTab: false,
            onDismiss: { [weak self] in
                guard let self = self else {
                    PPAdminNavigationFallback.popOrDismiss()
                    return
                }
                PPAdminNavigationFallback.popOrDismiss(from: self)
            }
        )

        let host = UIHostingController(rootView: accountingView)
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


private func fin(_ key: String) -> String {
    Language.get("Fin_" + key, alter: nil)
}

struct ProviderTransferFields {
    let reference: String
    let notes: String

    init(reference: String, notes: String) {
        self.reference = reference.trimmingCharacters(in: .whitespacesAndNewlines)
        self.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    var valid: Bool {
        (1...180).contains(reference.utf16.count) && (3...700).contains(notes.utf16.count)
            && !reference.unicodeScalars.contains { $0.value < 32 || $0.value == 127 || CharacterSet.newlines.contains($0) }
            && !notes.unicodeScalars.contains { ($0.value < 32 && $0.value != 10) || $0.value == 127 }
    }
}

private struct AdminSettlementSheet: View {
    @ObservedObject var model: ProviderAccountingViewModel
    let provider: String
    let profile: String
    let name: String
    let currency: String
    let candidates: [PPProviderCommissionRecord]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var chosen = Set<String>()
    @State private var method = "bank_transfer"
    @State private var reference = ""
    @State private var notes = ""
    @State private var receipt: Data?
    @State private var mime = ""
    @State private var picking = false
    @State private var reading = false
    @State private var confirming = false
    @State private var saving = false
    @State private var frozen: [String: Any]?
    @State private var error: String?

    private var refunds: Set<String> {
        Set(candidates.filter { $0.ledgerType == "provider_refund" }.map(\.recordID))
    }
    private var saleIDs: [String] {
        candidates.filter { $0.ledgerType == "provider_sale_commission" }.map(\.recordID)
    }
    private var amount: Decimal {
        candidates.filter { chosen.contains($0.recordID) }.reduce(Decimal.zero) {
            $0 + (PartnerLedgerContract.amount($1.providerNetAmount) ?? .zero)
        }
    }
    private var total: String { model.formatMoney(NSDecimalNumber(decimal: amount).doubleValue, currency: currency) }
    private var fields: ProviderTransferFields { ProviderTransferFields(reference: reference, notes: notes) }
    private var valid: Bool {
        !reading && !saving && !chosen.isEmpty && chosen.count <= 200 && amount > 0 &&
        fields.valid && !profile.isEmpty && refunds.isSubset(of: chosen) &&
        candidates.allSatisfy { $0.profileID == profile && $0.currency == currency && $0.providerID == provider } &&
        model.canPay && model.currentProviderID == provider && model.currency == currency && model.selectedProfile == profile
    }
    private var selectedBreakdown: some View {
        let rows = candidates.filter { chosen.contains($0.recordID) }
        let gross = rows.reduce(Decimal.zero) { $0 + NSNumber(value: $1.grossSaleAmount).decimalValue }
        let fee = rows.reduce(Decimal.zero) { $0 + NSNumber(value: $1.platformCommissionAmount).decimalValue }
        return VStack(alignment: .leading, spacing: 10) {
            Text(name).font(.headline).accessibilityAddTraits(.isHeader)
            Text(fin("RecordedOnly")).font(.subheadline).foregroundStyle(.secondary)
            Divider()
            LedgerValueLine(title: fin("SalesCount"), value: String(rows.count))
            if !rows.isEmpty {
                LedgerValueLine(title: fin("Gross"),
                                value: model.formatMoney(NSDecimalNumber(decimal: gross).doubleValue, currency: currency))
                LedgerValueLine(title: fin("Commission"),
                                value: model.formatMoney(NSDecimalNumber(decimal: fee).doubleValue, currency: currency))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(fin("Chosen")).font(.subheadline).foregroundStyle(.secondary)
                Text(total).font(.title.bold().monospacedDigit()).accessibilityIdentifier("PayoutTotal")
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func saleSelection(_ row: PPProviderCommissionRecord) -> some View {
        let selected = chosen.contains(row.recordID)
        return Button {
            if selected { chosen.remove(row.recordID) }
            else if chosen.count < 200 { chosen.insert(row.recordID) }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? AdminSurface.primary : AdminSurface.secondaryText)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    if row.ledgerType == "provider_refund" {
                        Label(fin("RulesRefund"), systemImage: "lock").font(.subheadline)
                    }
                    Text(row.orderID.isEmpty ? fin("Sale") : row.orderID)
                        .font(.headline)
                    Text(model.formatDate(row.createdAt)).font(.subheadline).foregroundStyle(.secondary)
                    LedgerValueLine(title: fin("Net"), value: model.formatMoney(row.providerNetAmount, currency: currency))
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(row.ledgerType == "provider_refund")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    var body: some View {
        NavigationStack {
            List {
                Section { selectedBreakdown }
                Section(fin("Transfer")) {
                    Picker(fin("Method"), selection: $method) {
                        ForEach(["bank_transfer", "instapay", "wallet", "cash_office", "other"], id: \.self) {
                            Text(fin($0)).tag($0)
                        }
                    }
                    TextField(fin("RefHint"), text: $reference).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField(fin("Notes"), text: $notes, axis: .vertical).lineLimit(2...5)
                    if (!reference.isEmpty || !notes.isEmpty) && !fields.valid {
                        Text(fin("FieldHelp")).font(.footnote).foregroundStyle(.secondary)
                    }
                    if receipt != nil {
                        Button(fin("RemoveReceipt"), role: .destructive) { receipt = nil; mime = "" }
                    } else {
                        Button { picking = true } label: { Label(fin("Attach"), systemImage: "paperclip") }
                            .disabled(reading)
                    }
                    if reading { ProgressView().accessibilityLabel(fin("Attach")) }
                }.privacySensitive()
                Section(fin("Pending")) {
                    if !refunds.isEmpty {
                        Text(fin("RulesRefundHint")).font(AdminType.footnote)
                    }
                    Button(chosen == refunds ? fin("Select") : fin("Clear")) {
                        chosen = chosen == refunds ? refunds.union(saleIDs.prefix(max(0, 200 - refunds.count))) : refunds
                    }.disabled(refunds.count >= 200 || saleIDs.isEmpty)
                    if candidates.count > 200 { Text(fin("Limit")).font(.footnote) }
                    ForEach(candidates, id: \.recordID) { row in
                        saleSelection(row)
                    }
                }
            }
            .onAppear { chosen.formUnion(refunds) }
            .disabled(saving || frozen != nil || reading)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    if let error { Text(error).font(.footnote).accessibilityAddTraits(.isStaticText) }
                    if saving { ProgressView().accessibilityLabel(fin("Settle")) }
                    if !chosen.isEmpty {
                        LedgerValueLine(title: fin("SalesCount"), value: String(chosen.count))
                    }
                    Button { confirming = true } label: {
                        Text((frozen == nil ? fin("Settle") : fin("Retry")) + " · " + total)
                            .font(.headline.monospacedDigit())
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AdminSurface.primary)
                    .disabled(!valid)
                    .accessibilityHint(fin("RecordedOnly"))
                }.padding().background(AdminSurface.surface)
            }
            .navigationTitle(fin("Settle")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(fin("Close")) {
                        if frozen != nil { model.refreshCurrent() }
                        dismiss()
                    }.disabled(saving)
                }
            }
            .confirmationDialog(fin("Confirm"), isPresented: $confirming, titleVisibility: .visible) {
                Button(fin("Settle") + " · " + total) { commit() }
            } message: {
                Text(verbatim: [name, fin(method), fields.reference,
                                fin("SalesCount") + " · " + String(chosen.count), total,
                                fin("RecordedOnly")].joined(separator: "\n"))
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf, .jpeg, .png]) { result in
                guard case .success(let url) = result else { return }
                reading = true
                error = nil
                Task {
                    defer { reading = false }
                    guard let parsed = await Self.readReceipt(url), model.canPay, phase != .background else {
                        error = fin("InvalidReceipt"); return
                    }
                    receipt = parsed.0; mime = parsed.1
                }
            }
            .onChange(of: phase) { _, state in
                // Keep a sent request intact until the same actor receives a verified result.
                if state == .background && !saving && frozen == nil {
                    receipt = nil; mime = ""; reference = ""; notes = ""
                    model.refreshCurrent()
                    dismiss()
                } else if state == .active && !model.canPay {
                    receipt = nil; mime = ""; reference = ""; notes = ""; frozen = nil
                    dismiss()
                }
            }
        }
        .privacySensitive()
        .interactiveDismissDisabled(saving || frozen != nil)
    }

    nonisolated static func readReceipt(_ url: URL) async -> (Data, String)? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        let maximum = 2 * 1024 * 1024
        guard let data = try? file.read(upToCount: maximum + 1), data.count <= maximum else { return nil }
        if data.starts(with: [0xff, 0xd8, 0xff]) { return (data, "image/jpeg") }
        if data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) { return (data, "image/png") }
        if data.starts(with: Data("%PDF-".utf8)) { return (data, "application/pdf") }
        return nil
    }

    private func commit() {
        guard valid else { return }
        var request: [String: Any] = ["providerID": provider, "currency": currency, "ledgerEntryIds": chosen.sorted(),
            "expectedNetPayoutAmount": NSDecimalNumber(decimal: amount).doubleValue,
            "paymentMethod": method, "transferReference": fields.reference, "notes": fields.notes,
            "idempotencyKey": UUID().uuidString.lowercased()]
        if !profile.isEmpty { request["profileId"] = profile }
        if let receipt { request["receiptContentType"] = mime; request["receiptBase64"] = receipt.base64EncodedString() }
        if let frozen { request = frozen } else { frozen = request }
        saving = true; error = nil
        requestPartnerLedger("createProviderSettlementBatch", parameters: request) { @MainActor result, failure in
            saving = false
            guard model.canPay else { dismiss(); return }
            if let problem = failure as NSError?,
               problem.domain == FunctionsErrorDomain || problem.domain == "com.firebase.functions" {
                switch problem.code {
                case FunctionsErrorCode.invalidArgument.rawValue:
                    // The server rejected this input. The user can correct it before confirming again.
                    frozen = nil
                    error = fin("InvalidTransfer")
                    return
                case FunctionsErrorCode.failedPrecondition.rawValue, FunctionsErrorCode.alreadyExists.rawValue:
                    model.refreshCurrent()
                    model.triggerToast(fin("Recheck"), warning: true)
                    dismiss()
                    return
                case FunctionsErrorCode.unauthenticated.rawValue, FunctionsErrorCode.permissionDenied.rawValue:
                    model.refreshCurrent()
                    model.triggerToast(fin("Access"), warning: true)
                    dismiss()
                    return
                default: break
                }
            }
            guard failure == nil, result?["ok"] as? Bool == true,
                  let id = result?["settlementId"] as? String, !id.isEmpty,
                  let entry = result?["settlement"] as? [String: Any],
                  let confirmed = ProviderPayoutRecord(entry, provider: provider, profile: profile),
                  confirmed.id == id, confirmed.currency == currency, confirmed.entryCount == chosen.count,
                  confirmed.reference == fields.reference, confirmed.method == method,
                  PartnerLedgerContract.amount(confirmed.net) == amount,
                  let ids = entry["ledgerEntryIds"] as? [String], ids.count == chosen.count, Set(ids) == chosen else {
                // An uncertain outcome must retain the exact key, selection, receipt and amount.
                error = fin("Uncertain")
                return
            }
            frozen = nil; receipt = nil
            model.triggerToast(fin("Success"))
            model.refreshCurrent()
            model.fetchApprovedProviders()
            dismiss()
        }
    }
}

// MARK: - Partner commissions. Amounts on this boundary are integer basis points.

struct PartnerCommissionTerms: Equatable, Sendable {
    let version: Int
    let defaultBps: Int?
    let products: [String: Int]
    let services: [String: Int]

    static func percent(_ bps: Int) -> String {
        let whole = String(bps / 100)
        let hundredths = bps % 100
        guard hundredths != 0 else { return whole }
        return whole + "." + (hundredths.isMultiple(of: 10)
            ? String(hundredths / 10) : String(format: "%02d", hundredths))
    }

    // Do not use a binary floating point conversion or a formatter that accepts a numeric prefix.
    static func bps(_ input: String) -> Int? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        var whole = 0, fraction = 0, places = 0, digits = 0
        var decimal = false
        for scalar in text.unicodeScalars {
            let digit: Int
            switch scalar.value {
            case 48...57: digit = Int(scalar.value) - 48
            case 0x660...0x669: digit = Int(scalar.value) - 0x660
            case 0x6F0...0x6F9: digit = Int(scalar.value) - 0x6F0
            case 46, 44, 0x66B:
                guard !decimal, digits > 0 else { return nil }
                decimal = true
                continue
            default: return nil
            }
            if decimal {
                places += 1
                guard places <= 2 else { return nil }
                fraction = fraction * 10 + digit
            } else {
                digits += 1
                guard digits <= 3 else { return nil }
                whole = whole * 10 + digit
            }
        }
        guard digits > 0, !decimal || places > 0 else { return nil }
        let result = whole * 100 + (places == 1 ? fraction * 10 : fraction)
        return result <= 10_000 ? result : nil
    }

    static func validID(_ id: String) -> Bool {
        (1...128).contains(id.utf16.count) && id == id.trimmingCharacters(in: .whitespacesAndNewlines)
            && ![".", "..", "__proto__", "constructor", "prototype"].contains(id)
            && !(id.utf16.count >= 4 && id.hasPrefix("__") && id.hasSuffix("__"))
            && !id.contains("/") && !id.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    static func decode(_ raw: Any?) -> Self? {
        func number(_ value: Any?, upper: Int = 10_000) -> Int? {
            guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                  n.doubleValue.isFinite, (0...upper).contains(n.intValue),
                  n.doubleValue == Double(n.intValue) else { return nil }
            return n.intValue
        }
        func map(_ value: Any?) -> [String: Int]? {
            guard let dict = value as? [String: Any], dict.count <= 50 else { return nil }
            var result = [String: Int]()
            for (key, rawRate) in dict {
                guard validID(key), let rate = number(rawRate) else { return nil }
                result[key] = rate
            }
            return result
        }
        guard let data = raw as? [String: Any],
              let version = number(data["version"], upper: 9_007_199_254_740_990),
              let products = map(data["products"]), let services = map(data["services"]),
              data["defaultBps"] is NSNull || number(data["defaultBps"]) != nil else { return nil }
        return Self(version: version, defaultBps: number(data["defaultBps"]), products: products, services: services)
    }

    func command(profile: String, reason: String, commandID: String) -> [String: Any] {
        var payload: [String: Any] = ["profileId": profile, "expectedVersion": version,
            "commandId": commandID, "reason": reason, "products": products, "services": services,
            "defaultBps": NSNull()]
        if let defaultBps { payload["defaultBps"] = defaultBps }
        return payload
    }

    func confirms(_ saved: Self) -> Bool {
        saved.version == version + 1 && saved.defaultBps == defaultBps &&
        saved.products == products && saved.services == services
    }
}

struct PartnerCommissionLine: Identifiable, Equatable {
    let id = UUID()
    var key = ""
    var rate = ""

    static func lines(_ map: [String: Int]) -> [Self] {
        map.sorted { $0.key < $1.key }.map { Self(key: $0.key, rate: PartnerCommissionTerms.percent($0.value)) }
    }

    static func values(_ lines: [Self]) -> [String: Int]? {
        guard lines.count <= 50 else { return nil }
        var result = [String: Int]()
        for row in lines {
            guard PartnerCommissionTerms.validID(row.key), result[row.key] == nil,
                  let bps = PartnerCommissionTerms.bps(row.rate) else { return nil }
            result[row.key] = bps
        }
        return result
    }
}

@MainActor
private struct PartnerCommissionEditor: View {
    typealias Terms = PartnerCommissionTerms
    typealias Line = PartnerCommissionLine

    let profile: String
    let actor: String
    let partnerName: String
    let providerType: String
    let terms: Terms
    let planBps: Int?
    let refresh: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var authListener: AuthStateDidChangeListenerHandle?
    @State private var inherits: Bool
    @State private var rate: String
    @State private var products: [Line]
    @State private var services: [Line]
    @State private var reason = ""
    @State private var verifying = false
    @State private var frozenID: String?
    @State private var saving = false
    @State private var error: String?
    @State private var conflict = false
    @State private var saved = false
    @State private var discard = false
    @AccessibilityFocusState private var announce: Bool

    init(profile: String, actor: String, partnerName: String, providerType: String, terms: Terms, planBps: Int?, refresh: @escaping () -> Void) {
        self.profile = profile
        self.actor = actor
        self.partnerName = partnerName
        self.providerType = providerType
        self.terms = terms
        self.planBps = planBps
        self.refresh = refresh
        _inherits = State(initialValue: terms.defaultBps == nil)
        _rate = State(initialValue: terms.defaultBps.map(Terms.percent) ?? "")
        _products = State(initialValue: Line.lines(terms.products))
        _services = State(initialValue: Line.lines(terms.services))
    }

    private var draft: Terms? {
        guard inherits || Terms.bps(rate) != nil, let items = Line.values(products),
              let jobs = Line.values(services) else { return nil }
        return Terms(version: terms.version, defaultBps: inherits ? nil : Terms.bps(rate), products: items, services: jobs)
    }
    private var trimmed: String { reason.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var dirty: Bool { draft != terms || !trimmed.isEmpty }
    private var canSubmit: Bool {
        draft != nil && draft != terms && (3...500).contains(trimmed.utf16.count)
            && !trimmed.unicodeScalars.contains { $0.value < 32 } && !saving && !conflict && !saved
    }
    private var authorized: Bool {
        Auth.auth().currentUser?.uid == actor && PPProviderService.canManagePartnerPayments
    }
    private func text(_ value: Int?) -> String {
        guard let value else {
            guard let planBps else { return fin("RulesPlan") }
            return fin("RulesPlan") + " · \u{2066}\(Terms.percent(planBps))%\u{2069}"
        }
        return "\u{2066}\(Terms.percent(value))%\u{2069}"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(verbatim: partnerName).font(AdminType.title3).accessibilityAddTraits(.isHeader)
                    if partnerName != profile {
                        Text(verbatim: "\u{2068}\(profile)\u{2069}").font(AdminType.footnote)
                            .foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    Text(fin("RulesPolicy")).font(AdminType.callout).fixedSize(horizontal: false, vertical: true)
                }
                if saved {
                    Section {
                        Label(fin("RulesSaved"), systemImage: "checkmark.circle")
                            .accessibilityFocused($announce)
                    }
                } else if verifying, let draft {
                    comparison(draft)
                } else {
                    fields
                }
            }
            .id(saved ? "saved" : verifying ? "review" : "edit")
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) { if !saved { actionBar } }
            .navigationTitle(fin(verifying && !saved ? "RulesReview" : "RulesTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(fin("Close")) {
                        if saved || !dirty || conflict { close() } else { discard = true }
                    }.disabled(saving)
                }
                if verifying && !saved && frozenID == nil && !conflict {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(fin("RulesEdit")) { verifying = false; error = nil }.disabled(saving)
                    }
                }
            }
            .confirmationDialog(fin(frozenID == nil ? "RulesDiscard" : "RulesUncertain"),
                                isPresented: $discard, titleVisibility: .visible) {
                Button(fin(frozenID == nil ? "RulesDiscardAction" : "RulesLeave"), role: .destructive) { close() }
            }
        }
        .privacySensitive()
        .tint(AdminSurface.primary)
        .interactiveDismissDisabled(!saved && (dirty || saving))
        .onAppear {
            guard authorized else { close(); return }
            authListener = Auth.auth().addStateDidChangeListener { _, user in
                let uid = user?.uid
                Task { @MainActor in if uid != actor { close() } }
            }
        }
        .onDisappear {
            if let authListener { Auth.auth().removeStateDidChangeListener(authListener) }
            authListener = nil
        }
        .onChange(of: scene) { _, phase in if phase == .active && !authorized { close() } }
    }

    @ViewBuilder private var fields: some View {
        Section {
            Toggle(text(nil), isOn: $inherits)
            if !inherits { input($rate) }
        } header: { Text(fin("RulesDefault")) }
          footer: { Text(fin("RulesPercentHint")) }
        if ["marketplace", "pharmacy"].contains(providerType) || !terms.products.isEmpty {
            overrides($products, title: fin("RulesProducts"), add: fin("RulesAddProduct"), keyLabel: fin("RulesProductID"))
        }
        if providerType == "service" || !terms.services.isEmpty {
            overrides($services, title: fin("RulesServices"), add: fin("RulesAddService"), keyLabel: fin("RulesServiceID"))
        }
        Section {
            TextField(fin("RulesReason"), text: $reason, axis: .vertical).lineLimit(2...6)
                .onChange(of: reason) { _, value in
                    let clean = value.unicodeScalars.map { $0.value < 32 ? " " : String($0) }.joined()
                    if clean != value { reason = clean }
                }
        } footer: {
            Text(fin("RulesReasonHint") + " · \u{2066}\(trimmed.utf16.count)/500\u{2069}")
                .foregroundStyle(trimmed.utf16.count > 500 ? AdminSurface.crimson : AdminSurface.secondaryText)
        }
    }

    private func input(_ field: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField(fin("RulesRate"), text: field).keyboardType(.decimalPad)
                .accessibilityLabel(fin("RulesRate")).frame(minHeight: 44)
            if let bps = Terms.bps(field.wrappedValue) {
                Text(fin("RulesPlatform") + " " + text(bps) + " · " + fin("RulesPartner") + " " + text(10_000 - bps))
                    .font(AdminType.footnote).foregroundStyle(.secondary)
            } else if !field.wrappedValue.isEmpty {
                Text(fin("RulesPercentHint")).font(AdminType.footnote).foregroundStyle(AdminSurface.crimson)
            }
        }
    }

    private func overrides(_ rows: Binding<[Line]>, title: String, add: String, keyLabel: String) -> some View {
        let counts = Dictionary(grouping: rows.wrappedValue, by: \.key).mapValues(\.count)
        return Section {
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 4) {
                    TextField(keyLabel, text: row.key).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityLabel(keyLabel).frame(minHeight: 44)
                    if !row.wrappedValue.key.isEmpty && (!Terms.validID(row.wrappedValue.key) || counts[row.wrappedValue.key] != 1) {
                        Text(fin("RulesIDHint")).font(AdminType.footnote).foregroundStyle(AdminSurface.crimson)
                    }
                    input(row.rate)
                    Button(fin("RulesRemove"), role: .destructive) {
                        let id = row.wrappedValue.id
                        rows.wrappedValue.removeAll { $0.id == id }
                    }
                    .accessibilityLabel(fin("RulesRemove") + " " + keyLabel + " " + row.wrappedValue.key)
                    .buttonStyle(.borderless).frame(minHeight: 44)
                }
            }
            Button(add) { rows.wrappedValue.append(Line()) }
                .frame(minHeight: 44).disabled(rows.wrappedValue.count >= 50)
        } header: { Text(title + " · \u{2066}\(rows.wrappedValue.count)/50\u{2069}") }
    }

    private func change(_ title: String, before: String, after: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: title).font(AdminType.headline)
            Text(fin("RulesBefore") + " " + before).foregroundStyle(.secondary)
            Text(fin("RulesAfter") + " " + after).font(AdminType.body)
        }.fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine)
    }

    @ViewBuilder private func changes(_ title: String, from old: [String: Int], to next: [String: Int]) -> some View {
        let keys = Set(old.keys).union(next.keys).filter { old[$0] != next[$0] }.sorted()
        if !keys.isEmpty {
            Section(title) {
                ForEach(keys, id: \.self) { key in
                    change("\u{2068}\(key)\u{2069}",
                           before: old[key] == nil ? fin("RulesInherited") : text(old[key]),
                           after: next[key] == nil ? fin("RulesInherited") : text(next[key]))
                }
            }
        }
    }

    @ViewBuilder private func comparison(_ draft: Terms) -> some View {
        Section {
            change(fin("RulesDefault"), before: text(terms.defaultBps), after: text(draft.defaultBps))
        }
        changes(fin("RulesProducts"), from: terms.products, to: draft.products)
        changes(fin("RulesServices"), from: terms.services, to: draft.services)
        Section(fin("RulesReason")) { Text(verbatim: trimmed) }
    }

    private var actionBar: some View {
        VStack(spacing: 8) {
            if let error {
                Text(verbatim: error).font(AdminType.footnote).fixedSize(horizontal: false, vertical: true)
                    .accessibilityFocused($announce)
            }
            if saving {
                ProgressView(fin("RulesSaving")).frame(minHeight: 48)
            } else {
                Button {
                    if conflict { close() }
                    else if verifying { submit() }
                    else { error = nil; verifying = true }
                } label: {
                    Text(fin(conflict ? "RulesRefresh" : frozenID != nil ? "RulesRetry" : verifying ? "RulesSave" : "RulesReview"))
                        .font(AdminType.headline).frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityIdentifier("admin.partner.commission.primary")
                .buttonStyle(.borderedProminent).disabled(!conflict && !canSubmit)
            }
        }.padding(.horizontal, 16).padding(.vertical, 8).background(AdminSurface.surface)
    }

    private func close() {
        if !saved { refresh() }
        dismiss()
    }

    private func submit() {
        guard authorized else { close(); return }
        guard verifying, canSubmit, let draft else { return }
        let id = frozenID ?? UUID().uuidString.lowercased()
        frozenID = id
        saving = true
        error = nil
        let payload = draft.command(profile: profile, reason: trimmed, commandID: id)
        PPProviderService.shared().saveCommissionRules(payload, actorUID: actor) { result, failure in
            let accepted = failure == nil && result?["ok"] as? Bool == true &&
                Terms.decode(result?["commissionRules"]).map { confirmed in draft.confirms(confirmed) } == true
            let problem = failure as NSError?
            DispatchQueue.main.async {
                guard frozenID == id else { return }
                saving = false
                guard authorized else { close(); return }
                if let failure = problem, failure.domain == FunctionsErrorDomain {
                    switch failure.code {
                    case FunctionsErrorCode.permissionDenied.rawValue, FunctionsErrorCode.unauthenticated.rawValue:
                        close()
                        return
                    case FunctionsErrorCode.aborted.rawValue, FunctionsErrorCode.alreadyExists.rawValue,
                         FunctionsErrorCode.failedPrecondition.rawValue, FunctionsErrorCode.notFound.rawValue:
                        conflict = true
                        error = fin("RulesConflict")
                        announce = true
                        return
                    case FunctionsErrorCode.invalidArgument.rawValue:
                        frozenID = nil
                        verifying = false
                        error = fin("RulesInvalid")
                        announce = true
                        return
                    default: break
                    }
                }
                guard accepted else {
                    error = fin("RulesUncertain")
                    announce = true
                    return
                }
                frozenID = nil
                refresh()
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { saved = true }
                announce = true
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
        }
    }
}

enum PartnerTermPayment {
    /// A malformed paid term must not become a free term.
    static func due(action: String, plan: [String: Any]) -> Decimal? {
        guard ["create", "change_plan", "renew"].contains(action) else { return .zero }
        if plan["costType"] as? String == "percentage" { return .zero }
        guard plan["costType"] as? String == "price",
              let price = PartnerLedgerContract.amount(plan["priceAmount"]),
              price >= 0, price <= 1_000_000_000,
              let currency = plan["currency"] as? String, currency.utf8.count == 3,
              currency.utf8.allSatisfy({ (65...90).contains($0) }) else { return nil }
        return price
    }
}

@objc(PPFinanceNavigation)
final class PPFinanceNavigation: NSObject {
    @MainActor @objc(amountDue:plan:)
    static func amountDue(_ action: String, plan: [String: Any]) -> NSDecimalNumber? {
        guard let value = PartnerTermPayment.due(action: action, plan: plan) else { return nil }
        return NSDecimalNumber(decimal: value)
    }

    @MainActor @objc(accessLines:)
    static func accessLines(_ plan: [String: Any]) -> [String] {
        guard let controls = plan["localizedFeatures"] as? [[String: Any]] else { return [] }
        return PartnerPlanControl.allCases.compactMap { control in
            guard let item = controls.first(where: { $0["featureKey"] as? String == control.rawValue }),
                  let enabled = item["enabled"] as? Bool else { return nil }
            let limit = item["limitValue"] as? String ?? ""
            let value: String
            if !enabled { value = fin("AccessOff") }
            else if !control.allowsLimit { value = fin("Enabled") }
            else if limit.isEmpty { value = fin("AccessUncapped") }
            else { value = "\u{2066}" + limit + "\u{2069}" }
            return control.title + " · " + value
        }
    }

    @MainActor @objc(planPercent:)
    static func planPercent(_ text: String) -> NSNumber? {
        guard let bps = PartnerCommissionTerms.bps(text) else { return nil }
        return NSNumber(value: Double(bps) / 100)
    }

    @MainActor @objc(commission:actor:refresh:)
    static func commission(_ partner: [String: Any], actor: String, refresh: @escaping () -> Void) -> UIViewController? {
        guard let profile = partner["profileId"] as? String, !profile.isEmpty,
              PPProviderService.canManagePartnerPayments, Auth.auth().currentUser?.uid == actor,
              let terms = PartnerCommissionTerms.decode(partner["commissionRules"]) else { return nil }
        let name = partner["displayName"] as? String ?? ""
        let subscription = partner["subscription"] as? [String: Any]
        let plan = subscription?["planSnapshot"] as? [String: Any]
        let planBps = (plan?["platformCommissionRate"] as? NSNumber).flatMap { rate -> Int? in
            guard CFGetTypeID(rate) != CFBooleanGetTypeID() else { return nil }
            return PartnerCommissionTerms.bps(rate.stringValue)
        }
        let sheet = PartnerCommissionEditor(profile: profile, actor: actor, partnerName: name.isEmpty ? profile : name,
                                            providerType: partner["providerType"] as? String ?? "", terms: terms,
                                            planBps: planBps, refresh: refresh)
            .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
            .environment(\.locale, Locale(identifier: Language.isRTL() ? "ar_QA" : "en_QA"))
        return UIHostingController(rootView: sheet)
    }

    @MainActor @objc(accounting:profile:)
    static func accounting(_ owner: String, profile: String) -> UIViewController {
        UIHostingController(rootView: AdminProviderAccountingView(initialProviderID: owner, initialProfile: profile))
    }

    @MainActor @objc(dossier:)
    static func dossier(_ profile: String) -> UIViewController {
        UIHostingController(rootView: PPPartnerFile(initialID: profile))
    }
}

private struct PPPartnerFile: View {
    @Environment(\.dismiss) private var dismiss
    let initialID: String
    var body: some View {
        AdminProvidersView(initialTab: .applications, initialApplicationID: initialID) { dismiss() }
    }
}

private struct AdminLedgerExport: Identifiable {
    let id = UUID()
    let data: Data
    let fileName: String
    let pdf: Bool
}
private struct AdminLedgerShare: UIViewControllerRepresentable {
    let export: AdminLedgerExport
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let provider = NSItemProvider()
        provider.suggestedName = export.fileName
        let data = export.data
        provider.registerDataRepresentation(forTypeIdentifier: (export.pdf ? UTType.pdf : UTType.commaSeparatedText).identifier,
                                            visibility: .all) { done in done(data, nil); return nil }
        return UIActivityViewController(activityItemsConfiguration: UIActivityItemsConfiguration(itemProviders: [provider]))
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}


@objc(PPPlanFeatureEditor)
final class PPPlanFeatureEditor: NSObject {
    @MainActor @objc(editor:save:)
    static func editor(_ features: [[String: Any]], save: @escaping ([[String: Any]]) -> Void) -> UIViewController {
        let original = features.map(PlanFeatureDraft.init)
        let editor = FeatureForm(rows: original, original: original, save: save)
            .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        return UIHostingController(rootView: editor)
    }
}

enum PartnerPlanControl: String, CaseIterable, Identifiable {
    case branches, products, publishing, services
    var id: String { rawValue }
    var allowsLimit: Bool { self == .branches || self == .products }
    var title: String { fin("Access_" + rawValue) }
    var detail: String { fin("AccessHint_" + rawValue) }

    func draft() -> PlanFeatureDraft {
        func title(_ language: String) -> String {
            guard let path = Bundle.main.path(forResource: language, ofType: "lproj"),
                  let bundle = Bundle(path: path) else { return "" }
            return bundle.localizedString(forKey: "Fin_Access_" + rawValue, value: "", table: nil)
        }
        return PlanFeatureDraft(["featureKey": rawValue, "enabled": true,
                                 "title": ["en": title("en"), "ar": title("ar")]])
    }

    static func quota(_ raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return "" }
        guard text.utf16.count <= 5 else { return nil }
        var value = 0
        for scalar in text.unicodeScalars {
            value *= 10
            switch scalar.value {
            case 48...57: value += Int(scalar.value) - 48
            case 0x660...0x669: value += Int(scalar.value) - 0x660
            case 0x6F0...0x6F9: value += Int(scalar.value) - 0x6F0
            default: return nil
            }
        }
        return (1...10_000).contains(value) ? String(value) : nil
    }
}

struct PlanFeatureDraft: Identifiable {
    let control: PartnerPlanControl?
    let id: String
    let originalOrder: Int?
    var key: String
    var enabled: Bool
    var english: String
    var arabic: String
    var detailEN: String
    var detailAR: String
    var limit: String

    init(_ record: [String: Any]) {
        let title = record["title"] as? [String: String]
        let description = record["description"] as? [String: String]
        id = record["featureId"] as? String ?? UUID().uuidString.lowercased()
        originalOrder = record["sortOrder"] as? Int
        let rawKey = record["featureKey"] as? String ?? ""
        key = rawKey
        control = PartnerPlanControl(rawValue: rawKey)
        enabled = record["enabled"] as? Bool ?? true
        english = title?["en"] ?? ""
        arabic = title?["ar"] ?? ""
        detailEN = description?["en"] ?? ""
        detailAR = description?["ar"] ?? ""
        limit = record["limitValue"] as? String ?? ""
    }

    var trimmedKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }
    var proposedLimit: String {
        guard let control else { return limit }
        guard enabled && control.allowsLimit else { return "" }
        return PartnerPlanControl.quota(limit) ?? limit
    }
    var validLimit: Bool {
        guard let control else { return limit.utf16.count <= 128 }
        return !enabled || !control.allowsLimit || PartnerPlanControl.quota(limit) != nil
    }
    var reservedKey: Bool { control == nil && PartnerPlanControl(rawValue: trimmedKey.lowercased()) != nil }
    var valid: Bool {
        !id.isEmpty && (1...80).contains(trimmedKey.utf16.count) && !reservedKey && validLimit &&
        [english, arabic].allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } &&
        [english, arabic, detailEN, detailAR].allSatisfy { $0.utf16.count <= 160 }
    }

    func payload(at position: Int) -> [String: Any] {
        ["featureId": id, "featureKey": trimmedKey, "enabled": enabled, "sortOrder": position,
         "title": ["en": english, "ar": arabic], "description": ["en": detailEN, "ar": detailAR],
         "limitValue": proposedLimit]
    }
}

private struct FeatureForm: View {
    @State var rows: [PlanFeatureDraft]
    let original: [PlanFeatureDraft]
    let save: ([[String: Any]]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var confirming = false
    @State private var saving = false

    private var valid: Bool {
        rows.count <= 20 && rows.allSatisfy(\.valid) && Set(rows.map(\.trimmedKey)).count == rows.count
    }

    private var addBenefit: some View {
        Menu {
            ForEach(PartnerPlanControl.allCases) { rule in
                Button(rule.title) { rows.append(rule.draft()) }
                    .disabled(rows.contains { $0.trimmedKey == rule.rawValue })
            }
            Divider()
            Button(fin("AccessCustom")) { rows.append(PlanFeatureDraft([:])) }
        } label: {
            Label(fin("AddFeature"), systemImage: "plus").frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(fin("AccessDefaults"))
                    Text(fin("Locked")).font(.subheadline).foregroundStyle(.secondary)
                    if rows.count < 20 { addBenefit }
                    if !valid { Text(fin("FeatureHelp")).font(.footnote) }
                }
                ForEach($rows) { $row in
                    FeatureEditorRow(row: $row) {
                        let id = row.id
                        rows.removeAll { $0.id == id }
                    }
                }
            }
            .navigationTitle(fin("Features"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(fin("Close")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Language.get("Service_Workspace_Review", alter: nil)) { confirming = true }
                        .disabled(!valid || saving)
                }
            }
            .navigationDestination(isPresented: $confirming) {
                FeatureReview(original: original, proposed: rows) {
                    guard valid, !saving else { return }
                    saving = true
                    let pending = rows.enumerated().map { $0.element.payload(at: $0.offset) }
                    dismiss()
                    save(pending)
                }
                .disabled(!valid || saving)
            }
        }
        .tint(AdminSurface.primary)
    }
}

private struct FeatureEditorRow: View {
    @Binding var row: PlanFeatureDraft
    let remove: () -> Void

    @ViewBuilder private var labels: some View {
        TextField(fin("NameEN"), text: $row.english)
            .environment(\.layoutDirection, .leftToRight)
        TextField(fin("NameAR"), text: $row.arabic)
            .environment(\.layoutDirection, .rightToLeft)
        TextField(fin("DescriptionEN"), text: $row.detailEN, axis: .vertical)
            .environment(\.layoutDirection, .leftToRight)
        TextField(fin("DescriptionAR"), text: $row.detailAR, axis: .vertical)
            .environment(\.layoutDirection, .rightToLeft)
    }

    var body: some View {
        Section {
            if let rule = row.control {
                Toggle(rule.title, isOn: $row.enabled).font(.headline)
                Text(rule.detail).font(.subheadline).foregroundStyle(.secondary)
                if rule.allowsLimit && row.enabled {
                    TextField(fin("AccessLimit"), text: $row.limit)
                        .keyboardType(.numberPad).monospacedDigit()
                        .accessibilityLabel(rule.title + " · " + fin("AccessLimit"))
                    Text(fin(row.validLimit ? "AccessNoCap" : "AccessInvalid"))
                        .font(.footnote).foregroundStyle(row.validLimit ? Color.secondary : Color.red)
                }
                DisclosureGroup(fin("AccessLabels")) { labels }
                Button(fin("AccessRestore"), role: .destructive, action: remove)
                    .accessibilityHint(fin("AccessDefaults"))
            } else {
                Toggle(fin("Enabled"), isOn: $row.enabled)
                TextField(fin("FeatureKey"), text: $row.key)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .environment(\.layoutDirection, .leftToRight)
                if row.reservedKey { Text(fin("AccessReserved")).font(.footnote).foregroundStyle(.red) }
                labels
                TextField(fin("FeatureLimit"), text: $row.limit)
                Button(fin("Remove"), role: .destructive, action: remove)
            }
        }
    }
}

private struct FeatureReview: View {
    let original: [PlanFeatureDraft]
    let proposed: [PlanFeatureDraft]
    let confirm: () -> Void

    private struct Field: Identifiable {
        let id: String
        let before: String
        let after: String
    }

    private struct Change: Identifiable {
        let id: String
        let title: String
        let fields: [Field]
    }

    // Match by document ID so a renamed key remains a single edit.
    private var changes: [Change] {
        let removed = original.filter { old in !proposed.contains { $0.id == old.id } }
        return (proposed + removed).compactMap { row -> Change? in
            let old = original.first { $0.id == row.id }
            let new = proposed.first { $0.id == row.id }
            var fields: [Field] = []
            func compare(_ key: String, _ before: String?, _ after: String?) {
                let lhs = before ?? ""
                let rhs = after ?? ""
                guard lhs != rhs else { return }
                fields.append(Field(id: key, before: lhs, after: rhs))
            }
            func availability(_ item: PlanFeatureDraft) -> String {
                item.enabled ? fin("Enabled") : Language.get("Disabled", alter: nil)
            }
            compare("Enabled", old.map(availability), new.map(availability))
            compare("FeatureKey", old?.key, new?.trimmedKey)
            compare("FeatureLimit", old?.limit, new?.proposedLimit)
            if let order = old?.originalOrder, let position = proposed.firstIndex(where: { $0.id == row.id }) {
                compare("Position", String(order), String(position))
            }
            compare("NameAR", old?.arabic, new?.arabic)
            compare("NameEN", old?.english, new?.english)
            compare("DescriptionAR", old?.detailAR, new?.detailAR)
            compare("DescriptionEN", old?.detailEN, new?.detailEN)
            guard !fields.isEmpty else { return nil }
            let name = Language.isRTL() ? row.arabic : row.english
            let heading = name.isEmpty ? row.trimmedKey : name
            let kind = old == nil ? "Options_Already_Added" : new == nil ? "LivePet_Status_Removed" : "RoleRank_Modified_Badge"
            let title = heading + " · " + Language.get(kind, alter: nil)
            return Change(id: row.id, title: title, fields: fields)
        }
    }

    private func value(_ key: String, _ text: String) -> String {
        let display = text.isEmpty ? Language.get("None", alter: nil) : text
        return Language.get(key, alter: nil) + " · \u{2068}" + display + "\u{2069}"
    }

    var body: some View {
        let edits = changes
        List {
            Section {
                Text(fin("ConfirmFeatures")).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Text(fin("AccessDefaults")).font(.subheadline)
                Text(fin("Locked")).font(.subheadline).foregroundStyle(.secondary)
                if edits.isEmpty {
                    Text(Language.get("NoChangesMade", alter: nil)).foregroundStyle(.secondary)
                }
            }
            ForEach(edits) { change in
                Section {
                    ForEach(change.fields) { field in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(field.id == "Position" ? Language.get("Position", alter: nil) : fin(field.id))
                                .font(.footnote).foregroundStyle(.secondary)
                            Text(verbatim: value("Audit_Before", field.before)).foregroundStyle(.secondary)
                            Text(verbatim: value("Audit_After", field.after)).fontWeight(.semibold)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .combine)
                    }
                } header: {
                    Text(verbatim: change.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .textCase(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            Section {
                Button(action: confirm) {
                    Text(fin("Save")).font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
        }
        .navigationTitle(fin("Features"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
