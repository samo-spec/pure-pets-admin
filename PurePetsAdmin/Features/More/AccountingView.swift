//
// AccountingView.swift
// PurePetsAdmin
//

import SwiftUI
import Combine
import UIKit

// The UIKit route has no session argument. Use the same authenticated
// snapshot as the app shell before constructing the SwiftUI workspace.
struct LedgerSessionView: View {
    let onDismiss: () -> Void
    @State private var session: AdminSession?
    @State private var failure: String?
    @State private var generation = UUID()

    var body: some View {
        Group {
            if let session {
                AdminAccountingView(session: session, onDismiss: onDismiss)
            } else if let failure {
                ContentUnavailableView {
                    Label(ledgerText("Unavailable"), systemImage: "lock")
                } description: {
                    Text(failure)
                } actions: {
                    Button(ledgerText("Retry")) { restore() }
                    Button(ledgerText("Close"), action: onDismiss)
                }
            } else {
                VStack(spacing: 18) {
                    ProgressView(ledgerText("Loading"))
                    Button(ledgerText("Close"), action: onDismiss)
                }
            }
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .onAppear { if session == nil { restore() } }
    }

    private func restore() {
        let token = UUID()
        generation = token
        failure = nil
        PPAdminSessionBridge.restoreCurrentSession { snapshot, error in
            DispatchQueue.main.async {
                guard token == generation else { return }
                if let snapshot, !snapshot.uid.isEmpty, error == nil {
                    session = AdminSession(source: snapshot)
                } else {
                    failure = error?.localizedDescription ?? ledgerText("AccessHelp")
                }
            }
        }
    }
}

struct AdminAccountingView: View {
    let session: AdminSession
    var onDismiss: (() -> Void)?

    @StateObject private var model = LedgerViewModel()
    @ObservedObject private var branches = BranchContextStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var mode: LedgerMode = .ledger
    @State private var ledgerSearch = ""
    @State private var expenseSearch = ""
    @State private var category: String?
    @FocusState private var searching: Bool
    @AccessibilityFocusState private var focusRegister: LedgerMode?

    init(session: AdminSession, onDismiss: (() -> Void)? = nil) {
        self.session = session
        self.onDismiss = onDismiss
    }

    private var scope: LedgerScope? { LedgerScope.current(for: session) }
    private var data: LedgerStatement { model.statement }
    private var compact: Bool { typeSize >= .xxLarge }
    private var mayChoose: Bool { !branches.availableBranches.isEmpty && !branches.isSyncingBackend }

    var body: some View {
        VStack(spacing: 0) {
            navigation
            if let scope, scope.read, scope == model.scope {
                workspace(scope)
            } else if scope?.read == true {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView {
                    Label(ledgerText("Unavailable"), systemImage: "lock")
                } description: {
                    Text(ledgerText("AccessHelp"))
                } actions: {
                    if mayChoose { changeBranch }
                    Button(ledgerText("Retry")) { model.bind(self.scope, force: true) }
                }
            }
        }
        .font(AdminType.body)
        .foregroundStyle(AdminSurface.primaryText)
        .background(AdminSurface.background.ignoresSafeArea())
        .tint(AdminSurface.primary)
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .onChange(of: scope, initial: true) { old, next in
            if old != next {
                ledgerSearch = ""
                expenseSearch = ""
                category = nil
                searching = false
            }
            model.bind(next)
        }
        .onReceive(NotificationCenter.default.publisher(for: .PPActiveBranchDidChange)) { _ in
            model.bind(scope)
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("PPAdminCommandAuthorizationDidChangeNotification"))) { _ in
            model.bind(scope, force: true)
        }
        .sheet(item: $model.sheet) { sheet in
            destination(sheet)
                .tint(AdminSurface.primary)
                .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        }
        .onChange(of: model.notice) { _, message in
            if let message { UIAccessibility.post(notification: .announcement, argument: message) }
        }
    }

    @ViewBuilder private func destination(_ sheet: LedgerSheet) -> some View {
        switch sheet {
        case .branch: PPBranchSelectionGateView()
        case .add(let target): AdminAddExpenseSheet(model: model, target: target)
        case .details(let entry, let target): LedgerReceipt(model: model, entry: entry, target: target)
        case .report(let report): AdminFinancialExportSheet(report: report)
        }
    }

