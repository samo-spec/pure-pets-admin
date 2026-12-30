//
//  PPAccountingService.swift
//  PurePetsAdmin
//

import Foundation
@preconcurrency import FirebaseAuth
@preconcurrency import FirebaseFirestore
@preconcurrency import FirebaseFunctions

// MARK: - Value snapshots shared by Accounting and Command Center

private enum AccountingField {
    static func text(_ value: Any?, fallback: String = "") -> String {
        guard let text = value as? String, !text.isEmpty else { return fallback }
        return text
    }

    static func number(_ value: Any?) -> Double {
        let result = (value as? NSNumber)?.doubleValue ?? Double(text(value)) ?? 0
        return result.isFinite ? result : 0
    }

    static func minor(_ value: Any?) -> Int64 {
        (value as? NSNumber)?.int64Value ?? Int64(text(value)) ?? 0
    }

    static func date(_ value: Any?) -> Date? {
        if let timestamp = value as? Timestamp { return timestamp.dateValue() }
        if let date = value as? Date { return date }
        guard let string = value as? String, !string.isEmpty else { return nil }
        return (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(string))
            ?? (try? Date.ISO8601FormatStyle().parse(string))
    }
}

struct PPAccountingTransaction: Identifiable, Sendable {
    var txnID = ""
    var amount = 0.0
    var type = ""
    var desc = ""
    var createdAt: Date?
    var document: PPAccountingDocument?
    var id: String { txnID }
}

extension PPAccountingTransaction {
    init(dictionary data: [String: Any], documentID: String) {
        txnID = documentID
        amount = AccountingField.number(data["total"])
        if amount == 0 { amount = AccountingField.number(data["amount"]) }
        type = AccountingField.text(data["type"], fallback: AccountingField.text(data["status"]))
        desc = AccountingField.text(data["description"], fallback: AccountingField.text(data["customerName"]))
        createdAt = AccountingField.date(data["createdAt"])
    }

    init(document: PPAccountingDocument) {
        txnID = document.documentID
        amount = document.total
        type = document.kind == "reversal" ? "refund" : document.kind
        desc = document.descriptionText ?? document.documentNumber
        createdAt = document.createdAt
        self.document = document
    }
}

struct PPAccountingExpense: Identifiable, Sendable {
    var expenseID = ""
    var amount = 0.0
    var category = ""
    var desc = ""
    var createdBy = ""
    var createdAt: Date?
    var document: PPAccountingDocument?
    var id: String { expenseID }
}

extension PPAccountingExpense {
    init(dictionary data: [String: Any], documentID: String) {
        expenseID = documentID
        amount = AccountingField.number(data["amount"])
        category = AccountingField.text(data["category"])
        desc = AccountingField.text(data["description"])
        createdBy = AccountingField.text(data["createdBy"])
        createdAt = AccountingField.date(data["createdAt"])
    }

    init(document: PPAccountingDocument) {
        expenseID = document.documentID
        amount = document.total
        category = document.categoryId ?? (document.isLegacy ? "legacy" : "other")
        desc = document.descriptionText ?? document.documentNumber
        createdBy = document.createdBy ?? ""
        createdAt = document.createdAt
        self.document = document
    }
}

struct PPAccountingWorkspaceDashboard: Sendable {
    let currency: String
    let income, expenses, netProfit: Double
    let incomeMinor, expensesMinor, netProfitMinor: Int64
    let cashIn, cashOut, currentCashBalance: Double
    let cashInMinor, cashOutMinor, currentCashBalanceMinor: Int64
    let categoryIncomeMinor, categoryExpenseMinor: [String: NSNumber]

    init(dictionary data: [String: Any]) {
        currency = AccountingField.text(data["currency"], fallback: "QAR")
        income = AccountingField.number(data["income"])
        expenses = AccountingField.number(data["expenses"])
        netProfit = AccountingField.number(data["netProfit"])
        incomeMinor = AccountingField.minor(data["incomeMinor"])
        expensesMinor = AccountingField.minor(data["expensesMinor"])
        netProfitMinor = AccountingField.minor(data["netProfitMinor"])
        cashIn = AccountingField.number(data["cashIn"])
        cashOut = AccountingField.number(data["cashOut"])
        currentCashBalance = AccountingField.number(data["currentCashBalance"])
        cashInMinor = AccountingField.minor(data["cashInMinor"])
        cashOutMinor = AccountingField.minor(data["cashOutMinor"])
        currentCashBalanceMinor = AccountingField.minor(data["currentCashBalanceMinor"])
        categoryIncomeMinor = data["categoryIncomeMinor"] as? [String: NSNumber] ?? [:]
        categoryExpenseMinor = data["categoryExpenseMinor"] as? [String: NSNumber] ?? [:]
    }
}

