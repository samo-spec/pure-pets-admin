//
// LedgerStatement.swift
// PurePetsAdmin
//

import Foundation
import Combine
import FirebaseAuth
@preconcurrency import FirebaseFirestore

func ledgerText(_ key: String) -> String {
    Language.get("Accounting_" + key, alter: nil)
}

enum LedgerPeriod: String, CaseIterable, Identifiable {
    case today, week, month, quarter, all
    var id: String { rawValue }
    var title: String {
        switch self {
        case .today: ledgerText("Period_Today")
        case .week: ledgerText("Period_ThisWeek")
        case .month: ledgerText("Period_ThisMonth")
        case .quarter: ledgerText("Period_ThisQuarter")
        case .all: ledgerText("Period_AllTime")
        }
    }
}

enum LedgerMode: String, CaseIterable, Identifiable {
    case ledger = "Journal", expenses = "Expenses", analysis = "Analysis"
    var id: String { rawValue }
    var title: String { ledgerText(rawValue) }
}

enum LedgerFormat {
    static var locale: Locale { Locale(identifier: Language.isRTL() ? "ar_QA" : "en_QA") }
    static func decimal(_ amount: Double, places: Int = 2) -> String {
        amount.formatted(.number.locale(locale).precision(.fractionLength(places)))
    }

    static func money(_ amount: Double, currency: String) -> String {
        "\u{2066}\(decimal(amount)) \u{2069}\(currency)"
    }

    static func date(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale))
    }

    static func normalized(_ value: String) -> String {
        var result = ""
        for c in value {
            if let digit = c.wholeNumberValue, c.isNumber, digit < 10 {
                result += String(digit)
            } else if c == "٫" || c == "," {
                result.append(".")
            } else {
                result.append(c)
            }
        }
        return result.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // Never reinterpret grouped or ambiguous financial input as a different amount.
    static func amount(_ text: String) -> Double? {
        let raw = normalized(text)
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard !raw.isEmpty, parts.count <= 2,
              parts[0].count <= 12, parts.count == 1 || (1...2).contains(parts[1].count),
              raw.allSatisfy({ ($0.isASCII && $0.isNumber) || $0 == "." }),
              let amount = Double(raw), amount.isFinite, amount > 0 else { return nil }
        return amount
    }
}

enum LedgerCategory {
    static let choices = ["salary", "rent", "supplies", "utilities", "marketing", "logistics",
                          "medical", "maintenance", "inventory", "other"]
    static func key(_ raw: String) -> String {
        switch raw.lowercased() {
        case "salaries": "salary"
        case "office_expenses": "supplies"
        case "transportation": "logistics"
        case "equipment": "inventory"
        case "": "other"
        default: raw.lowercased()
        }
    }
    static func label(_ id: String, fallback: String? = nil) -> String {
        if id == "legacy" { return ledgerText("Legacy") }
        if choices.contains(id) { return ledgerText("Cat_" + id) }
        if let fallback, !fallback.isEmpty { return fallback }
        return id.replacingOccurrences(of: "_", with: " ")
    }
}

struct LedgerScope: Equatable {
    let staff: String
    let branch: String
    let name: String
    let read: Bool
    let create: Bool
    let void: Bool
    let export: Bool

    @MainActor static func current(for session: AdminSession) -> LedgerScope? {
        guard let user = Auth.auth().currentUser, user.uid == session.uid,
              let staff = PPStaffAuth.shared().cachedCurrentStaff,
              staff.uid == user.uid, staff.isActive() else { return nil }
        let context = PPBranchContextManager.shared()
        let raw = context.activeBranch?.branchID.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let branch = raw == "all_branches" ? "" : raw
        func allowed(_ permission: String) -> Bool {
            staff.hasPermission(permission, inBranch: branch.isEmpty ? nil : branch)
        }
        let readable = session.hasAnyPermission(["accounting.view", "accounting.manage"])
            && (allowed("accounting.view") || allowed("accounting.manage"))
            && (!branch.isEmpty || staff.hasGlobalScope())
        return LedgerScope(staff: user.uid, branch: branch, name: context.currentBranchDisplayName,
                           read: readable, create: readable && !branch.isEmpty && allowed("accounting.document.create"),
                           void: readable && !branch.isEmpty && allowed("accounting.void"),
                           export: readable && allowed("accounting.export"))
    }
}

struct LedgerEntry: Identifiable {
    let recordID: String
    let isExpense: Bool
    let kind: String
    let amount: Double
    let currency: String
    let category: String
    let note: String
    let creator: String
    let date: Date?
    let document: PPAccountingDocument?
    let index: String