    private var navigation: some View {
        AdminSovereignNavigationBar(
            title: ledgerText(compact ? "Journal" : "WorkspaceTitle"),
            subtitle: nil, statusDotColor: nil,
            onBack: {
                if let onDismiss { onDismiss() } else { dismiss() }
            }
        ) {
            if let scope, scope == model.scope, scope.export {
                AdminSquircleActionButton(systemImage: "square.and.arrow.up",
                                          accessibilityLabel: ledgerText("ExportSummary")) {
                    guard let fresh = self.scope, scope == fresh, fresh.export, data.net != nil else { return }
                    model.sheet = .report(LedgerReport(scope: fresh, period: model.period, statement: data))
                }
                .disabled(model.loading || data.net == nil)
                .accessibilityIdentifier("accounting.export")
            }
        }
    }

    private var changeBranch: some View {
        Button(Language.get("BranchContext_SelectBranch_Prompt", alter: nil)) { model.sheet = .branch }
            .frame(minHeight: 44)
    }

    private func workspace(_ scope: LedgerScope) -> some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 760 && !compact
            ScrollViewReader { proxy in
                ScrollView {
                    let layout = wide
                        ? AnyLayout(HStackLayout(alignment: .top, spacing: AdminSpacing.xl))
                        : AnyLayout(VStackLayout(alignment: .leading, spacing: AdminSpacing.lg))
                    layout {
                        VStack(alignment: .leading, spacing: AdminSpacing.md) {
                            scopeControls(scope)
                            if let notice = model.notice {
                                HStack {
                                    Text(notice).font(AdminType.headline)
                                    Spacer()
                                    Button { model.notice = nil } label: {
                                        Image(systemName: "xmark").frame(width: 44, height: 44)
                                    }.accessibilityLabel(ledgerText("Close"))
                                }
                            }
                            result(scope, proxy, wide)
                        }
                        .frame(width: wide ? min(380, geo.size.width * 0.41) : nil, alignment: .leading)
                        register(proxy, wide)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxWidth: 1060, alignment: .leading)
                    .padding(.horizontal, AdminSpacing.screenMargin)
                    .padding(.bottom, session.hasPermission("nova.view") ? 140 : 104)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .refreshable { await model.refresh() }
            }
        }
    }

    private func scopeControls(_ scope: LedgerScope) -> some View {
        let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Button { model.sheet = .branch } label: {
                HStack(spacing: 6) {
                    Text(scope.name.isEmpty ? scope.branch : scope.name).multilineTextAlignment(.leading)
                    if mayChoose { Image(systemName: "chevron.down").font(.caption).accessibilityHidden(true) }
                }.frame(minHeight: 44)
            }
            .font(AdminType.calloutBold)
            .buttonStyle(.plain)
            .disabled(!mayChoose)
            .accessibilityIdentifier("accounting.branch")
            if !compact { Spacer(minLength: 0) }
            Menu {
                Picker(ledgerText("PeriodLabel"), selection: Binding(get: { model.period }, set: { next in
                    searching = false
                    category = nil
                    ledgerSearch = ""
                    expenseSearch = ""
                    model.select(next)
                })) {
                    ForEach(LedgerPeriod.allCases) { value in Text(value.title).tag(value) }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(model.period.title).font(AdminType.headline)
                    Image(systemName: "chevron.down").font(.caption)
                }.frame(minHeight: 44)
            }
            .layoutPriority(1)
            .accessibilityLabel(ledgerText("PeriodLabel"))
            .accessibilityValue(model.period.title)
            .accessibilityIdentifier("accounting.period")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func result(_ scope: LedgerScope, _ proxy: ScrollViewProxy, _ wide: Bool) -> some View {
        if model.loading {
            ProgressView(ledgerText("Loading"))
                .frame(maxWidth: .infinity, minHeight: 136)
                .accessibilityIdentifier("accounting.loading")
        } else {
            VStack(alignment: .leading, spacing: 5) {
                Text(ledgerText((data.net ?? 0) < 0 ? "Loss" : "ProfitLabel"))
                    .font(AdminType.calloutBold).foregroundStyle(AdminSurface.secondaryText)
                LedgerAmount(value: data.net.map { LedgerFormat.decimal($0) } ?? "—", currency: data.currency)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("accounting.result")

            if scope.branch.isEmpty && model.period != .all {
                Text(ledgerText("GlobalCaution")).font(AdminType.callout)
            } else if !scope.branch.isEmpty && data.expenses.contains(where: { $0.isVoid }) {
                Text(ledgerText("VoidCaution")).font(AdminType.callout)
            }
            if data.hasFallback || data.incomplete {
                VStack(alignment: .leading, spacing: 0) {
                    Text(ledgerText(data.net == nil ? "LoadError" : "PartialReport")).font(AdminType.callout)
                    Button(ledgerText("Retry")) { model.bind(self.scope, force: true) }
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("accounting.retry")
            }

            VStack(spacing: 0) {
                Divider()
                operand("Revenue", value: data.income) { show(.ledger, proxy, wide) }
                Divider()
                operand("Expenses", value: data.cost) { show(.expenses, proxy, wide) }
                Divider()
            }
        }
        if scope.create {
            Button {
                searching = false
                guard scope == self.scope else { return }
                model.notice = nil
                model.sheet = .add(scope)
            } label: {
                Label(ledgerText("RecordExpense"), systemImage: "plus")
                    .font(AdminType.headline)
                    .frame(minHeight: 32)
                    .padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .buttonBorderShape(.capsule)
            .accessibilityIdentifier("accounting.create")
        } else if scope.branch.isEmpty && mayChoose {
            changeBranch
        }
    }

    private func operand(_ title: String, value: Double?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                LedgerLine(title: ledgerText(title), value: data.price(value))
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
                    .foregroundStyle(AdminSurface.secondaryText).accessibilityHidden(true)
            }
            .frame(minHeight: AdminSpacing.rowMinimumHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("accounting.open." + title)
    }

    private func show(_ next: LedgerMode, _ proxy: ScrollViewProxy, _ wide: Bool, filter: String? = nil) {
        searching = false
        mode = next
        if next == .ledger { ledgerSearch = "" }
        if next == .expenses { category = filter; expenseSearch = "" }
        if !wide || filter != nil {
            withAnimation(reduceMotion ? nil : AdminAnimation.fast) {
                proxy.scrollTo("register", anchor: .top)
            }
        }
        focusRegister = next
    }

    private func register(_ proxy: ScrollViewProxy, _ wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 4))
            layout {
                ForEach(LedgerMode.allCases) { item in
                    let selected = item == mode
                    Button {
                        searching = false
                        mode = item
                    } label: {
                        HStack {
                            Text(item.title).font(selected ? AdminType.headline : AdminType.body)
                            if compact && selected { Image(systemName: "checkmark").accessibilityHidden(true) }
                        }
                        .foregroundStyle(selected ? Color(uiColor: .ppAccentText) : AdminSurface.primaryText)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: compact ? .leading : .center)
                        .overlay(alignment: .bottom) {
                            if selected && !compact { Rectangle().fill(AdminSurface.primary).frame(height: 3) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityFocused($focusRegister, equals: item)
                    .accessibilityIdentifier("accounting.tab." + item.rawValue)
                }
            }
            .overlay(alignment: .bottom) { Divider() }
            .accessibilityElement(children: .contain)
            .id("register")

            if !model.loading {
                if mode == .analysis {
                    analysis(proxy, wide)
                } else {
                    entries
                }
            }
        }
    }

    private var entries: some View {
        let isExpense = mode == .expenses
        let query = isExpense ? $expenseSearch : $ledgerSearch
        let key = LedgerFormat.normalized(query.wrappedValue)
        let records = isExpense ? data.expenses : data.ledger
        let visible = records.filter { entry in
            (!isExpense || category == nil || category == entry.category) && (key.isEmpty || entry.index.contains(key))
        }
        let filtered = !key.isEmpty || (isExpense && category != nil)
        let failed = isExpense ? data.expensesFailed : data.ledgerFailed
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").accessibilityHidden(true)
                TextField(ledgerText(isExpense ? "SearchExpenses" : "SearchJournal"), text: query)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .focused($searching).submitLabel(.search)
                    .accessibilityHint(ledgerText("SearchHint"))
                if !query.wrappedValue.isEmpty {
                    Button { query.wrappedValue = "" } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                    }.accessibilityLabel(ledgerText("ClearSearch"))
                }
            }
            .padding(.leading, 12).padding(.trailing, 6)
            .frame(minHeight: 48)
            .background(AdminSurface.backgroundSecondary, in: RoundedRectangle(cornerRadius: AdminRadius.medium))
            .accessibilityIdentifier("accounting.search")
            if isExpense { categoryPicker }
            if data.limited {
                Text(ledgerText("RecordLimit")).font(AdminType.footnote).foregroundStyle(AdminSurface.secondaryText)
            }
            if failed {
                Text(ledgerText("RegisterError"))
                Button(ledgerText("Retry")) { model.bind(scope, force: true) }.frame(minHeight: 44)
            } else if visible.isEmpty {
                Text(ledgerText(filtered ? "NoMatch" : (isExpense ? "NoExpenses" : "NoTransactions")))
                    .font(AdminType.headline).padding(.top, 10)
                if filtered {
                    Button(ledgerText("ClearFilters")) {
                        category = nil
                        query.wrappedValue = ""
                    }.frame(minHeight: 44)
                } else {
                    Text(ledgerText("TryPeriod")).foregroundStyle(AdminSurface.secondaryText)
                }
            } else {
                Text("\(visible.count) " + ledgerText(filtered ? "Matches" : "Shown"))
                    .font(AdminType.footnote).foregroundStyle(AdminSurface.secondaryText)
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(visible) { entry in
                        Button {
                            guard let scope, scope == model.scope else { return }
                            searching = false
                            model.notice = nil
                            model.sheet = .details(entry, scope)
                        } label: { LedgerRow(entry: entry) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("accounting.entry." + entry.recordID)
                        Divider()
                    }
                }
            }
        }
    }

    private var categoryPicker: some View {
        let keys = Set(data.expenses.map(\.category) + data.groups.map(\.id) + LedgerCategory.choices).sorted()
        return Menu {
            Button(ledgerText("Filter_All")) { category = nil }
            ForEach(keys, id: \.self) { key in
                Button {
                    category = key
                } label: {
                    if category == key { Label(LedgerCategory.label(key), systemImage: "checkmark") }
                    else { Text(LedgerCategory.label(key)) }
                }
            }
        } label: {
            Label(category.map { LedgerCategory.label($0) } ?? ledgerText("AllCategories"),
                  systemImage: "line.3.horizontal.decrease.circle")
                .font(AdminType.headline).frame(minHeight: 44)
        }
    }

    @ViewBuilder private func analysis(_ proxy: ScrollViewProxy, _ wide: Bool) -> some View {
        LedgerLine(title: ledgerText("IncomeEntries"), value: data.incomeCount.map { String($0) } ?? "—")
        LedgerLine(title: ledgerText("AverageIncome"), value: data.price(data.average))
        LedgerLine(title: ledgerText("ProfitMargin"), value: data.percent(data.margin))
        LedgerLine(title: ledgerText("CostRatio"), value: data.percent(data.ratio))
        if data.limited || data.incomplete {
            Text(ledgerText("RecordLimit")).font(AdminType.footnote).foregroundStyle(AdminSurface.secondaryText)
        }
        Divider()
        Text(ledgerText("ByCategory")).font(AdminType.title3).accessibilityAddTraits(.isHeader)
        if data.groups.isEmpty { Text(ledgerText(data.cost == 0 ? "NoExpenses" : "NoBreakdown")) }
        ForEach(data.groups) { group in
            Button { show(.expenses, proxy, wide, filter: group.id) } label: {
                VStack(spacing: 8) {
                    LedgerLine(title: group.name, value: data.price(group.value))
                    if let share = group.share {
                        HStack {
                            ProgressView(value: min(1, max(0, share))).tint(AdminSurface.primary)
                                .accessibilityHidden(true)
                            Text(data.percent(share)).font(AdminType.footnote).monospacedDigit()
                        }
                    }
                }
                .frame(minHeight: 48).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityHint(ledgerText("OpenCategory"))
        }
    }
}