struct PPAccountingDocument: Identifiable, Sendable {
    let documentID, documentNumber, kind, status, accountingDateKey, currency: String
    let total: Double
    let totalMinor: Int64
    let categoryId, categoryName, descriptionText, sourceType, sourceDocumentId: String?
    let counterpartyName, counterpartyPhone, paymentMethod, referenceNumber, notes: String?
    let branchId, createdBy: String?
    let createdAt: Date?
    let isLegacy, canonicalLinked, excludedFromTotals: Bool
    var id: String { documentID }

    init(dictionary data: [String: Any]) {
        documentID = AccountingField.text(data["id"])
        documentNumber = AccountingField.text(data["documentNumber"], fallback: documentID)
        kind = AccountingField.text(data["kind"], fallback: "income")
        status = AccountingField.text(data["status"], fallback: "paid")
        accountingDateKey = AccountingField.text(data["accountingDateKey"])
        currency = AccountingField.text(data["currency"], fallback: "QAR")
        total = AccountingField.number(data["total"])
        totalMinor = AccountingField.minor(data["totalMinor"])
        categoryId = data["categoryId"] as? String
        categoryName = data["categoryName"] as? String
        descriptionText = data["description"] as? String
        sourceType = data["sourceType"] as? String
        sourceDocumentId = data["sourceDocumentId"] as? String
        let counterparty = data["counterparty"] as? [String: Any]
        counterpartyName = counterparty?["name"] as? String
        counterpartyPhone = counterparty?["phone"] as? String
        paymentMethod = data["paymentMethod"] as? String
        referenceNumber = data["referenceNumber"] as? String
        notes = data["notes"] as? String
        branchId = data["branchId"] as? String
        createdBy = data["createdBy"] as? String
        createdAt = AccountingField.date(data["createdAt"]) ?? AccountingField.date(data["accountingDate"])
        isLegacy = data["legacy"] as? Bool ?? false
        canonicalLinked = data["canonicalLinked"] as? Bool ?? false
        excludedFromTotals = data["excludedFromTotals"] as? Bool ?? false
    }
}

struct PPAccountingWorkspaceSnapshot: Sendable {
    let period, fromDateKey, toDateKey: String
    let primaryDashboard: PPAccountingWorkspaceDashboard?
    let documents: [PPAccountingDocument]
    let incomeCount, expenseCount: Int
    let nextCursor: String?
    let partialFilterScan, dailySeriesTruncated, legacyTruncated, hasLegacySourceFailures: Bool
    let error: NSError? = nil

    init(dictionary data: [String: Any]) {
        let range = data["range"] as? [String: Any]
        period = AccountingField.text(range?["period"])
        fromDateKey = AccountingField.text(range?["fromDateKey"])
        toDateKey = AccountingField.text(range?["toDateKey"])
        let settings = data["settings"] as? [String: Any]
        let base = AccountingField.text(settings?["baseCurrency"], fallback: "QAR")
        let dashboards = (data["dashboard"] as? [[String: Any]] ?? []).map(PPAccountingWorkspaceDashboard.init(dictionary:))
        primaryDashboard = dashboards.first { $0.currency == base } ?? dashboards.first
        var seen = Set<String>()
        documents = (data["documents"] as? [[String: Any]] ?? []).compactMap { record in
            let document = PPAccountingDocument(dictionary: record)
            guard !document.id.isEmpty, seen.insert(document.id).inserted else { return nil }
            return document
        }
        incomeCount = documents.filter { $0.kind == "income" }.count
        expenseCount = documents.filter { $0.kind == "expense" }.count
        nextCursor = data["nextCursor"] as? String
        partialFilterScan = data["partialFilterScan"] as? Bool ?? false
        dailySeriesTruncated = data["dailySeriesTruncated"] as? Bool ?? false
        let legacy = data["legacy"] as? [String: Any]
        legacyTruncated = legacy?["truncated"] as? Bool ?? false
        hasLegacySourceFailures = AccountingField.minor(legacy?["sourceFailures"]) > 0
    }
}

