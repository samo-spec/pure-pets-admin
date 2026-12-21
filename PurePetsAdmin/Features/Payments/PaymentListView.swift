//
//  PaymentListView.swift
//  PurePetsAdmin
//
//  Admin order management. The two layouts share one filtered, paginated list.
//

import SwiftUI
import FirebaseFirestore

// MARK: - Sendable Conformance

extension PPPaymentAdminRecord: @unchecked Sendable {}

// MARK: - Cached Financial Formatters (Zero Per-Cell Scroll Allocation)

@MainActor
private enum PaymentListFormatters {
    private static var currencyCache: [String: NumberFormatter] = [:]
    private static var relativeDateCache: [String: RelativeDateTimeFormatter] = [:]

    static func formatCurrency(_ value: Double, currencyCode rawCode: String?) -> String {
        let code = (rawCode?.isEmpty == false) ? rawCode! : "QAR"
        let lang = Language.currentLanguageCode() == "ar" ? "ar_QA" : "en_QA"
        let key = "\(lang)|\(code)"
        let formatter: NumberFormatter
        if let cached = currencyCache[key] {
            formatter = cached
        } else {
            let f = NumberFormatter()
            f.numberStyle = .currency
            f.currencyCode = code
            f.locale = Locale(identifier: lang)
            currencyCache[key] = f
            formatter = f
        }
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "%@ %.2f", code, value)
    }

    static func formatRelativeDate(_ date: Date) -> String {
        let lang = Language.currentLanguageCode() == "ar" ? "ar" : "en"
        let formatter: RelativeDateTimeFormatter
        if let cached = relativeDateCache[lang] {
            formatter = cached
        } else {
            let f = RelativeDateTimeFormatter()
            f.unitsStyle = .abbreviated
            f.locale = Locale(identifier: lang)
            relativeDateCache[lang] = f
            formatter = f
        }
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

// MARK: - Payment List ViewModel

@MainActor
final class PaymentListViewModel: ObservableObject {
    @Published private(set) var records: [PPPaymentAdminRecord] = []
    @Published private(set) var isLoading = false
    @Published private(set) var isRefreshing = false
    @Published var errorMessage: String? = nil
    @Published var searchText: String = ""
    @Published var selectedStatusFilter: String? = nil
    @Published var selectedDateRange: PPPaymentAdminDateRange = .all

    private var requestGeneration: UInt64 = 0
    private var nextCursor: DocumentSnapshot? = nil
    private let pageSize: Int = 20
    @Published private(set) var hasMorePages = false
    private var searchDebounceWorkItem: DispatchWorkItem?
    private var refreshWaiters: [CheckedContinuation<Void, Never>] = []

    var statusFilterKeys: [String] {
        PPPaymentAdminRecord.quickStatusFilterKeys() as? [String] ?? []
    }

    var statsTotal: Int { records.count }
    var statsPending: Int {
        records.filter { $0.workflowStatusKey() == "pending" }.count
    }
    var statsProcessing: Int {
        records.filter { $0.workflowStatusKey() == "processing" }.count
    }

    var hasActiveFilters: Bool {
        selectedStatusFilter != nil ||
        selectedDateRange != .all ||
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func statusDisplayTitle(_ key: String) -> String {
        key == "all"
            ? Language.get("PaymentMgmt_Filter_AllStatuses", alter: "كل الحالات")
            : PPPaymentAdminDisplayTitleForWorkflowStatus(key)
    }

    func invalidateQuery() {
        requestGeneration &+= 1
        records = []
        nextCursor = nil
        hasMorePages = false
        isLoading = true
        isRefreshing = false
        errorMessage = nil
        resumeRefreshWaiters()
    }

    func scheduleSearchReload() {
        searchDebounceWorkItem?.cancel()
        invalidateQuery()
        let work = DispatchWorkItem { [weak self] in
            self?.load()
        }
        searchDebounceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.38, execute: work)
    }

    func cancelPendingSearch() {
        searchDebounceWorkItem?.cancel()
        searchDebounceWorkItem = nil
    }

    func clearAllFilters() {
        cancelPendingSearch()
        searchText = ""
        selectedStatusFilter = nil
        selectedDateRange = .all
        load()
    }

    func load() {
        replacePage(refresh: false)
    }

    func refresh() {
        replacePage(refresh: true)
    }

    func refreshAsync() async {
        await withCheckedContinuation { continuation in
            refreshWaiters.append(continuation)
            if !isRefreshing {
                replacePage(refresh: true)
            }
        }
    }

    private func resumeRefreshWaiters() {
        guard !refreshWaiters.isEmpty else { return }
        let waiters = refreshWaiters
        refreshWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }

    private func replacePage(refresh: Bool) {
        requestGeneration &+= 1
        let generation = requestGeneration
        if !refresh { records = [] }
        isLoading = !refresh
        isRefreshing = refresh
        errorMessage = nil
        nextCursor = nil
        hasMorePages = false

        PPPaymentManagementService.shared().fetchOrders(
            with: buildFilters(), pageSize: pageSize, startAfter: nil
        ) { [weak self] records, cursor, error in
            DispatchQueue.main.async {
                guard let self, self.requestGeneration == generation else { return }
                self.isLoading = false
                self.isRefreshing = false
                defer { self.resumeRefreshWaiters() }
                if let error {
                    self.errorMessage = error.localizedDescription
                    return
                }
                var seen = Set<String>()
                self.records = records.filter { seen.insert($0.orderId).inserted }
                self.nextCursor = cursor
                self.hasMorePages = cursor != nil
            }
        }
    }

    func loadMoreIfNeeded() {
        guard !isLoading, !isRefreshing, hasMorePages, let cursor = nextCursor else { return }
        let generation = requestGeneration
        isLoading = true
        PPPaymentManagementService.shared().fetchOrders(
            with: buildFilters(), pageSize: pageSize, startAfter: cursor
        ) { [weak self] records, cursor, error in
            DispatchQueue.main.async {
                guard let self, self.requestGeneration == generation else { return }
                self.isLoading = false
                if let error {
                    self.errorMessage = error.localizedDescription
                    return
                }
                var seen = Set(self.records.map(\.orderId))
                self.records.append(contentsOf: records.filter { seen.insert($0.orderId).inserted })
                self.hasMorePages = cursor != nil && cursor?.documentID != self.nextCursor?.documentID
                self.nextCursor = cursor
            }
        }
    }

    func toggleStatusFilter(_ key: String) {
        selectedStatusFilter = key == "all" ? nil : key
        load()
    }

    func toggleMetricTriage(_ key: String) {
        let activeKey = selectedStatusFilter ?? "all"
        if key == "all" {
            guard activeKey != "all" else { return }
            selectedStatusFilter = nil
        } else {
            selectedStatusFilter = (activeKey == key) ? nil : key
        }
        load()
    }

    func setDateRange(_ range: PPPaymentAdminDateRange) {
        selectedDateRange = range
        load()
    }

    private func buildFilters() -> PPPaymentManagementFilters {
        let filters = PPPaymentManagementFilters()
        filters.statusKey = selectedStatusFilter ?? ""
        filters.searchText = searchText.isEmpty ? "" : searchText
        filters.dateRange = selectedDateRange
        return filters
    }
}

// MARK: - Orders

struct AdminPaymentListView: View {
    let session: AdminSession
    var onDismiss: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @StateObject private var viewModel = PaymentListViewModel()
    @State private var selectedOrderID: String?
    @State private var compact = false
    @State private var visibleOrderID: String?
    @State private var layoutAnchorID: String?
    @FocusState private var searchFocused: Bool

    init(session: AdminSession, onDismiss: (() -> Void)? = nil) {
        self.session = session
        self.onDismiss = onDismiss
    }

    private var usesRegularGrid: Bool {
        horizontalSizeClass == .regular && !dynamicTypeSize.isAccessibilitySize
    }

    private var activeStatusKey: String { viewModel.selectedStatusFilter ?? "all" }
    private var busy: Bool { viewModel.isLoading || viewModel.isRefreshing }
    private var unavailableMetrics: Bool {
        viewModel.records.isEmpty && (busy || viewModel.errorMessage != nil)
    }

    // On short screens the filters move with the list so the results remain reachable.
    private var scrollsFilters: Bool {
        verticalSizeClass == .compact || dynamicTypeSize.isAccessibilitySize
    }

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                navigationBar
                if !scrollsFilters { filters }
                ScrollView {
                    VStack(spacing: 0) {
                        if scrollsFilters { filters }
                        if let error = viewModel.errorMessage, !viewModel.records.isEmpty {
                            AdminErrorBanner(message: error) { viewModel.refresh() }
                                .padding(.horizontal, 16)
                                .padding(.top, 8)
                        }
                        contentArea
                    }
                    .padding(.bottom, PPStatusBarHelper.safeAreaBottomInset + 16)
                }
                .scrollPosition(id: $visibleOrderID, anchor: .top)
                .scrollDismissesKeyboard(.interactively)
                .refreshable { await viewModel.refreshAsync() }
                .onChange(of: compact) {
                    // The same record IDs are scroll targets in both layouts.
                    defer { layoutAnchorID = nil }
                    guard let id = layoutAnchorID, id != viewModel.records.first?.orderId else { return }
                    proxy.scrollTo(id, anchor: .top)
                }
            }
        }
        .background(AdminSurface.background)
        .ignoresSafeArea(.container, edges: .vertical)
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .background(paymentDetailPushLink)
        .onAppear {
            if viewModel.records.isEmpty && !busy && !viewModel.hasMorePages {
                viewModel.load()
            }
        }
        .accessibilityIdentifier("admin.payments.workspace")
    }

    private var navigationBar: some View {
        HStack(spacing: 3) {
            Button(action: handleBackAction) {
                Image(systemName: "chevron.backward")
                    .font(.system(size: 19, weight: .medium))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Language.get("Back", alter: "رجوع"))

            Text(Language.get("Admin_SideNav_Orders_Title", alter: "الطلبات"))
                .font(dynamicTypeSize.isAccessibilitySize ? AdminType.title3 : AdminType.title)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                UISelectionFeedbackGenerator().selectionChanged()
                layoutAnchorID = visibleOrderID
                compact.toggle()
            } label: {
                Image(systemName: compact ? "shippingbox" : "list.bullet")
                    .font(.system(size: 19, weight: .medium))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(compact
                ? Language.get("AdminOrders_ShowPhotos", alter: "عرض صور المنتجات")
                : Language.get("AdminOrders_ShowCompact", alter: "عرض القائمة المختصرة"))
            .accessibilityIdentifier("admin.payments.layout")

            Button {
                searchFocused = false
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                viewModel.refresh()
            } label: {
                ZStack {
                    if busy {
                        ProgressView().tint(AdminSurface.primary)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 19, weight: .medium))
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .disabled(busy)
            .accessibilityLabel(Language.get("Refresh", alter: "تحديث"))
            .accessibilityIdentifier("admin.payments.refresh")
        }
        .buttonStyle(.plain)
        .foregroundStyle(AdminSurface.primaryText)
        .padding(.horizontal, 10)
        .padding(.top, PPStatusBarHelper.statusBarHeight + 2)
        .padding(.bottom, 8)
        .background(AdminSurface.surface)
    }

    private var filters: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                searchField
                dateRangeMenu
            }
            .padding(.horizontal, 16)
            statusFilterRail
        }
        .background(AdminSurface.surface)
        .overlay(alignment: .bottom) { Divider().accessibilityHidden(true) }
    }

    private var searchField: some View {
        // Only user edits debounce. Clearing all filters already issues one load.
        let text = Binding<String>(
            get: { viewModel.searchText },
            set: { value in
                guard viewModel.searchText != value else { return }
                viewModel.searchText = value
                viewModel.scheduleSearchReload()
            }
        )
        let hint = Language.get("AdminOrders_Search", alter: "رقم الطلب، العميل أو الدفع")
        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(AdminSurface.secondaryText)
                .accessibilityHidden(true)
            TextField(hint, text: text)
                .font(AdminType.calloutBold)
                .foregroundStyle(AdminSurface.primaryText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($searchFocused)
                .onSubmit { searchFocused = false }
                .accessibilityLabel(hint)
                .accessibilityIdentifier("admin.payments.search")
            if !viewModel.searchText.isEmpty {
                Button {
                    text.wrappedValue = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(AdminSurface.secondaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Language.get("Clear", alter: "مسح"))
            }
        }
        .padding(.leading, 13)
        .padding(.trailing, viewModel.searchText.isEmpty ? 12 : 0)
        .frame(minHeight: 44)
        .background(Color(uiColor: .secondarySystemFill), in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(searchFocused ? AdminSurface.primary : .clear, lineWidth: 1.5)
                .allowsHitTesting(false)
        }
    }

    private var dateRangeMenu: some View {
        let filtered = viewModel.selectedDateRange != .all
        let title = dateRangeTitle(viewModel.selectedDateRange)
        return Menu {
            ForEach(dateRangeOptions, id: \.self) { range in
                Button {
                    searchFocused = false
                    guard range != viewModel.selectedDateRange else { return }
                    viewModel.cancelPendingSearch()
                    viewModel.setDateRange(range)
                } label: {
                    if range == viewModel.selectedDateRange {
                        Label(dateRangeTitle(range), systemImage: "checkmark")
                    } else {
                        Text(dateRangeTitle(range))
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: filtered && dynamicTypeSize.isAccessibilitySize ? "calendar.badge.checkmark" : "calendar")
                    .font(.system(size: 18, weight: .medium))
                if filtered && !dynamicTypeSize.isAccessibilitySize {
                    Text(title).font(AdminType.subheadlineBold).lineLimit(1)
                }
            }
            .foregroundStyle(filtered ? AdminSurface.primary : AdminSurface.primaryText)
            .padding(.horizontal, filtered ? 11 : 0)
            .frame(minWidth: 46, minHeight: 44)
            .background(filtered ? AdminSurface.primary.opacity(0.11) : Color(uiColor: .secondarySystemFill),
                        in: RoundedRectangle(cornerRadius: 14))
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel(Language.get("AdminOrders_UpdatedDate", alter: "تاريخ آخر تحديث"))
        .accessibilityValue(title)
        .accessibilityIdentifier("admin.payments.dateRange")
    }

    private var statusFilterRail: some View {
        ViewThatFits(in: .horizontal) {
            statusOptions
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) { statusOptions }
                    .onChange(of: activeStatusKey, initial: true) {
                        let target = isOtherStatus ? "more" : activeStatusKey
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                            proxy.scrollTo(target, anchor: .center)
                        }
                    }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("admin.payments.statusRail")
    }

    private var isOtherStatus: Bool {
        !["all", "pending", "processing"].contains(activeStatusKey)
    }

    private var statusOptions: some View {
        HStack(spacing: 0) {
            scope("all", title: Language.get("All", alter: "الكل"))
            Spacer(minLength: 12)
            scope("pending", title: viewModel.statusDisplayTitle("pending"), count: viewModel.statsPending)
            Spacer(minLength: 12)
            scope("processing", title: viewModel.statusDisplayTitle("processing"), count: viewModel.statsProcessing)
            Spacer(minLength: 12)
            Menu {
                ForEach(viewModel.statusFilterKeys, id: \.self) { key in
                    Button {
                        searchFocused = false
                        guard activeStatusKey != key else { return }
                        viewModel.cancelPendingSearch()
                        viewModel.toggleStatusFilter(key)
                    } label: {
                        if activeStatusKey == key {
                            Label(viewModel.statusDisplayTitle(key), systemImage: "checkmark")
                        } else {
                            Text(viewModel.statusDisplayTitle(key))
                        }
                    }
                }
            } label: {
                scopeLabel(
                    title: isOtherStatus ? viewModel.statusDisplayTitle(activeStatusKey)
                        : Language.get("AdminOrders_More", alter: "المزيد"),
                    selected: isOtherStatus, more: true
                )
            }
            .accessibilityLabel(viewModel.statusDisplayTitle("all"))
            .accessibilityValue(viewModel.statusDisplayTitle(activeStatusKey))
            .accessibilityIdentifier("admin.payments.moreStatuses")
            .id("more")
        }
        .padding(.horizontal, 16)
        .buttonStyle(.plain)
    }

    private func scope(_ key: String, title: String, count: Int? = nil) -> some View {
        let selected = activeStatusKey == key
        // Only loaded results are counted. A different status has an unknown total.
        let showCount = activeStatusKey == "all" || selected
        let number = showCount ? count.map { unavailableMetrics ? "—" : String($0) } : nil
        return Button {
            searchFocused = false
            guard key != "all" || !selected else { return }
            viewModel.cancelPendingSearch()
            UISelectionFeedbackGenerator().selectionChanged()
            viewModel.toggleMetricTriage(key)
        } label: {
            scopeLabel(title: title, selected: selected, number: number)
        }
        .accessibilityLabel(title)
        .accessibilityValue(number ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("admin.payments.status.\(key)")
        .id(key)
    }

    private func scopeLabel(title: String, selected: Bool, number: String? = nil, more: Bool = false) -> some View {
        HStack(spacing: 6) {
            Text(title).font(more ? AdminType.calloutBold : AdminType.bodyBold)
            if let number {
                Text(verbatim: number)
                    .font(AdminType.footnoteBold)
                    .monospacedDigit()
                    .padding(.horizontal, 5)
                    .frame(minWidth: 21, minHeight: 21)
                    .background(selected ? AdminSurface.primary.opacity(0.1) : Color(uiColor: .tertiarySystemFill),
                                in: RoundedRectangle(cornerRadius: 7))
            }
            if more {
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .medium))
            }
        }
        .foregroundStyle(selected ? AdminSurface.primary : AdminSurface.secondaryText)
        .fixedSize(horizontal: true, vertical: true)
        .frame(minWidth: 44, minHeight: 47)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            Capsule().fill(selected ? AdminSurface.primary : Color.clear).frame(height: 3)
        }
    }

    private var loadedTitle: String {
        let total = viewModel.statsTotal
        if total == 1 { return Language.get("AdminOrders_LoadedOne", alter: "طلب واحد محمّل") }
        if total == 2 { return Language.get("AdminOrders_LoadedTwo", alter: "طلبان محمّلان") }
        let format = (3...10).contains(total % 100)
            ? Language.get("AdminOrders_LoadedFew", alter: "%ld طلبات محمّلة")
            : Language.get("AdminOrders_Loaded", alter: "%ld طلبًا محمّلًا")
        return String(format: format, total)
    }

    private var summary: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Text(loadedTitle)
                .font(AdminType.footnoteBold)
                .foregroundStyle(AdminSurface.primaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
            if viewModel.hasActiveFilters {
                Button {
                    searchFocused = false
                    viewModel.clearAllFilters()
                } label: {
                    Text(Language.get("AdminOrders_ClearFilters", alter: "مسح الفلاتر"))
                        .font(AdminType.subheadlineBold)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(AdminSurface.primary)
                .accessibilityIdentifier("admin.payments.clearFilters")
            } else {
                Text(Language.get("AdminOrders_UpdatedFirst", alter: "حسب آخر تحديث"))
                    .font(AdminType.footnote)
                    .foregroundStyle(AdminSurface.secondaryText)
            }
        }
        .padding(.horizontal, 20)
        .frame(minHeight: 38)
        .accessibilityIdentifier("admin.payments.triageTray")
    }

    @ViewBuilder private var contentArea: some View {
        if !viewModel.records.isEmpty {
            summary
            ordersGridOrList
        } else if busy {
            VStack(spacing: 10) {
                ForEach(0..<5, id: \.self) { _ in
                    HStack(spacing: 12) {
                        if !compact {
                            RoundedRectangle(cornerRadius: 14).frame(width: 60, height: 60)
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            Capsule().frame(maxWidth: 165).frame(height: 14)
                            Capsule().frame(height: 11)
                            Capsule().frame(maxWidth: 110).frame(height: 11)
                        }
                    }
                    .foregroundStyle(Color(uiColor: .tertiarySystemFill))
                    .padding(16)
                    .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18))
                }
            }
            .padding(16)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Language.get("AdminOrders_Loading", alter: "جارٍ تحميل الطلبات"))
        } else if let error = viewModel.errorMessage {
            AdminEmptyStateView(
                symbol: "exclamationmark.triangle",
                title: Language.get("AdminOrders_LoadFailed", alter: "تعذّر تحميل الطلبات"),
                subtitle: error,
                actionTitle: Language.get("Refresh", alter: "تحديث"),
                action: { viewModel.refresh() }
            )
            .padding(.horizontal, 16)
        } else if viewModel.hasMorePages {
            if viewModel.hasActiveFilters { summary }
            loadMoreButton
        } else {
            AdminEmptyStateView(
                symbol: viewModel.hasActiveFilters ? "magnifyingglass" : "shippingbox",
                title: Language.get("PaymentMgmt_No_Orders", alter: "لا توجد طلبات"),
                subtitle: viewModel.hasActiveFilters
                    ? Language.get("PaymentMgmt_No_Orders_Sub", alter: "لا توجد طلبات مطابقة")
                    : Language.get("AdminOrders_Empty", alter: "ستظهر الطلبات هنا عند وصولها."),
                actionTitle: viewModel.hasActiveFilters
                    ? Language.get("AdminOrders_ClearFilters", alter: "مسح الفلاتر")
                    : Language.get("Refresh", alter: "تحديث"),
                action: {
                    searchFocused = false
                    if viewModel.hasActiveFilters { viewModel.clearAllFilters() }
                    else { viewModel.refresh() }
                }
            )
            .padding(.horizontal, 16)
        }
    }

    private var ordersGridOrList: some View {
        let items = Array(viewModel.records.enumerated())
        return VStack(spacing: 10) {
            if usesRegularGrid {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 2),
                    spacing: 12
                ) {
                    ForEach(items, id: \.element.orderId) { index, record in
                        orderRowButton(record: record, index: index)
                    }
                }
                .scrollTargetLayout()
            } else {
                LazyVStack(spacing: compact ? 0 : 9) {
                    ForEach(items, id: \.element.orderId) { index, record in
                        orderRowButton(record: record, index: index)
                    }
                }
                .scrollTargetLayout()
            }
            if viewModel.isLoading {
                ProgressView().tint(AdminSurface.primary).padding(.vertical, 14)
            } else if viewModel.hasMorePages {
                loadMoreButton
            }
        }
        .padding(.horizontal, 16)
    }

    // A bounded server scan can return an empty page with a usable cursor.
    private var loadMoreButton: some View {
        Button(Language.get("Community_Admin_LoadMore", alter: "تحميل المزيد")) {
            viewModel.loadMoreIfNeeded()
        }
        .font(AdminType.headline)
        .frame(maxWidth: .infinity, minHeight: 44)
        .padding(.vertical, 8)
    }

    private func orderRowButton(record: PPPaymentAdminRecord, index: Int) -> some View {
        Button {
            searchFocused = false
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            selectedOrderID = record.orderId
        } label: {
            PaymentOrderCard(
                record: record,
                compact: compact,
                first: usesRegularGrid || index == 0,
                last: usesRegularGrid || index == viewModel.records.count - 1
            )
        }
        .buttonStyle(OrderPressStyle())
        .accessibilityIdentifier("admin.payments.order.\(record.orderId)")
        .onAppear {
            if index >= viewModel.records.count - 4 {
                viewModel.loadMoreIfNeeded()
            }
        }
    }

    // MARK: - Navigation Destination Seam (Preserved)

    private var paymentDetailPushLink: some View {
        NavigationLink(
            destination: paymentDetailDestination,
            isActive: Binding(
                get: { selectedOrderID != nil },
                set: { isActive in
                    if !isActive {
                        selectedOrderID = nil
                    }
                }
            )
        ) {
            EmptyView()
        }
        .hidden()
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var paymentDetailDestination: some View {
        if let orderID = selectedOrderID {
            AdminPaymentDetailView(orderID: orderID, session: session) {
                selectedOrderID = nil
            }
            .navigationBarHidden(true)
        } else {
            EmptyView()
        }
    }

    private func handleBackAction() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if let onDismiss = onDismiss {
            onDismiss()
        } else {
            dismiss()
            PPAdminNavigationFallback.popOrDismiss()
        }
    }

    private var dateRangeOptions: [PPPaymentAdminDateRange] {
        [.all, .today, .last7Days, .last30Days, .last90Days]
    }

    private func dateRangeTitle(_ range: PPPaymentAdminDateRange) -> String {
        switch range {
        case .all:
            return Language.get("DateRange_All", alter: "الكل")
        case .today:
            return Language.get("DateRange_Today", alter: "اليوم")
        case .last7Days:
            return Language.get("DateRange_7Days", alter: "٧ أيام")
        case .last30Days:
            return Language.get("DateRange_30Days", alter: "٣٠ يوم")
        case .last90Days:
            return Language.get("DateRange_90Days", alter: "٩٠ يوم")
        @unknown default:
            return Language.get("DateRange_All", alter: "الكل")
        }
    }
}