private struct LedgerAmount: View {
    let value: String
    let currency: String
    var body: some View {
        (Text(verbatim: "\u{2066}" + value + "\u{2069}").font(.largeTitle.bold()).monospacedDigit()
         + Text(verbatim: " " + currency).font(AdminType.headline).foregroundColor(AdminSurface.secondaryText))
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct LedgerLine: View {
    let title: String
    let value: String
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            Text(title).font(AdminType.body).multilineTextAlignment(.leading)
            if typeSize < .xxLarge { Spacer(minLength: 0) }
            Text(verbatim: value).font(.body.weight(.semibold)).monospacedDigit()
                .layoutPriority(1).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct LedgerRow: View {
    let entry: LedgerEntry
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        let stack = size >= .xxLarge || entry.displayAmount.count > 17
        let layout = stack ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.title).font(AdminType.headline).lineLimit(stack ? nil : 2)
                Text(entry.label + " · " + entry.stamp).font(AdminType.footnote)
                    .foregroundStyle(AdminSurface.secondaryText)
                if entry.pending {
                    Text(ledgerText("Pending")).font(AdminType.footnoteBold)
                }
                if entry.isVoid {
                    Text(ledgerText("StatusVoid")).font(AdminType.footnoteBold)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: entry.displayAmount)
                .font(.callout.weight(.semibold)).monospacedDigit()
                .strikethrough(entry.isVoid)
                .layoutPriority(1)
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        .contentShape(Rectangle())
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .combine)
    }
}