// MARK: - Cancellation and scope

/// A registration can be removed by a nonisolated view-model deinit. All mutable
/// state here is lock protected. Never call out to Firebase while holding the lock.
private final class AccountingRegistration: NSObject, ListenerRegistration, @unchecked Sendable {
    private let lock = NSLock()
    private var cleanup: [@MainActor @Sendable () -> Void]? = []

    var isActive: Bool { lock.withLock { cleanup != nil } }

    @MainActor func onRemove(_ action: @escaping @MainActor @Sendable () -> Void) {
        let removed = lock.withLock {
            guard cleanup != nil else { return true }
            cleanup?.append(action)
            return false
        }
        if removed { action() }
    }

    func remove() {
        let actions = lock.withLock {
            defer { cleanup = nil }
            return cleanup ?? []
        }
        guard !actions.isEmpty else { return }
        Task { @MainActor in actions.forEach { $0() } }
    }

    deinit { remove() }
}

@MainActor
final class PPAccountingService {
    private static let commandCenter = PPAccountingService()
    static func shared() -> PPAccountingService { commandCenter }

    /// The Command Center stays on its monthly book. A ledger owns a separate
    /// service instance so changing the ledger period cannot overwrite that book.
    init() {}

    typealias Change = @MainActor @Sendable () -> Void
    typealias SnapshotChange = @MainActor @Sendable (PPAccountingWorkspaceSnapshot?) -> Void
    typealias FetchCompletion = @MainActor @Sendable (PPAccountingWorkspaceSnapshot?, Error?) -> Void
    typealias WriteCompletion = @MainActor @Sendable (Error?) -> Void

    private struct Scope: Equatable, Sendable {
        let userID: String
        let global: Bool
        let selectedBranch: String
        let branch: String
        let mayRead: Bool
        let mayReadOrders: Bool
    }

    private static var selectedBranch: String {
        let branch = PPBranchContextManager.shared().currentBranchID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return branch == "all_branches" ? "" : branch
    }

    private static var staff: PPStaffDoc? {
        guard let staff = PPStaffAuth.shared().cachedCurrentStaff, staff.isActive(),
              !staff.uid.isEmpty, staff.uid == Auth.auth().currentUser?.uid else { return nil }
        return staff
    }

    private static func scope() -> Scope {
        let chosen = selectedBranch
        guard let staff else {
            return Scope(userID: "", global: false, selectedBranch: chosen, branch: chosen,
                         mayRead: false, mayReadOrders: false)
        }
        // Match the workspace callable's branch fallback. A region ID cannot
        // substitute for a branch ID or authorize an unfiltered Orders query.
        let fallback = staff.hasGlobalScope() ? "" : (staff.defaultBranchID ?? "")
        let branch = chosen.isEmpty ? fallback : chosen
        let inScope = staff.hasGlobalScope() || (!branch.isEmpty && staff.assignedBranchIDs.contains(branch))
        let canRead = inScope && staff.hasAnyPermission([kStaffPermAccountingView, kStaffPermAccountingManage])
        let canReadOrders = (inScope || staff.isAdmin())
            && staff.hasAnyPermission([kStaffPermPaymentsView, kStaffPermPaymentsManage])
        return Scope(userID: staff.uid, global: staff.hasGlobalScope(), selectedBranch: chosen, branch: branch,
                     mayRead: canRead, mayReadOrders: canReadOrders)
    }

    /// A fresh book also invalidates callbacks from a previous A → B → A selection.
    @MainActor
    private final class Book {
        let scope: Scope
        let period: String
        var transactions: [PPAccountingTransaction] = []
        var expenses: [PPAccountingExpense] = []
        var revenue = 0.0
        var orderCount = 0
        var workspaceError, transactionsError, expensesError, orderRevenueError: Error?
        var workspaceSettled = false
        var transactionsSettled = false
        var expensesSettled = false
        var orderRevenueSettled = false
        var requestID: UUID?