// MARK: - Order rows

private struct OrderPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.986 : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: configuration.isPressed)
    }
}

private struct PaymentOrderCard: View {
    let record: PPPaymentAdminRecord
    let compact: Bool
    let first: Bool
    let last: Bool

    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.colorSchemeContrast) private var contrast

    private var largeText: Bool { textSize.isAccessibilitySize }
    private var secondaryInk: Color {
        contrast == .increased ? AdminSurface.primaryText : AdminSurface.secondaryText
    }

    private var isCashMethod: Bool {
        let m = (record.paymentMethodId as String? ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let p = (record.paymentProvider as String? ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return m.contains("cash") || m == "cod" || p.contains("cash")
    }

    private var methodTitle: String {
        if record.wholesaleRequest { return Language.get("OrderFlow_Wholesale", alter: "") }
        let rawMethod = record.paymentMethodId as String? ?? ""
        let resolved = PPPaymentAdminDisplayTitleForPaymentMethod(rawMethod)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !resolved.isEmpty { return resolved }
        let provider = (record.paymentProvider as String? ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return isCashMethod
            ? Language.get("PaymentMgmt_Method_Cash", alter: "نقدًا")
            : (provider.isEmpty ? "QIB" : provider)
    }

    private var methodSymbol: String {
        record.wholesaleRequest ? "storefront" : (isCashMethod ? "banknote" : "creditcard.fill")
    }

    private var customerName: String {
        let name = (record.userDisplayName as String? ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        return (record.userEmail as String? ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var formattedAmount: String {
        let amount = PaymentListFormatters.formatCurrency(
            record.reviewedTotal?.doubleValue ?? record.totalAmount,
            currencyCode: record.currency as String?
        )
        guard record.reviewedTotal != nil else { return amount }
        return Language.get("OrderReview_revised", alter: "Revised total") + " " + amount
    }

    // The row shows order age. Date filters and list ordering use the last update.
    private var relativeTime: String {
        guard let created = record.createdAt as Date? else { return "" }
        return PaymentListFormatters.formatRelativeDate(created)
    }

    private var rowShape: UnevenRoundedRectangle {
        let top: CGFloat = !compact || first ? 18 : 0
        let bottom: CGFloat = !compact || last ? 18 : 0
        return UnevenRoundedRectangle(
            topLeadingRadius: top, bottomLeadingRadius: bottom,
            bottomTrailingRadius: bottom, topTrailingRadius: top, style: .continuous
        )
    }

    var body: some View {
        // Restrict both the summary and its photos to the same staff-visible snapshot.
        let items = record.officialOrderItems as? [[String: Any]] ?? []
        let separator = Language.isRTL() ? "، " : ", "
        let products = items.prefix(3).compactMap { AdminOrderItemSnapshot.name($0) }
            .joined(separator: separator)
        let status = record.workflowStatusKey()
        let time = relativeTime
        let customer = customerName
        let method = methodTitle
        let amount = formattedAmount
        let reference = record.displayOrderReference()
        let hasRequest = record.hasOpenRequests()
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: largeText ? .top : .center, spacing: 12) {
                if !compact {
                    OrderThumbnails(items: items)
                }
                VStack(alignment: .leading, spacing: compact ? 4 : 2) {
                    referenceLine(reference: reference, amount: amount)
                    statusLine(key: status, time: time, method: method)
                    if compact {
                        compactSummary(customer: customer, products: products)
                    } else {
                        if !products.isEmpty {
                            Text(verbatim: products)
                                .font(AdminType.calloutBold)
                                .lineLimit(largeText ? nil : 2)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.vertical, 1)
                        }
                        customerLine(customer: customer, method: method)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if record.reviewCapturedAmount != nil {
                ReviewedOrderRefundSummary(record: record)
            }
            if hasRequest {
                Label(Language.get("PaymentMgmt_Open_Request", alter: "طلب مفتوح"),
                      systemImage: "exclamationmark.bubble")
                    .font(AdminType.footnoteBold)
                    .foregroundStyle(contrast == .increased ? AdminSurface.primaryText : AdminSurface.crimson)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .multilineTextAlignment(.leading)
        .foregroundStyle(AdminSurface.primaryText)
        .padding(.horizontal, 14)
        .padding(.vertical, compact ? 12 : 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AdminSurface.surface, in: rowShape)
        .overlay {
            if !compact {
                rowShape.strokeBorder(
                    contrast == .increased ? AdminSurface.primaryText.opacity(0.55) : AdminSurface.hairline,
                    lineWidth: contrast == .increased ? 1.2 : 0.8
                )
            }
        }
        .overlay(alignment: .bottom) {
            if compact && !last { Divider().padding(.horizontal, 14) }
        }
        .contentShape(rowShape)
        .accessibilityElement(children: .combine)
    }

    private func referenceLine(reference: String, amount: String) -> some View {
        let orderNumber = Text(verbatim: reference)
            .font(compact ? AdminType.headlineBold : Font.custom("Beiruti-Bold", size: 19, relativeTo: .headline))
            .environment(\.layoutDirection, .leftToRight)
        let total = Text(verbatim: amount)
            .font(compact ? AdminType.headlineBold : AdminType.title3Bold)
            .monospacedDigit()
            .environment(\.layoutDirection, record.reviewedTotal != nil && Language.isRTL() ? .rightToLeft : .leftToRight)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                orderNumber.fixedSize()
                Spacer(minLength: 8)
                total.fixedSize()
            }
            VStack(alignment: .leading, spacing: 2) {
                orderNumber.fixedSize(horizontal: false, vertical: true)
                total.fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func statusLine(key: String, time: String, method: String) -> some View {
        let status = OrderWorkflowLabel(key: key, parcelTitle: record.parcelProgressTitle
            ?? record.singleParcelStatus.map { PPPaymentAdminDisplayTitleForOrderStatus($0) })
        let metadata = (compact ? [time, method] : [time]).filter { !$0.isEmpty }.joined(separator: " · ")
        let detail = Text(verbatim: metadata)
            .font(AdminType.footnote)
            .foregroundStyle(secondaryInk)
            .accessibilityLabel(time.isEmpty ? metadata : Language.get("PaymentMgmt_Field_Created", alter: "تاريخ الإنشاء") + " " + metadata)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                status.fixedSize()
                if !metadata.isEmpty {
                    if compact {
                        Spacer(minLength: 0)
                    } else {
                        Text("·").foregroundStyle(secondaryInk).accessibilityHidden(true)
                    }
                    detail.fixedSize()
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                status
                if !metadata.isEmpty { detail }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func compactSummary(customer: String, products: String) -> some View {
        let text = [customer, products].filter { !$0.isEmpty }.joined(separator: " · ")
        if !text.isEmpty {
            Text(verbatim: text)
                .font(AdminType.subheadline)
                .foregroundStyle(secondaryInk)
                .lineLimit(largeText ? nil : 1)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func customerLine(customer: String, method: String) -> some View {
        let buyer = Text(verbatim: customer)
        let payment = HStack(spacing: 4) {
            Image(systemName: methodSymbol)
                .font(.system(size: 13, weight: .medium))
                .accessibilityHidden(true)
            Text(verbatim: method)
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                if !customer.isEmpty {
                    buyer.fixedSize()
                    Text("·").accessibilityHidden(true)
                }
                payment.fixedSize()
            }
            VStack(alignment: .leading, spacing: 1) {
                if !customer.isEmpty { buyer.lineLimit(largeText ? nil : 2) }
                payment
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .font(AdminType.footnote)
        .foregroundStyle(secondaryInk)
    }
}

struct ReviewedOrderRefundSummary: View {
    let record: PPPaymentAdminRecord

    private func amount(_ value: Double) -> String {
        PaymentListFormatters.formatCurrency(value, currencyCode: record.currency)
    }

    var body: some View {
        if let captured = record.reviewCapturedAmount {
            VStack(alignment: .leading, spacing: 2) {
                Text(Language.get("OrderReview_captured", alter: "Captured") + " " + amount(captured.doubleValue))
                if record.settledRefundAmount > 0 {
                    Text(Language.get("OrderReview_settled", alter: "Refunded") + " " + amount(record.settledRefundAmount))
                }
                if record.reviewRefundRemaining > 0 {
                    Text(Language.get("OrderReview_refund", alter: "Refund due") + " " + amount(record.reviewRefundRemaining))
                        .font(AdminType.footnoteBold)
                } else {
                    Text(Language.get("OrderReview_complete", alter: "Review refund settled"))
                        .font(AdminType.footnoteBold)
                }
            }
            .font(AdminType.footnote)
            .foregroundStyle(AdminSurface.primaryText)
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
        }
    }
}

private struct OrderWorkflowLabel: View {
    let key: String
    let parcelTitle: String?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    // The record's workflow key supplies the text. Color and symbol only reinforce it.
    private var appearance: (symbol: String, tint: Color) {
        let dark = colorScheme == .dark
        let success = dark ? Color.mint : Color(red: 0.03, green: 0.45, blue: 0.35)
        let progress = dark ? Color(red: 0.58, green: 0.76, blue: 1) : Color(red: 0.13, green: 0.36, blue: 0.65)
        let review = dark ? Color(red: 0.78, green: 0.67, blue: 1) : Color(red: 0.43, green: 0.30, blue: 0.63)
        let problem = dark ? Color(red: 1, green: 0.56, blue: 0.64) : Color(red: 0.70, green: 0.14, blue: 0.23)
        if parcelTitle != nil { return ("shippingbox", progress) }
        if key.contains("refund") { return ("arrow.uturn.backward.circle", review) }
        if key == "accepted_for_processing" { return ("storefront", review) }
        if PPPaymentAdminRecord.isCancelledLikeStatus(key) { return ("xmark.circle", problem) }
        if PPPaymentAdminRecord.isFailureLikeStatus(key) || key == "rejected" {
            return ("exclamationmark.triangle", problem)
        }
        if PPPaymentAdminRecord.isDeliveredLikeStatus(key) { return ("checkmark.circle", success) }
        if PPPaymentAdminRecord.isShippedLikeStatus(key) || key == "picked_up" {
            return ("truck.box", progress)
        }
        if PPPaymentAdminRecord.isProcessingLikeStatus(key) { return ("shippingbox", progress) }
        if key == "delivery_requested" || key == "delivery_assigned" { return ("truck.box", progress) }
        if key == "awaiting_handover" || key == "ready" { return ("shippingbox", progress) }
        if key == "paid" { return ("creditcard", success) }
        return ("clock", dark ? Color(red: 0.97, green: 0.73, blue: 0.40) : Color(red: 0.58, green: 0.31, blue: 0))
    }

    var body: some View {
        let style = appearance
        return HStack(spacing: 6) {
            Image(systemName: style.symbol)
                .font(.system(size: 14, weight: .medium))
                .accessibilityHidden(true)
            Text(parcelTitle ?? PPPaymentAdminDisplayTitleForWorkflowStatus(key))
                .font(AdminType.subheadlineBold)
        }
        .foregroundStyle(contrast == .increased ? AdminSurface.primaryText : style.tint)
    }
}

private struct OrderThumbnails: View {
    let items: [[String: Any]]

    var body: some View {
        let urls = items.prefix(2).compactMap { AdminOrderItemSnapshot.imageURL($0) }
        return ZStack {
            if urls.count == 2 {
                thumbnail(urls[0], side: 45, radius: 13)
                    .frame(width: 63, height: 65, alignment: .topLeading)
                thumbnail(urls[1], side: 42, radius: 10)
                    .padding(2)
                    .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 12))
                    .frame(width: 63, height: 65, alignment: .bottomTrailing)
            } else {
                thumbnail(urls.first, side: 60, radius: 14)
            }
        }
        .frame(width: 63, height: 65)
        .accessibilityHidden(true)
    }

    private func thumbnail(_ url: String?, side: CGFloat, radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return AdminRemoteImage(urlString: url, contentMode: .fit, targetSize: CGSize(width: 64, height: 64)) {
            ZStack {
                AdminSurface.control
                Image(systemName: "shippingbox")
                    .font(.system(size: side * 0.36, weight: .medium))
                    .foregroundStyle(AdminSurface.secondaryText)
            }
        }
        .id(url)
        .frame(width: side, height: side)
        .background(Color.white)
        .clipShape(shape)
        .overlay { shape.strokeBorder(AdminSurface.hairline, lineWidth: 0.7) }
    }
}

// MARK: - ObjC Hosting Bridge

@objc public final class PaymentListHostingController: AdminPaymentListHostingController {
    convenience init(session: AdminSession) {
        self.init(nibName: nil, bundle: nil)
    }
}