    var id: String { (isExpense ? "e:" : "t:") + recordID }
    var isReversal: Bool { ["refund", "refunded", "reversal", "cancel", "cancelled", "canceled"].contains(kind.lowercased()) }
    var isVoid: Bool { ["void", "voided", "cancelled", "canceled", "reversed"].contains(document?.status.lowercased() ?? "") }
    var pending: Bool { document?.status.lowercased() == "pending_approval" }
    var isLegacy: Bool { document?.isLegacy ?? true }
    var canVoid: Bool {
        isExpense && !isLegacy && !isVoid && recordID.hasPrefix("expense_")
            && document?.excludedFromTotals != true && document?.canonicalLinked != true
    }
    var categoryName: String { LedgerCategory.label(category, fallback: document?.categoryName) }
    var label: String {
        if isExpense { return categoryName }
        if kind.lowercased() == "expense" { return ledgerText("Expenses") }
        if ["cancel", "cancelled", "canceled"].contains(kind.lowercased()) { return ledgerText("StatusVoid") }
        if isReversal { return ledgerText(document?.kind == "reversal" ? "Reversal" : "Refund") }
        return ledgerText("Transaction")
    }
    var title: String { note.isEmpty ? label : note }
    var stamp: String {
        if let date { return LedgerFormat.date(date) }
        if let key = document?.accountingDateKey, !key.isEmpty { return key }
        return ledgerText("DateMissing")
    }
    var signedValue: Double {
        if isExpense || kind.lowercased() == "expense" { return -abs(amount) }
        // A reversal of an expense is not necessarily a cash outflow.
        if document?.kind == "reversal" { return amount }
        return isReversal ? -abs(amount) : amount
    }
    var displayAmount: String {
        let prefix = signedValue > 0 && document?.kind != "reversal" ? "+" : ""
        return "\u{2066}" + prefix + LedgerFormat.decimal(signedValue) + " " + currency + "\u{2069}"
    }

    init(transaction: PPAccountingTransaction) {
        self.init(id: transaction.txnID, isExpense: false, kind: transaction.type, amount: transaction.amount,
                  category: "", note: transaction.desc, creator: transaction.document?.createdBy ?? "",
                  date: transaction.createdAt, document: transaction.document)
    }
    init(expense: PPAccountingExpense) {
        self.init(id: expense.expenseID, isExpense: true, kind: "expense", amount: expense.amount,
                  category: LedgerCategory.key(expense.category), note: expense.desc, creator: expense.createdBy,
                  date: expense.createdAt, document: expense.document)
    }
    private init(id: String, isExpense: Bool, kind: String, amount: Double, category: String, note: String,
                 creator: String, date: Date?, document: PPAccountingDocument?) {
        self.recordID = id
        self.isExpense = isExpense
        self.kind = kind
        self.amount = amount
        self.currency = document?.currency ?? "QAR"
        self.category = category
        self.note = note
        self.creator = creator
        self.date = date
        self.document = document
        let tokens = [id, note, kind, category, creator, document?.categoryId ?? "", document?.documentNumber ?? "",
                      document?.referenceNumber ?? "", document?.counterpartyName ?? "", document?.categoryName ?? "",
                      isExpense ? LedgerCategory.label(category) : "", String(format: "%.2f", amount),
                      LedgerFormat.decimal(abs(amount)), String(format: "%.2f", abs(amount))]
        self.index = LedgerFormat.normalized(tokens.joined(separator: " "))
    }
}

struct LedgerBreakdown: Identifiable {
    let id: String
    let name: String
    let value: Double
    let share: Double?
}

struct LedgerStatement {
    var income: Double?
    var cost: Double?
    var currency = "QAR"
    var ledger: [LedgerEntry] = []
    var expenses: [LedgerEntry] = []
    var groups: [LedgerBreakdown] = []
    var incomeCount: Int?
    var limited = false
    var incomplete = false
    var hasFallback = false
    var ledgerFailed = false
    var expensesFailed = false
    var dateRange = ""
    var net: Double? {
        guard let income, let cost else { return nil }
        return income - cost
    }
    var margin: Double? {
        guard let income, income > 0, let net else { return nil }
        return net / income
    }
    var ratio: Double? {
        guard let income, income > 0, let cost else { return nil }
        return cost / income
    }
    var average: Double? {
        guard let income, let incomeCount, incomeCount > 0 else { return nil }
        return income / Double(incomeCount)
    }
    func price(_ value: Double?) -> String {
        value.map { LedgerFormat.money($0, currency: currency) } ?? "—"
    }
    func percent(_ value: Double?) -> String {
        value.map { $0.formatted(.percent.locale(LedgerFormat.locale).precision(.fractionLength(1))) } ?? "—"
    }

    init() {}