        init(scope: Scope, period: String) {
            self.scope = scope
            self.period = period
        }
    }

    private var book: Book?
    private var snapshots: [String: PPAccountingWorkspaceSnapshot] = [:]

    private var current: Book? {
        guard let book, book.scope == Self.scope() else { return nil }
        return book
    }

    private func select(_ filter: String) -> Book {
        let scope = Self.scope()
        let period = Self.period(filter)
        if let book, book.scope == scope, book.period == period { return book }
        if book?.scope != scope { snapshots.removeAll() }
        let next = Book(scope: scope, period: period)
        book = next
        return next
    }

    var currentWorkspace: PPAccountingWorkspaceSnapshot? {
        guard let current, current.scope.mayRead else { return nil }
        return snapshots[current.period]
    }

    func workspace(forFilter filter: String) -> PPAccountingWorkspaceSnapshot? {
        guard current?.scope.mayRead == true else { return nil }
        return snapshots[Self.period(filter)]
    }

    var transactions: [PPAccountingTransaction] { permitsFallback ? (current?.transactions ?? []) : [] }
    var expenses: [PPAccountingExpense] { permitsFallback ? (current?.expenses ?? []) : [] }
    var orderRevenue: Double { permitsFallback ? (current?.revenue ?? 0) : 0 }
    var orderCount: Int { permitsFallback ? (current?.orderCount ?? 0) : 0 }
    var orderRevenueEvidenceAvailable: Bool { orderRevenueSettled && orderRevenueError == nil }
    var workspaceSettled: Bool { current?.workspaceSettled ?? false }
    var transactionsSettled: Bool { current?.transactionsSettled ?? false }
    var expensesSettled: Bool { current?.expensesSettled ?? false }
    var orderRevenueSettled: Bool { current?.orderRevenueSettled ?? false }
    // Only temporary service errors may expose the fallback. In particular, a
    // denied or expired session must never display a previous Firestore snapshot.
    var permitsFallback: Bool {
        guard let book = current, book.scope.mayRead else { return false }
        guard let error = book.workspaceError as NSError? else { return true }
        if error.domain == NSURLErrorDomain { return true }
        guard error.domain == FunctionsErrorDomain || error.domain == "com.firebase.functions" else { return false }
        return [FunctionsErrorCode.deadlineExceeded.rawValue, FunctionsErrorCode.resourceExhausted.rawValue,
                FunctionsErrorCode.internal.rawValue, FunctionsErrorCode.unavailable.rawValue].contains(error.code)
    }
    var workspaceError: Error? { current?.workspaceError }
    var transactionsError: Error? { current?.transactionsError }
    var expensesError: Error? { current?.expensesError }
    var orderRevenueError: Error? { current?.orderRevenueError }
    var liveTotalExpenses: Double { expenses.reduce(0) { $0 + $1.amount } }
    var liveExpenseCount: Int { expenses.count }
    var liveTransactionRevenue: Double {
        transactions.reduce(0.0) { sum, transaction in
            switch transaction.type.lowercased() {
            case "refund", "refunded", "cancel", "cancelled", "canceled", "reversal": return sum - abs(transaction.amount)
            case "expense": return sum
            default: return sum + transaction.amount
            }
        }
    }
    var liveTransactionCount: Int {
        transactions.reduce(into: 0) { count, transaction in
            if !["expense", "cancel", "cancelled", "canceled", "refund", "refunded", "reversal"].contains(transaction.type.lowercased()) { count += 1 }
        }
    }

    func currentStaffCanReadOrderRevenue() -> Bool { Self.scope().mayReadOrders }

    private static func period(_ filter: String) -> String {
        switch filter.lowercased() {
        case "today": return "today"
        case "week", "this_week": return "this_week"
        case "quarter", "this_quarter": return "this_quarter"
        case "year", "this_year": return "this_year"
        case "last_month": return "last_month"
        case "last_year": return "last_year"
        case "all", "all_time": return "all_time"
        default: return "this_month"
        }
    }