// MARK: - New expense

private struct AdminAddExpenseSheet: View {
    @ObservedObject var model: LedgerViewModel
    let target: LedgerScope
    @State private var amount = ""
    @State private var category = "other"
    @State private var note = ""
    @State private var saving = false
    @State private var failure: String?
    @State private var lastSubmission: Draft?
    @State private var requestKey = UUID().uuidString
    @State private var discard = false
    @FocusState private var focus: Field?
    @Environment(\.dismiss) private var dismiss

    private enum Field { case amount, note }
    private struct Draft: Equatable {
        let amount: Double
        let category: String
        let note: String
    }
    private var edited: Bool { !amount.isEmpty || !note.isEmpty || category != "other" }
    private var parsed: Double? { LedgerFormat.amount(amount) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(target.name).font(AdminType.title3)
                    Text(ledgerText("PostingToday")).font(AdminType.callout).foregroundStyle(AdminSurface.secondaryText)
                } header: { Text(ledgerText("PostingBranch")) }
                Section {
                    HStack {
                        TextField("0.00", text: $amount)
                            .font(.title.bold()).monospacedDigit()
                            .keyboardType(.decimalPad).focused($focus, equals: .amount)
                            .accessibilityLabel(ledgerText("Amount"))
                            .accessibilityIdentifier("accounting.amount")
                        Text(verbatim: "QAR").font(AdminType.headline)
                    }
                    if !amount.isEmpty && parsed == nil {
                        Text(ledgerText("AmountHelp")).font(AdminType.callout).foregroundStyle(AdminSurface.danger)
                    }
                    Picker(ledgerText("Category"), selection: $category) {
                        ForEach(LedgerCategory.choices, id: \.self) { key in
                            Text(LedgerCategory.label(key)).tag(key)
                        }
                    }
                    .pickerStyle(.navigationLink)
                    TextField(ledgerText("DescriptionPlaceholder"), text: $note, axis: .vertical)
                        .lineLimit(2...5).focused($focus, equals: .note)
                        .accessibilityLabel(ledgerText("Description"))
                } header: { Text(ledgerText("Amount")) }
                Section {
                    if let parsed {
                        LedgerLine(title: LedgerCategory.label(category),
                                   value: LedgerFormat.money(parsed, currency: "QAR"))
                    }
                    if let failure { LedgerFailure(message: failure) }
                    Button(action: save) {
                        HStack {
                            if saving { ProgressView().tint(.white) }
                            Text(ledgerText(saving ? "Saving" : "RecordExpense")).font(AdminType.headline)
                        }
                        .frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(parsed == nil || saving || note.count > 1000)
                    .accessibilityIdentifier("accounting.save")
                    if note.count > 1000 { Text(ledgerText("NoteLimit")).foregroundStyle(AdminSurface.danger) }
                }
            }
            .disabled(saving)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(ledgerText("AddExpense"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(ledgerText("CancelAction")) {
                        if edited { discard = true } else { dismiss() }
                    }
                    .disabled(saving)
                    .confirmationDialog(ledgerText("Discard"), isPresented: $discard, titleVisibility: .visible) {
                        Button(ledgerText("DiscardAction"), role: .destructive) { dismiss() }
                        Button(ledgerText("Continue"), role: .cancel) {}
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(ledgerText("DoneAction")) { focus = nil }
                }
            }
            .onAppear { if !edited && !UIAccessibility.isVoiceOverRunning { focus = .amount } }
        }
        .interactiveDismissDisabled(saving || edited)
    }

    private func save() {
        guard let parsed, !saving else { return }
        let draft = Draft(amount: parsed, category: category, note: note.trimmingCharacters(in: .whitespacesAndNewlines))
        if lastSubmission != draft {
            lastSubmission = draft
            requestKey = UUID().uuidString
        }
        focus = nil
        saving = true
        failure = nil
        model.record(amount: parsed, category: category, description: draft.note, at: target, key: requestKey) { error in
            saving = false
            guard target == model.scope else { return }
            if let error {
                failure = error.localizedDescription
            } else {
                model.notice = ledgerText("ExpenseSaved")
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                dismiss()
            }
        }
    }
}