    @MainActor init(service: PPAccountingService) {
        guard service.permitsFallback else {
            hasFallback = true
            ledgerFailed = true
            expensesFailed = true
            return
        }
        let ws = service.currentWorkspace
        let dashboard = ws?.primaryDashboard
        currency = dashboard?.currency ?? "QAR"
        if let ws {
            if ws.period != "all_time" {
                dateRange = ws.fromDateKey == ws.toDateKey ? ws.fromDateKey : [ws.fromDateKey, ws.toDateKey].filter { !$0.isEmpty }.joined(separator: " – ")
            }
            limited = ws.nextCursor != nil || ws.partialFilterScan || ws.documents.count >= 100
            incomplete = ws.hasLegacySourceFailures || ws.legacyTruncated || ws.dailySeriesTruncated
        }
        var seen = Set<String>()
        var categories: [String: Double] = [:]
        var names: [String: String] = [:]
        if let ws {
            for doc in ws.documents where !doc.documentID.isEmpty && seen.insert(doc.documentID).inserted {
                switch doc.kind {
                case "income", "reversal":
                    ledger.append(LedgerEntry(transaction: PPAccountingTransaction(document: doc)))
                case "expense":
                    let item = LedgerEntry(expense: PPAccountingExpense(document: doc))
                    expenses.append(item)
                    names[item.category] = item.categoryName
                default: continue
                }
            }
        } else {
            ledger = service.transactions.map { LedgerEntry(transaction: $0) }
            expenses = service.expenses.map { LedgerEntry(expense: $0) }
            ledgerFailed = service.transactionsError != nil
            expensesFailed = service.expensesError != nil
        }

        // The server's period aggregation includes reversals and entries beyond the visible page.
        if let dashboard {
            income = dashboard.income
            cost = dashboard.expenses
            for (key, value) in dashboard.categoryExpenseMinor {
                categories[LedgerCategory.key(key), default: 0] += value.doubleValue / 100
            }
            if !limited && !incomplete {
                incomeCount = ledger.filter { !$0.isReversal && !$0.isVoid
                    && $0.currency == currency && $0.document?.excludedFromTotals != true }.count
            }
        } else {
            hasFallback = true
            if ws == nil {
                if service.orderRevenueEvidenceAvailable && service.orderRevenueError == nil && service.orderCount > 0 {
                    income = service.orderRevenue
                    incomeCount = service.orderCount
                } else if !ledgerFailed && service.transactionsSettled && !ledger.isEmpty {
                    income = service.liveTransactionRevenue
                    incomeCount = service.liveTransactionCount
                }
                if !expensesFailed && service.expensesSettled { cost = service.liveTotalExpenses }
            }
        }
        if ws == nil && !limited && !incomplete {
            for item in expenses where item.currency == currency && !item.isVoid && item.document?.excludedFromTotals != true {
                categories[item.category, default: 0] += item.amount
            }
        }
        let denominator = cost ?? 0
        groups = categories.map { key, value in
            LedgerBreakdown(id: key, name: LedgerCategory.label(key, fallback: names[key]),
                            value: value, share: denominator > 0 ? value / denominator : nil)
        }.sorted { $0.value == $1.value ? $0.id < $1.id : $0.value > $1.value }
    }
}

struct LedgerReport: Identifiable {
    let id = UUID()
    let text: String

    init(scope: LedgerScope, period: LedgerPeriod, statement: LedgerStatement) {
        let s = statement
        var lines = [ledgerText("ReportTitle"), "Pure Pets", scope.name, period.title, s.dateRange, LedgerFormat.date(Date())]
        if scope.branch.isEmpty && period != .all { lines.append(ledgerText("GlobalCaution")) }
        if !scope.branch.isEmpty && s.expenses.contains(where: { $0.isVoid }) { lines.append(ledgerText("VoidCaution")) }
        if s.hasFallback || s.incomplete { lines.append(ledgerText("PartialReport")) }
        if s.limited { lines.append(ledgerText("RecordLimit")) }
        func append(_ title: String, _ amount: String) { lines.append(ledgerText(title) + "   " + amount) }
        lines.append("")
        append("Revenue", s.price(s.income))
        append("IncomeEntries", s.incomeCount.map { String($0) } ?? "—")
        append("AverageIncome", s.price(s.average))
        lines.append("")
        append("TotalExpenses", s.price(s.cost))
        for group in s.groups {
            lines.append("  \(group.name)   \(s.price(group.value))   \(s.percent(group.share))")
        }
        lines.append("")
        append("NetResult", s.price(s.net))
        append("ProfitMargin", s.percent(s.margin))
        append("CostRatio", s.percent(s.ratio))
        text = lines.joined(separator: "\n")
    }
}