    private static func startDate(_ period: String) -> Date? {
        let now = Date()
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2 // resolveRange in the accounting callable starts weeks on Monday.
        switch period {
        case "all_time": return nil
        case "today": return calendar.startOfDay(for: now)
        case "this_week": return calendar.dateInterval(of: .weekOfYear, for: now)?.start
        case "this_quarter":
            var parts = calendar.dateComponents([.year, .month], from: now)
            parts.month = (((parts.month ?? 1) - 1) / 3) * 3 + 1
            return calendar.date(from: parts)
        case "this_year": return calendar.dateInterval(of: .year, for: now)?.start
        case "last_year":
            return calendar.dateInterval(of: .year, for: now).flatMap { calendar.date(byAdding: .year, value: -1, to: $0.start) }
        case "last_month":
            return calendar.dateInterval(of: .month, for: now).flatMap { calendar.date(byAdding: .month, value: -1, to: $0.start) }
        default: return calendar.dateInterval(of: .month, for: now)?.start
        }
    }

    private static func failure(_ code: Int, _ key: String) -> NSError {
        NSError(domain: "PPAccountingOrderScope", code: code,
                userInfo: [NSLocalizedDescriptionKey: Language.get(key, alter: Language.get("Error_Generic", alter: ""))])
    }

    private static func readError(_ context: Scope) -> NSError {
        if context.userID.isEmpty { return failure(412, "PPOrder_Error_SessionChanged") }
        return failure(410, "BranchContext_AccessDenied_Message")
    }

    // MARK: - Live data

    private func listen<Value: Sendable>(
        _ query: Query, book: Book,
        transform: @escaping @Sendable ([QueryDocumentSnapshot]) -> Value,
        receive: @escaping @MainActor @Sendable (Value, Error?) -> Void
    ) -> any ListenerRegistration {
        let token = AccountingRegistration()
        // Firestore delivers immutable, Sendable snapshots. Decode each stream in
        // order off the UI thread, then publish only while this book is current.
        let decoder = DispatchQueue(label: "PurePetsAdmin.accounting.decode", qos: .userInitiated)
        let registration = query.addSnapshotListener(includeMetadataChanges: true) { @Sendable [weak self, weak token] snapshot, error in
            guard error != nil || snapshot?.metadata.isFromCache == false else { return }
            decoder.async { [weak self, weak token] in
                guard token?.isActive == true else { return }
                let value = transform(snapshot?.documents ?? [])
                DispatchQueue.main.async { [weak self, weak token] in
                    guard let self, token?.isActive == true, self.current === book else { return }
                    receive(value, error)
                }
            }
        }
        token.onRemove { registration.remove() }
        return token
    }

    private func records(_ collection: String, book: Book) -> Query {
        var query: Query = Firestore.firestore().collection(collection)
        if !book.scope.branch.isEmpty {
            query = query.whereField("branchId", isEqualTo: book.scope.branch)
        }
        if let start = Self.startDate(book.period) {
            query = query.whereField("createdAt", isGreaterThanOrEqualTo: Timestamp(date: start))
        }
        if let end = Self.endDate(book.period) {
            query = query.whereField("createdAt", isLessThan: Timestamp(date: end))
        }
        return query.order(by: "createdAt", descending: true)
    }

    private static func endDate(_ period: String) -> Date? {
        if period == "last_month" { return startDate("this_month") }
        if period == "last_year" { return startDate("this_year") }
        return nil
    }

    func subscribeTransactions(withFilter filter: String, callback: @escaping Change) -> any ListenerRegistration {
        let book = select(filter)
        book.transactions = []
        book.transactionsSettled = false
        book.transactionsError = nil
        guard book.scope.mayRead else {
            book.transactionsError = Self.readError(book.scope)
            book.transactionsSettled = true
            callback()
            return AccountingRegistration()
        }
        return listen(records("transactions", book: book), book: book) { documents in
            documents.map { PPAccountingTransaction(dictionary: $0.data(), documentID: $0.documentID) }
        } receive: { rows, error in
            book.transactions = rows
            book.transactionsError = error
            book.transactionsSettled = true
            callback()
        }
    }