// MARK: - Transaction and expense details

private struct LedgerReceipt: View {
    @ObservedObject var model: LedgerViewModel
    let entry: LedgerEntry
    let target: LedgerScope
    @Environment(\.dismiss) private var dismiss
    @State private var confirming = false
    @State private var voiding = false
    @State private var reason = ""
    @State private var lastReason: String?
    @State private var key = UUID().uuidString
    @State private var error: String?
    @State private var copied = false

    private var document: PPAccountingDocument? { entry.document }
    private var cleanReason: String { reason.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var knownUpdated: Bool {
        guard let latest = model.statement.expenses.first(where: { $0.id == entry.id }) else { return false }
        return latest.isVoid && !entry.isVoid
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(target.name + " · " + model.period.title).font(AdminType.calloutBold)
                        .foregroundStyle(AdminSurface.secondaryText)
                    LedgerAmount(value: LedgerFormat.decimal(entry.signedValue), currency: entry.currency)
                    Text(entry.title).font(AdminType.title3).textSelection(.enabled)
                    Divider()
                    if target.branch.isEmpty, let branch = document?.branchId, !branch.isEmpty {
                        field("PostingBranch", PPBranchContextManager.shared().localizedBranchName(forID: branch, fallback: branch))
                    }
                    field("TypeLabel", entry.label)
                    field("StatusLabel", entry.isVoid || knownUpdated ? ledgerText("StatusVoid") : status)
                    field("Timestamp", entry.stamp)
                    field("AccountingDate", document?.accountingDateKey)
                    if entry.isExpense { field("RecordedBy", entry.creator) }
                    field("Reference", document?.referenceNumber)
                    field("PaymentMethodLabel", paymentMethod)
                    field("Counterparty", document?.counterpartyName)
                    if document?.notes != entry.note { field("NotesLabel", document?.notes) }
                    if let number = document?.documentNumber, number != entry.recordID { field("VoucherID", number) }
                    field("RecordID", entry.recordID)
                    Button {
                        UIPasteboard.general.string = entry.recordID
                        copied = true
                    } label: {
                        Label(ledgerText(copied ? "IDCopied" : "CopyID"), systemImage: copied ? "checkmark" : "doc.on.doc")
                            .frame(minHeight: 44)
                    }
                    if entry.isExpense { voidSection }
                }
                .frame(maxWidth: 620, alignment: .leading)
                .padding(AdminSpacing.screenMargin)
                .frame(maxWidth: .infinity)
            }
            .background(AdminSurface.background)
            .navigationTitle(ledgerText(entry.isExpense ? "ExpenseReceipt" : "Transaction"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(ledgerText("Close")) { dismiss() }.disabled(voiding)
                }
            }
        }
        .interactiveDismissDisabled(voiding)
    }

    private var paymentMethod: String? {
        guard let method = document?.paymentMethod else { return nil }
        switch method.lowercased() {
        case "cash": return ledgerText("PayMethod_Cash")
        case "card": return ledgerText("PayMethod_Card")
        case "transfer", "bank_transfer": return ledgerText("PayMethod_Transfer")
        case "cheque", "check": return ledgerText("PayMethod_Cheque")
        default: return method
        }
    }

    private var status: String {
        let code = document?.status ?? "legacy"
        switch code.lowercased() {
        case "pending_approval": return ledgerText("Pending")
        case "paid": return ledgerText("PaidLabel")
        case "posted": return ledgerText("PostedLabel")
        case "draft": return ledgerText("DraftLabel")
        case "legacy", "": return ledgerText("Legacy")
        default: return code.replacingOccurrences(of: "_", with: " ")
        }
    }

    @ViewBuilder private func field(_ key: String, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text(ledgerText(key)).font(AdminType.footnote).foregroundStyle(AdminSurface.secondaryText)
                Text(verbatim: value).font(AdminType.bodyBold).textSelection(.enabled)
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private var voidSection: some View {
        if entry.isLegacy {
            Text(ledgerText("LegacyExpenseReadOnly")).font(AdminType.callout)
        } else if entry.isVoid || knownUpdated {
            Text(ledgerText("StatusVoid")).font(AdminType.headline)
        } else if model.eligible(entry) {
            Divider()
            Text(ledgerText("VoidExpense")).font(AdminType.headline)
            TextField(ledgerText("Reason"), text: $reason, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(2...4)
                .disabled(voiding).accessibilityIdentifier("accounting.voidReason")
            Text(ledgerText("ReasonHelp")).font(AdminType.footnote).foregroundStyle(AdminSurface.secondaryText)
            if let error { LedgerFailure(message: error) }
            Button(role: .destructive) { confirming = true } label: {
                HStack {
                    if voiding { ProgressView() }
                    Text(ledgerText("VoidExpense")).font(AdminType.headline)
                }.frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .disabled(voiding || !(3...500).contains(cleanReason.count))
            .accessibilityIdentifier("accounting.void")
            .confirmationDialog(ledgerText("ConfirmVoid"), isPresented: $confirming, titleVisibility: .visible) {
                Button(ledgerText("VoidExpense"), role: .destructive) { executeVoid() }
                Button(ledgerText("CancelAction"), role: .cancel) {}
            } message: {
                Text([target.name, entry.title, entry.displayAmount, entry.recordID, cleanReason,
                      ledgerText("VoidWarning")].joined(separator: "\n"))
            }
        } else if target.void && entry.canVoid {
            Text(ledgerText("Changed")).font(AdminType.callout)
        }
    }

    private func executeVoid() {
        guard !voiding, (3...500).contains(cleanReason.count) else { return }
        if lastReason != cleanReason {
            lastReason = cleanReason
            key = UUID().uuidString
        }
        voiding = true
        error = nil
        model.void(entry, reason: cleanReason, at: target, key: key) { failure in
            voiding = false
            guard target == model.scope else { return }
            if let failure {
                error = failure.localizedDescription
            } else {
                model.notice = ledgerText("ExpenseDeleted")
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                dismiss()
            }
        }
    }
}

private struct LedgerFailure: View {
    let message: String
    var body: some View {
        Text(message).font(AdminType.callout).foregroundStyle(AdminSurface.danger)
            .accessibilityIdentifier("accounting.failure")
            .onAppear { UIAccessibility.post(notification: .announcement, argument: message) }
    }
}

// MARK: - The preview, clipboard and system share sheet always use the same snapshot.

private struct AdminFinancialExportSheet: View {
    let report: LedgerReport
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(verbatim: report.text)
                    .font(AdminType.body).monospacedDigit().lineSpacing(6)
                    .textSelection(.enabled)
                    .frame(maxWidth: 640, alignment: .leading)
                    .padding(AdminSpacing.screenMargin)
                    .frame(maxWidth: .infinity)
            }
            .background(AdminSurface.background)
            .navigationTitle(ledgerText("ReportTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(ledgerText("Close")) { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                let layout = size >= .xxLarge ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    Button {
                        UIPasteboard.general.string = report.text
                        copied = true
                        UIAccessibility.post(notification: .announcement, argument: ledgerText("ExportSuccess"))
                    } label: {
                        Label(ledgerText(copied ? "ExportSuccess" : "CopyStatement"),
                              systemImage: copied ? "checkmark" : "doc.on.doc")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    ShareLink(item: report.text) {
                        Label(ledgerText("ShareStatement"), systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("accounting.share")
                }
                .font(AdminType.headline)
                .padding()
                .background(AdminSurface.surface)
            }
        }
    }
}