//
// One screen owns one period. Command Center can keep its monthly subscription alive.
//
@MainActor
final class LedgerViewModel: ObservableObject {
    @Published private(set) var statement = LedgerStatement()
    @Published private(set) var scope: LedgerScope?
    @Published private(set) var period: LedgerPeriod = .month
    @Published private(set) var loading = false
    @Published var notice: String?
    @Published var sheet: LedgerSheet?

    private let service = PPAccountingService()
    private var generation = 0
    private var rebuild: Task<Void, Never>?
    private nonisolated(unsafe) var workspace: (any ListenerRegistration)?
    private nonisolated(unsafe) var fallback: [any ListenerRegistration] = []

    deinit {
        workspace?.remove()
        fallback.forEach { $0.remove() }
    }

    func bind(_ next: LedgerScope?, force: Bool = false) {
        if !force, next == scope, workspace != nil { return }
        if scope != next {
            sheet = nil
            notice = nil
        }
        scope = next
        reload()
    }

    func select(_ next: LedgerPeriod) {
        guard next != period else { return }
        notice = nil
        period = next
        reload()
    }

    private func reload() {
        generation += 1
        let token = generation
        rebuild?.cancel()
        workspace?.remove()
        workspace = nil
        stopFallback()
        statement = LedgerStatement()
        loading = scope?.read == true
        guard loading else { return }
        workspace = service.subscribeAccountingWorkspace(withFilter: period.rawValue) { [weak self] _ in
            self?.workspaceChanged(token)
        }
    }

    private func stopFallback() {
        fallback.forEach { $0.remove() }
        fallback.removeAll()
    }

    // The workspace includes the period totals and the merged register. Only a
    // transient failure needs separate Firestore streams, especially order history.
    private func workspaceChanged(_ token: Int) {
        guard token == generation, service.workspaceSettled else { return }
        if service.workspaceError != nil && service.permitsFallback {
            if fallback.isEmpty {
                let value = period.rawValue
                fallback = [
                    service.subscribeExpenses(withFilter: value) { [weak self] in self?.sync(token) },
                    service.subscribeTransactions(withFilter: value) { [weak self] in self?.sync(token) },
                    service.subscribeOrderRevenue(withFilter: value) { [weak self] in self?.sync(token) }
                ]
            }
        } else {
            stopFallback()
        }
        sync(token)
    }

    // Coalesce callbacks and publish a single immutable snapshot. Never total a search result.
    private func sync(_ token: Int) {
        guard token == generation, service.workspaceSettled else { return }
        rebuild?.cancel()
        rebuild = Task { [weak self] in
            await Task.yield()
            guard let self, !Task.isCancelled, token == self.generation, self.service.workspaceSettled else { return }
            self.statement = LedgerStatement(service: self.service)
            self.loading = false
        }
    }

    func refresh() async {
        reload()
        let token = generation
        while generation == token && loading && !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    func eligible(_ entry: LedgerEntry) -> Bool {
        guard let scope, scope.void, entry.canVoid,
              let fresh = statement.expenses.first(where: { $0.id == entry.id }), fresh.canVoid,
              fresh.amount == entry.amount, fresh.currency == entry.currency,
              fresh.note == entry.note, fresh.category == entry.category,
              fresh.document?.status == entry.document?.status else { return false }
        let branch = fresh.document?.branchId ?? ""
        return !branch.isEmpty && branch == scope.branch
    }

    func record(amount: Double, category: String, description: String, at target: LedgerScope,
                key: String, completion: @escaping @MainActor @Sendable (Error?) -> Void) {
        guard target == scope, target.create else { completion(Self.changed); return }
        service.addExpense(amount, category: category, description: description,
                           expectedBranchID: target.branch, idempotencyKey: key, completion: completion)
    }

    func void(_ item: LedgerEntry, reason: String, at target: LedgerScope, key: String,
              completion: @escaping @MainActor @Sendable (Error?) -> Void) {
        guard target == scope, eligible(item) else { completion(Self.changed); return }
        service.deleteExpense(item.recordID, reason: reason, expectedBranchID: target.branch,
                              idempotencyKey: key, completion: completion)
    }

    private static var changed: NSError {
        NSError(domain: "Ledger", code: 409, userInfo: [NSLocalizedDescriptionKey: ledgerText("Changed")])
    }
}

enum LedgerSheet: Identifiable {
    case branch
    case add(LedgerScope)
    case details(LedgerEntry, LedgerScope)
    case report(LedgerReport)
    var id: String {
        switch self {
        case .branch: "branch"
        case .add: "add"
        case .details(let item, _): item.id
        case .report(let snapshot): snapshot.id.uuidString
        }
    }
}