    func subscribeExpenses(withFilter filter: String, callback: @escaping Change) -> any ListenerRegistration {
        let book = select(filter)
        book.expenses = []
        book.expensesSettled = false
        book.expensesError = nil
        guard book.scope.mayRead else {
            book.expensesError = Self.readError(book.scope)
            book.expensesSettled = true
            callback()
            return AccountingRegistration()
        }
        return listen(records("expenses", book: book), book: book) { documents in
            documents.map { PPAccountingExpense(dictionary: $0.data(), documentID: $0.documentID) }
        } receive: { rows, error in
            book.expenses = rows
            book.expensesError = error
            book.expensesSettled = true
            callback()
        }
    }

    func subscribeOrderRevenue(withFilter filter: String, callback: @escaping Change) -> any ListenerRegistration {
        let book = select(filter)
        book.revenue = 0
        book.orderCount = 0
        book.orderRevenueSettled = false
        book.orderRevenueError = nil
        guard book.scope.mayReadOrders else {
            let allowed = Self.staff?.hasAnyPermission([kStaffPermPaymentsView, kStaffPermPaymentsManage]) == true
            book.orderRevenueError = allowed
                ? Self.failure(411, "PPOrder_Error_MissingReadScope")
                : Self.failure(410, "PPOrder_Error_NoReadPermission")
            book.orderRevenueSettled = true
            callback()
            return AccountingRegistration()
        }
        let branch = book.scope.branch
        let start = Self.startDate(book.period)
        let end = Self.endDate(book.period)
        var query: Query = Firestore.firestore().collection("Orders")
        if !branch.isEmpty { query = query.whereField("branchId", isEqualTo: branch) }
        query = query.order(by: "updatedAt", descending: true).order(by: FieldPath.documentID(), descending: true)
        return listen(query, book: book) { documents in
            // The scoped query already guarantees unique document IDs and ordering.
            var count = 0
            var revenue = 0.0
            for document in documents {
                let data = document.data()
                if !branch.isEmpty, data["branchId"] as? String != branch { continue }
                guard AccountingField.text(data["paymentStatus"]).lowercased() == "paid" else { continue }
                if start != nil || end != nil {
                    guard let created = AccountingField.date(data["createdAt"]) else { continue }
                    if let start, created < start { continue }
                    if let end, created >= end { continue }
                }
                revenue += AccountingField.number(data["totalAmount"])
                count += 1
            }
            return (revenue, count)
        } receive: { totals, error in
            book.revenue = totals.0
            book.orderCount = totals.1
            book.orderRevenueError = error
            book.orderRevenueSettled = true
            callback()
        }
    }

    // MARK: - Workspace and summary invalidation

    func fetchAccountingWorkspace(withFilter filter: String, completion: FetchCompletion? = nil) {
        fetch(select(filter), registration: nil, completion: completion)
    }

    private func fetch(_ book: Book, registration: AccountingRegistration?, completion: FetchCompletion?) {
        guard current === book, registration?.isActive != false else { return }
        guard book.scope.mayRead else {
            book.workspaceError = Self.readError(book.scope)
            book.workspaceSettled = true
            completion?(nil, book.workspaceError)
            return
        }
        let requestID = UUID()
        book.requestID = requestID
        book.workspaceSettled = false
        book.workspaceError = nil
        var payload: [String: any Sendable] = ["period": book.period, "pageSize": 100]
        if !book.scope.branch.isEmpty { payload["branchId"] = book.scope.branch }
        let call = Functions.functions(region: "us-central1").httpsCallable("getAccountingWorkspace")
        call.call(payload) { [weak self] result, error in
            guard let self, self.current === book, registration?.isActive != false,
                  requestID == book.requestID else { return }
            book.requestID = nil
            book.workspaceSettled = true
            let data = result?.data as? [String: Any]
            let snapshot = data.map(PPAccountingWorkspaceSnapshot.init(dictionary:))
            guard error == nil, let snapshot, snapshot.period == book.period else {
                self.snapshots[book.period] = nil
                book.workspaceError = error ?? Self.failure(413, "PPOrder_Error_PartialRead")
                completion?(nil, book.workspaceError)
                return
            }
            self.snapshots[book.period] = snapshot
            completion?(snapshot, nil)
        }
    }

    @MainActor
    private final class RefreshState {
        var initial = true
        var pending: Task<Void, Never>?
        var notification: (any NSObjectProtocol)?
    }

    func subscribeAccountingWorkspace(withFilter filter: String, callback: @escaping SnapshotChange) -> any ListenerRegistration {
        let book = select(filter)
        book.workspaceSettled = false
        book.workspaceError = nil
        let token = AccountingRegistration()
        let completion: FetchCompletion = { snapshot, _ in callback(snapshot) }
        fetch(book, registration: token, completion: completion)
        guard book.scope.mayRead else { return token }

        let refresh = RefreshState()
        let schedule: Change = { [weak self, weak token] in
            guard refresh.pending == nil, token?.isActive == true else { return }
            refresh.pending = Task { @MainActor [weak self, weak token] in
                defer { refresh.pending = nil }
                do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
                guard let self, let token, token.isActive, self.current === book else { return }
                self.fetch(book, registration: token, completion: completion)
            }
        }
        var query: Query = Firestore.firestore().collection("AccountingDailySummaries")
        if !book.scope.branch.isEmpty { query = query.whereField("branchId", isEqualTo: book.scope.branch) }
        let registration = query.order(by: "dateKey", descending: true).limit(to: 15)
            .addSnapshotListener { @Sendable [weak token] snapshot, error in
                guard error == nil, snapshot != nil else { return }
                Task { @MainActor [weak token] in
                    guard token?.isActive == true else { return }
                    if refresh.initial { refresh.initial = false; return }
                    schedule()
                }
            }
        refresh.notification = NotificationCenter.default.addObserver(
            forName: Self.changeName, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in schedule() }
        }
        token.onRemove {
            registration.remove()
            if let token = refresh.notification { NotificationCenter.default.removeObserver(token) }
            refresh.notification = nil
            refresh.pending?.cancel()
        }
        return token
    }

    // MARK: - Audited callable mutations

    private static let changeName = Notification.Name("PPAccountingDataDidChangeNotification")

    private static func categoryID(_ value: String) -> String {
        let key = value.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        switch key {
        case "salary", "salaries": return "salaries"
        case "supplies", "office_expenses": return "office_expenses"
        case "logistics", "transportation": return "transportation"
        case "inventory", "equipment": return "equipment"
        case "sales_service", "sales": return "sales"
        case "rent", "utilities", "marketing", "maintenance": return key
        default: return "other"
        }
    }

    func addExpense(_ amount: Double, category: String, description: String,
                    expectedBranchID: String? = nil, idempotencyKey: String = UUID().uuidString,
                    completion: WriteCompletion? = nil) {
        create(kind: "expense", amount: amount, category: category, description: description,
               fields: [:], expectedBranchID: expectedBranchID, idempotencyKey: idempotencyKey,
               completion: completion)
    }

    func createVoucher(withKind kind: String, amount: Double, categoryId: String, description: String,
                       counterpartyName: String?, counterpartyPhone: String?, paymentMethod: String?,
                       referenceNumber: String?, notes: String?, expectedBranchID: String? = nil,
                       idempotencyKey: String = UUID().uuidString, completion: WriteCompletion? = nil) {
        let isIncome = kind.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) == "income"
        var counterparty = ["type": isIncome ? "customer" : "vendor"]
        if let counterpartyName, !counterpartyName.isEmpty { counterparty["name"] = counterpartyName }
        if let counterpartyPhone, !counterpartyPhone.isEmpty { counterparty["phone"] = counterpartyPhone }
        var fields: [String: any Sendable] = ["counterparty": counterparty]
        if let paymentMethod, !paymentMethod.isEmpty { fields["paymentMethod"] = paymentMethod }
        if let referenceNumber, !referenceNumber.isEmpty { fields["referenceNumber"] = referenceNumber }
        if let notes, !notes.isEmpty { fields["notes"] = notes }
        create(kind: isIncome ? "income" : "expense", amount: amount, category: categoryId,
               description: description, fields: fields, expectedBranchID: expectedBranchID,
               idempotencyKey: idempotencyKey, completion: completion)
    }

    private func create(kind: String, amount: Double, category: String, description: String,
                        fields: [String: any Sendable], expectedBranchID: String?, idempotencyKey: String,
                        completion: WriteCompletion?) {
        guard amount.isFinite, amount > 0 else {
            completion?(Self.failure(400, "Accounting_InvalidAmount"))
            return
        }
        var payload = fields
        payload["kind"] = kind
        payload["amount"] = amount
        payload["currency"] = "QAR"
        payload["status"] = "paid"
        payload["categoryId"] = Self.categoryID(category)
        payload["description"] = description
        write("createAccountingDocument", permission: kStaffPermAccountingDocumentCreate,
              payload: payload, expectedBranchID: expectedBranchID, idempotencyKey: idempotencyKey,
              completion: completion)
    }

    func deleteExpense(_ expenseID: String, reason: String? = nil, expectedBranchID: String? = nil,
                       idempotencyKey: String = UUID().uuidString, completion: WriteCompletion? = nil) {
        let id = expenseID.trimmingCharacters(in: .whitespacesAndNewlines)
        let document = currentWorkspace?.documents.first { $0.documentID == id }
        guard id.hasPrefix("expense_"), document?.isLegacy != true,
              document?.canonicalLinked != true, (document?.kind ?? "expense") == "expense" else {
            completion?(Self.failure(415, "Accounting_LegacyExpenseReadOnly"))
            return
        }
        if let expectedBranchID, document?.branchId != expectedBranchID {
            completion?(Self.failure(414, "BranchContext_SelectBranch_Prompt"))
            return
        }
        if let branch = document?.branchId, !branch.isEmpty, branch != Self.selectedBranch {
            completion?(Self.failure(414, "BranchContext_SelectBranch_Prompt"))
            return
        }
        voidVoucher(withDocumentID: id, reason: reason, expectedBranchID: expectedBranchID,
                    idempotencyKey: idempotencyKey, completion: completion)
    }

    func voidVoucher(withDocumentID documentID: String, reason: String?, expectedBranchID: String? = nil,
                     idempotencyKey: String = UUID().uuidString, completion: WriteCompletion? = nil) {
        let id = documentID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else {
            completion?(Self.failure(400, "Error_Generic"))
            return
        }
        let text = reason?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let payload = [
            "documentId": id,
            "reason": text.isEmpty ? "Voided by authorized Admin operator" : text
        ]
        write("voidAccountingDocument", permission: kStaffPermAccountingVoid,
              payload: payload, expectedBranchID: expectedBranchID, idempotencyKey: idempotencyKey,
              completion: completion)
    }

    private func write(_ name: String, permission: String, payload: [String: any Sendable],
                       expectedBranchID: String?, idempotencyKey: String, completion: WriteCompletion?) {
        guard let staff = Self.staff else {
            completion?(Self.failure(412, "PPOrder_Error_SessionChanged"))
            return
        }
        let context = Self.scope()
        var branch = context.selectedBranch
        if let expectedBranchID {
            // Never replay a draft into a branch selected after opening its sheet.
            guard !expectedBranchID.isEmpty, expectedBranchID == branch else {
                completion?(Self.failure(414, "BranchContext_SelectBranch_Prompt"))
                return
            }
        } else if branch.isEmpty {
            // Compatibility with the existing Command Center quick-expense flow.
            branch = staff.defaultBranchID ?? ""
            if branch.isEmpty {
                branch = PPBranchContextManager.shared().availableBranches.first { $0.branchID != "all_branches" }?.branchID ?? ""
            }
        }
        guard !branch.isEmpty, branch != "all_branches" else {
            completion?(Self.failure(414, "BranchContext_SelectBranch_Prompt"))
            return
        }
        guard staff.hasPermission(permission, inBranch: branch) else {
            completion?(Self.failure(410, "BranchContext_AccessDenied_Message"))
            return
        }
        guard !idempotencyKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            completion?(Self.failure(400, "Error_Generic"))
            return
        }

        var command = payload
        command["branchId"] = branch
        command["idempotencyKey"] = idempotencyKey
        Functions.functions(region: "us-central1").httpsCallable(name).call(command) { [weak self] _, error in
            if error == nil, Self.scope() == context {
                self?.book?.requestID = nil
                self?.snapshots.removeAll()
                NotificationCenter.default.post(name: Self.changeName, object: nil)
            }
            completion?(error)
        }
    }
}
