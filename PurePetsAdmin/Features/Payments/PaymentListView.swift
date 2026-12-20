//
//  PaymentListView.swift
//  PurePetsAdmin
//
//  AXIOM OMEGA Settlement Command Cockpit — interactive KPI triage tray,
//  unified search + date toolbar, scroll-synced status rail, high-signal
//  financial order cards, adaptive iPad 2-column grid, cached formatters.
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

// MARK: - Payment List View

struct AdminPaymentListView: View {
    let session: AdminSession
    var onDismiss: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @StateObject private var viewModel = PaymentListViewModel()
    @State private var selectedOrderID: String?
    @State private var lastObservedSearch: String = ""

    init(session: AdminSession, onDismiss: (() -> Void)? = nil) {
        self.session = session
        self.onDismiss = onDismiss
    }

    private var usesRegularGrid: Bool {
        horizontalSizeClass == .regular && !dynamicTypeSize.isAccessibilitySize
    }

    private var activeStatusKey: String {
        viewModel.selectedStatusFilter ?? "all"
    }

    private var unavailableMetrics: Bool {
        viewModel.records.isEmpty && (viewModel.isLoading || viewModel.isRefreshing || viewModel.errorMessage != nil)
    }

    var body: some View {
        paymentListContent
            .ignoresSafeArea()
    }

    private var paymentListContent: some View {
        VStack(spacing: 0) {
            dossierHeaderView

            ScrollView {
                VStack(spacing: 10) {
                    triageKPITray
                        .padding(.horizontal, AdminSpacing.screenMargin)
                        .padding(.top, 6)

                    searchAndDateToolbar
                        .padding(.horizontal, AdminSpacing.screenMargin)

                    statusFilterRail

                    contentArea
                        .padding(.top, 2)
                }
                .padding(.bottom, AdminSpacing.xxl)
            }
            .refreshable { await viewModel.refreshAsync() }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(AdminSurface.background)
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .background(paymentDetailPushLink)
        .onAppear {
            lastObservedSearch = viewModel.searchText
            if viewModel.records.isEmpty && !viewModel.isLoading {
                viewModel.load()
            }
        }
        .onDisappear {
            viewModel.cancelPendingSearch()
        }
        .onReceive(viewModel.$searchText.dropFirst()) { nextValue in
            guard nextValue != lastObservedSearch else { return }
            lastObservedSearch = nextValue
            viewModel.scheduleSearchReload()
        }
        .accessibilityIdentifier("admin.payments.workspace")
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

    // MARK: - Sovereign Navigation Bar

    private var dossierHeaderView: some View {
        VStack(alignment: .leading, spacing: AdminSpacing.xs) {
            AdminSovereignNavigationBar(
                title: Language.get("PaymentMgmt_Dashboard_Title", alter: "إدارة الطلبات"),
                subtitle: Language.get("CommandCenter_Payments_Workspace", alter: "مساحة المدفوعات"),
                statusDotColor: nil,
                onBack: handleBackAction
            ) {
                if viewModel.isLoading || viewModel.isRefreshing {
                    ProgressView()
                        .tint(AdminSurface.primary)
                        .frame(width: 44, height: 44)
                } else {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        viewModel.refresh()
                    } label: {
                        Label(Language.get("Refresh", alter: "تحديث"), systemImage: "arrow.clockwise")
                            .labelStyle(.iconOnly)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(AdminSurface.primaryText)
                            .frame(width: 44, height: 44)
                            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.8), lineWidth: 0.8)
                            )
                            .shadow(color: Color.black.opacity(0.04), radius: 6, x: 0, y: 2)
                    }
                    .buttonStyle(PaymentCockpitPressStyle(accent: AdminSurface.primary))
                    .accessibilityLabel(Language.get("Refresh", alter: "تحديث"))
                    .accessibilityIdentifier("admin.payments.refresh")
                }
            }

            if let error = viewModel.errorMessage, !viewModel.records.isEmpty {
                AdminErrorBanner(message: error) {
                    viewModel.refresh()
                }
                .padding(.horizontal, AdminSpacing.screenMargin)
                .padding(.top, 2)
            }
        }
    }

    // MARK: - Interactive 3-Column KPI Triage Tray

    private var triageKPITray: some View {
        triageTrayCells
            .background {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(AdminSurface.surface)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(
                        contrast == .increased ? AdminSurface.primaryText.opacity(0.45) : AdminSurface.hairline.opacity(0.75),
                        lineWidth: contrast == .increased ? 1.2 : 0.8
                    )
                    .allowsHitTesting(false)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("admin.payments.triageTray")
    }

    @ViewBuilder
    private var triageTrayCells: some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        let loadedTitle = Language.get("SV11_LoadedPayments", alter: "الطلبات المحملة")
        let pendingTitle = Language.get("PaymentMgmt_Pending", alter: "معلق")
        let processingTitle = Language.get("PaymentMgmt_Processing", alter: "قيد المعالجة")

        let loadedValue = unavailableMetrics ? "—" : "\(viewModel.statsTotal)"
        let pendingValue = unavailableMetrics ? "—" : "\(viewModel.statsPending)"
        let processingValue = unavailableMetrics ? "—" : "\(viewModel.statsProcessing)"

        if stacked {
            VStack(spacing: 0) {
                PaymentTriageCell(
                    title: loadedTitle,
                    value: loadedValue,
                    symbol: "square.stack.fill",
                    accent: AdminSurface.primary,
                    isSelected: activeStatusKey == "all",
                    stacked: true,
                    position: .leading
                ) {
                    viewModel.toggleMetricTriage("all")
                }
                trayDivider(horizontal: true)
                PaymentTriageCell(
                    title: pendingTitle,
                    value: pendingValue,
                    symbol: "clock.fill",
                    accent: Color(red: 0.90, green: 0.50, blue: 0.06),
                    isSelected: activeStatusKey == "pending",
                    stacked: true,
                    position: .middle
                ) {
                    viewModel.toggleMetricTriage("pending")
                }
                trayDivider(horizontal: true)
                PaymentTriageCell(
                    title: processingTitle,
                    value: processingValue,
                    symbol: "arrow.triangle.2.circlepath",
                    accent: Color(red: 0.14, green: 0.54, blue: 0.98),
                    isSelected: activeStatusKey == "processing",
                    stacked: true,
                    position: .trailing
                ) {
                    viewModel.toggleMetricTriage("processing")
                }
            }
        } else {
            HStack(spacing: 0) {
                PaymentTriageCell(
                    title: loadedTitle,
                    value: loadedValue,
                    symbol: "square.stack.fill",
                    accent: AdminSurface.primary,
                    isSelected: activeStatusKey == "all",
                    stacked: false,
                    position: .leading
                ) {
                    viewModel.toggleMetricTriage("all")
                }
                trayDivider(horizontal: false)
                PaymentTriageCell(
                    title: pendingTitle,
                    value: pendingValue,
                    symbol: "clock.fill",
                    accent: Color(red: 0.90, green: 0.50, blue: 0.06),
                    isSelected: activeStatusKey == "pending",
                    stacked: false,
                    position: .middle
                ) {
                    viewModel.toggleMetricTriage("pending")
                }
                trayDivider(horizontal: false)
                PaymentTriageCell(
                    title: processingTitle,
                    value: processingValue,
                    symbol: "arrow.triangle.2.circlepath",
                    accent: Color(red: 0.14, green: 0.54, blue: 0.98),
                    isSelected: activeStatusKey == "processing",
                    stacked: false,
                    position: .trailing
                ) {
                    viewModel.toggleMetricTriage("processing")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func trayDivider(horizontal: Bool) -> some View {
        Rectangle()
            .fill(AdminSurface.hairline.opacity(0.65))
            .frame(width: horizontal ? nil : 0.75, height: horizontal ? 0.75 : nil)
            .accessibilityHidden(true)
    }

    // MARK: - Unified Search + Date Range Toolbar

    private var searchAndDateToolbar: some View {
        let isDateFiltered = viewModel.selectedDateRange != .all
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                searchField
                dateRangeMenuButton(isActive: isDateFiltered)
            }
            VStack(alignment: .leading, spacing: 8) {
                searchField
                dateRangeMenuButton(isActive: isDateFiltered)
            }
        }
    }

    private var searchField: some View {
        AdminSearchField(
            text: $viewModel.searchText,
            placeholder: Language.get("PaymentMgmt_Search_Placeholder", alter: "ابحث برقم الطلب أو المستخدم أو طريقة الدفع")
        )
    }

    private func dateRangeMenuButton(isActive: Bool) -> some View {
        Menu {
            ForEach(dateRangeOptions, id: \.self) { range in
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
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
                Image(systemName: "calendar")
                    .font(.system(size: 13, weight: .semibold))
                Text(dateRangeTitle(viewModel.selectedDateRange))
                    .font(AdminType.captionBold)
                    .lineLimit(1)
            }
            .foregroundStyle(isActive ? AdminSurface.primary : AdminSurface.primaryText)
            .padding(.horizontal, 12)
            .frame(minHeight: AdminTouchTarget.minimum)
            .background(
                isActive
                    ? AdminSurface.primary.opacity(colorScheme == .dark ? 0.20 : 0.10)
                    : AdminSurface.surface,
                in: RoundedRectangle(cornerRadius: 13, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(
                        isActive ? AdminSurface.primary.opacity(0.35) : AdminSurface.hairline.opacity(0.85),
                        lineWidth: 0.9
                    )
                    .allowsHitTesting(false)
            }
        }
        .accessibilityLabel(dateRangeTitle(viewModel.selectedDateRange))
        .accessibilityIdentifier("admin.payments.dateRange")
    }

    // MARK: - Scroll-Synced Status Filter Rail

    private var statusFilterRail: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(viewModel.statusFilterKeys, id: \.self) { key in
                        let selected = activeStatusKey == key
                        PaymentStatusFilterChip(
                            title: viewModel.statusDisplayTitle(key),
                            accent: statusAccentColor(for: key),
                            isSelected: selected
                        ) {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            viewModel.toggleStatusFilter(key)
                        }
                        .id(key)
                    }

                    if viewModel.hasActiveFilters {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            viewModel.clearAllFilters()
                        } label: {
                            Label(Language.get("Clear", alter: "مسح"), systemImage: "xmark.circle.fill")
                                .labelStyle(.iconOnly)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(AdminSurface.secondaryText)
                                .frame(width: 36, height: 36)
                                .background(AdminSurface.surface, in: Circle())
                                .overlay {
                                    Circle()
                                        .strokeBorder(AdminSurface.hairline.opacity(0.8), lineWidth: 0.8)
                                        .allowsHitTesting(false)
                                }
                        }
                        .frame(minWidth: AdminTouchTarget.minimum, minHeight: AdminTouchTarget.minimum)
                        .buttonStyle(.plain)
                        .accessibilityLabel(Language.get("Clear", alter: "مسح"))
                        .accessibilityIdentifier("admin.payments.clearFilters")
                    }
                }
                .padding(.horizontal, AdminSpacing.screenMargin)
            }
            .onReceive(viewModel.$selectedStatusFilter) { nextFilter in
                let target = nextFilter ?? "all"
                if reduceMotion {
                    proxy.scrollTo(target, anchor: .center)
                } else {
                    withAnimation(.easeOut(duration: 0.22)) {
                        proxy.scrollTo(target, anchor: .center)
                    }
                }
            }
        }
        .accessibilityIdentifier("admin.payments.statusRail")
    }

    // MARK: - Content Area (Loading / List / Error / Empty)

    @ViewBuilder
    private var contentArea: some View {
        if (viewModel.isLoading || viewModel.isRefreshing) && viewModel.records.isEmpty {
            VStack(spacing: 12) {
                ProgressView()
                    .tint(AdminSurface.primary)
                    .scaleEffect(1.15)
            }
            .frame(maxWidth: .infinity, minHeight: 240, alignment: .center)
        } else if !viewModel.records.isEmpty {
            ordersGridOrList
        } else if let error = viewModel.errorMessage {
            AdminEmptyStateView(
                symbol: "exclamationmark.triangle",
                title: Language.get("PaymentMgmt_Dashboard_Title", alter: "إدارة الطلبات"),
                subtitle: error,
                actionTitle: Language.get("Refresh", alter: "تحديث"),
                action: { viewModel.refresh() }
            )
            .padding(.top, 24)
            .padding(.horizontal, AdminSpacing.screenMargin)
        } else if viewModel.hasMorePages {
            loadMoreButton
        } else {
            AdminEmptyStateView(
                symbol: "doc.text.magnifyingglass",
                title: Language.get("PaymentMgmt_No_Orders", alter: "لا توجد طلبات"),
                subtitle: Language.get("PaymentMgmt_No_Orders_Sub", alter: "لم يتم العثور على أي طلبات تطابق معايير البحث"),
                actionTitle: viewModel.hasActiveFilters
                    ? Language.get("PaymentMgmt_Filter_AllStatuses", alter: "كل الحالات")
                    : Language.get("Refresh", alter: "تحديث"),
                action: {
                    if viewModel.hasActiveFilters {
                        viewModel.clearAllFilters()
                    } else {
                        viewModel.refresh()
                    }
                }
            )
            .padding(.top, 24)
            .padding(.horizontal, AdminSpacing.screenMargin)
        }
    }

    // MARK: - Orders List (1-Col iPhone / 2-Col iPad Adaptive Grid)

    private var ordersGridOrList: some View {
        let items = Array(viewModel.records.enumerated())
        return VStack(spacing: 10) {
            if usesRegularGrid {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 12, alignment: .top),
                        GridItem(.flexible(), spacing: 12, alignment: .top)
                    ],
                    spacing: 12
                ) {
                    ForEach(items, id: \.element.orderId) { idx, record in
                        orderRowButton(record: record, index: idx)
                    }
                }
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(items, id: \.element.orderId) { idx, record in
                        orderRowButton(record: record, index: idx)
                    }
                }
            }

            if viewModel.isLoading && !viewModel.records.isEmpty {
                ProgressView()
                    .tint(AdminSurface.primary)
                    .padding(.vertical, 14)
            } else if viewModel.hasMorePages {
                loadMoreButton
            }
        }
        .padding(.horizontal, AdminSpacing.screenMargin)
    }

    // The bounded query can exhaust its scan budget on partner-only pages.
    private var loadMoreButton: some View {
        Button(Language.get("Community_Admin_LoadMore", alter: "تحميل المزيد")) {
            viewModel.loadMoreIfNeeded()
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
    }

    private func orderRowButton(record: PPPaymentAdminRecord, index: Int) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            selectedOrderID = record.orderId
        } label: {
            PaymentOrderCard(record: record)
        }
        .buttonStyle(PaymentCockpitPressStyle(accent: AdminSurface.primary))
        .onAppear {
            if index >= viewModel.records.count - 4 {
                viewModel.loadMoreIfNeeded()
            }
        }
    }

    // MARK: - Helpers

    private func handleBackAction() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if let onDismiss = onDismiss {
            onDismiss()
        } else {
            dismiss()
            PPAdminNavigationFallback.popOrDismiss()
        }
    }

    private func statusAccentColor(for key: String) -> Color {
        if key == "all" { return AdminSurface.primary }
        if PPPaymentAdminRecord.isPaidLikeStatus(key) || PPPaymentAdminRecord.isDeliveredLikeStatus(key) {
            return Color(red: 0.08, green: 0.57, blue: 0.43)
        }
        if PPPaymentAdminRecord.isFailureLikeStatus(key) || PPPaymentAdminRecord.isCancelledLikeStatus(key) || key.contains("refund") {
            return AdminSurface.crimson
        }
        if PPPaymentAdminRecord.isProcessingLikeStatus(key) || PPPaymentAdminRecord.isShippedLikeStatus(key) {
            return Color(red: 0.14, green: 0.54, blue: 0.98)
        }
        return Color(red: 0.90, green: 0.50, blue: 0.06)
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

// MARK: - Subviews

private struct PaymentCockpitPressStyle: ButtonStyle {
    let accent: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1.0)
            .opacity(configuration.isPressed ? 0.92 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

private struct PaymentTriageSegmentPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.82 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private enum PaymentTriageSegmentPosition {
    case leading
    case middle
    case trailing

    func cornerRadii(radius: CGFloat, stacked: Bool) -> RectangleCornerRadii {
        if stacked {
            switch self {
            case .leading:
                return RectangleCornerRadii(topLeading: radius, bottomLeading: 0, bottomTrailing: 0, topTrailing: radius)
            case .middle:
                return RectangleCornerRadii(topLeading: 0, bottomLeading: 0, bottomTrailing: 0, topTrailing: 0)
            case .trailing:
                return RectangleCornerRadii(topLeading: 0, bottomLeading: radius, bottomTrailing: radius, topTrailing: 0)
            }
        } else {
            switch self {
            case .leading:
                return RectangleCornerRadii(topLeading: radius, bottomLeading: radius, bottomTrailing: 0, topTrailing: 0)
            case .middle:
                return RectangleCornerRadii(topLeading: 0, bottomLeading: 0, bottomTrailing: 0, topTrailing: 0)
            case .trailing:
                return RectangleCornerRadii(topLeading: 0, bottomLeading: 0, bottomTrailing: radius, topTrailing: radius)
            }
        }
    }
}

private struct PaymentTriageCell: View {
    let title: String
    let value: String
    let symbol: String
    let accent: Color
    let isSelected: Bool
    let stacked: Bool
    let position: PaymentTriageSegmentPosition
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    private var inkColor: Color {
        if contrast == .increased { return AdminSurface.primaryText }
        return isSelected ? accent : AdminSurface.secondaryText
    }

    private var segmentShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            cornerRadii: position.cornerRadii(radius: 20, stacked: stacked),
            style: .continuous
        )
    }

    @ViewBuilder private var cellContent: some View {
        if stacked {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 32, height: 32)
                    .background(accent.opacity(colorScheme == .dark ? 0.20 : 0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityHidden(true)
                Text(title)
                    .font(AdminType.calloutBold)
                    .foregroundStyle(isSelected ? AdminSurface.primaryText : AdminSurface.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(value)
                    .font(AdminType.title3Bold)
                    .monospacedDigit()
                    .foregroundStyle(AdminSurface.primaryText)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        } else {
            VStack(spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(accent)
                        .frame(width: 28, height: 28)
                        .background(accent.opacity(colorScheme == .dark ? 0.20 : 0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .accessibilityHidden(true)
                    Text(value)
                        .font(AdminType.title2Bold)
                        .monospacedDigit()
                        .foregroundStyle(AdminSurface.primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                Text(title)
                    .font(AdminType.captionBold)
                    .foregroundStyle(inkColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Capsule()
                    .fill(accent.opacity(isSelected ? 0.95 : 0.30))
                    .frame(width: 24, height: 3)
                    .padding(.top, 1)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var cellLabel: some View {
        cellContent
            .background {
                if isSelected {
                    segmentShape
                        .fill(accent.opacity(colorScheme == .dark ? 0.14 : 0.08))
                }
            }
            .contentShape(segmentShape)
    }

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            cellLabel
        }
        .buttonStyle(PaymentTriageSegmentPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(value)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

private struct PaymentStatusFilterChip: View {
    let title: String
    let accent: Color
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if !isSelected && accent != AdminSurface.primary {
                    Circle()
                        .fill(accent.opacity(0.85))
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(AdminType.captionBold)
                    .lineLimit(1)
            }
            .padding(.horizontal, 13)
            .frame(minHeight: 36)
            .background(
                isSelected ? AdminSurface.primary : AdminSurface.surface,
                in: Capsule()
            )
            .foregroundStyle(isSelected ? Color.white : (contrast == .increased ? AdminSurface.primaryText : AdminSurface.secondaryText))
            .overlay {
                Capsule()
                    .strokeBorder(
                        isSelected ? Color.clear : (contrast == .increased ? AdminSurface.primaryText.opacity(0.45) : AdminSurface.hairline.opacity(0.85)),
                        lineWidth: 0.9
                    )
                    .allowsHitTesting(false)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(minHeight: AdminTouchTarget.minimum)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct PaymentOrderCard: View {
    let record: PPPaymentAdminRecord

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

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
            ? Language.get("PaymentMgmt_Cash", alter: "نقدًا")
            : (provider.isEmpty ? "QIB" : provider)
    }

    private var methodSymbol: String {
        record.wholesaleRequest ? "storefront" : (isCashMethod ? "banknote" : "creditcard.fill")
    }

    private var methodAccent: Color {
        isCashMethod
            ? Color(red: 0.90, green: 0.50, blue: 0.06)
            : Color(red: 0.08, green: 0.57, blue: 0.43)
    }

    private var methodInk: Color {
        if contrast == .increased { return AdminSurface.primaryText }
        if colorScheme == .dark { return methodAccent }
        return isCashMethod
            ? Color(red: 0.72, green: 0.38, blue: 0.04)
            : Color(red: 0.06, green: 0.45, blue: 0.34)
    }

    private var customerName: String {
        let name = (record.userDisplayName as String? ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        return (record.userEmail as String? ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var hasOpenRequests: Bool {
        record.hasOpenRequests()
    }

    private var primaryItems: String {
        guard let items = record.officialOrderItems as? [[String: Any]], !items.isEmpty else { return "" }
        let names = items.prefix(3).compactMap { ($0["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let sep = Language.isRTL() ? "، " : ", "
        return names.joined(separator: sep)
    }

    private var formattedAmount: String {
        PaymentListFormatters.formatCurrency(record.reviewedTotal?.doubleValue ?? record.totalAmount, currencyCode: record.currency as String?)
    }

    private var relativeTime: String {
        PaymentListFormatters.formatRelativeDate(record.createdAt as Date? ?? Date())
    }

    private var statusBadge: some View {
        let statusKey = record.workflowStatusKey()
        let displayTitle = PPPaymentAdminDisplayTitleForWorkflowStatus(statusKey)
        let badgeStatus: AdminStatusBadge.Status = {
            if statusKey == "accepted_for_processing" { return .info }
            if PPPaymentAdminRecord.isPaidLikeStatus(statusKey) { return .success }
            if PPPaymentAdminRecord.isCancelledLikeStatus(statusKey) { return .error }
            if PPPaymentAdminRecord.isFailureLikeStatus(statusKey) { return .error }
            if PPPaymentAdminRecord.isProcessingLikeStatus(statusKey) { return .processing }
            if PPPaymentAdminRecord.isShippedLikeStatus(statusKey) { return .info }
            if PPPaymentAdminRecord.isDeliveredLikeStatus(statusKey) { return .success }
            return .warning
        }()
        return AdminStatusBadge(text: displayTitle, status: badgeStatus)
    }

    private var cardBorderColor: Color {
        if contrast == .increased { return AdminSurface.primaryText.opacity(0.45) }
        if hasOpenRequests { return AdminSurface.crimson.opacity(colorScheme == .dark ? 0.45 : 0.32) }
        return AdminSurface.hairline.opacity(0.75)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            // Row 1: Payment-rail icon plate + Order Ref/Customer + Amount/Status
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: methodSymbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(methodAccent)
                    .frame(width: 38, height: 38)
                    .background(
                        methodAccent.opacity(colorScheme == .dark ? 0.18 : 0.12),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            orderReferenceLabel
                            Spacer(minLength: 4)
                            amountWithChevron
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            orderReferenceLabel
                            amountWithChevron
                        }
                    }

                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .center, spacing: 6) {
                            customerAndTimeLabel
                            Spacer(minLength: 4)
                            statusBadge
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            customerAndTimeLabel
                            statusBadge
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Row 2: Concise Item Preview + Payment Method Pill
            if !primaryItems.isEmpty || !methodTitle.isEmpty {
                Rectangle()
                    .fill(AdminSurface.hairline.opacity(0.55))
                    .frame(height: 0.6)
                    .accessibilityHidden(true)

                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 8) {
                        itemsPreviewLabel
                        Spacer(minLength: 4)
                        methodBadge
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        itemsPreviewLabel
                        methodBadge
                    }
                }
            }

            // Conditional Row 3: Escalation Callout (Only when an open support request exists)
            if hasOpenRequests {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.bubble.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .accessibilityHidden(true)
                    Text(Language.get("PaymentMgmt_Open_Request", alter: "طلب مفتوح"))
                        .font(AdminType.captionBold)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(AdminSurface.crimson)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    AdminSurface.crimson.opacity(colorScheme == .dark ? 0.18 : 0.10),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(cardBorderColor, lineWidth: contrast == .increased ? 1.2 : 0.8)
                .allowsHitTesting(false)
        }
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("admin.payments.order.\(record.orderId)")
    }

    private var orderReferenceLabel: some View {
        Text(verbatim: "#\(record.displayOrderReference())")
            .font(AdminType.calloutBold)
            .foregroundStyle(AdminSurface.primaryText)
            .environment(\.layoutDirection, .leftToRight)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
            .minimumScaleFactor(0.85)
    }

    private var amountWithChevron: some View {
        HStack(spacing: 5) {
            Text(formattedAmount)
                .font(AdminType.headlineBold)
                .monospacedDigit()
                .foregroundStyle(AdminSurface.primaryText)
                .environment(\.layoutDirection, .leftToRight)
                .lineLimit(1)
            Image(systemName: "chevron.forward")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(AdminSurface.secondaryText.opacity(0.8))
                .accessibilityHidden(true)
        }
        .fixedSize()
    }

    private var customerAndTimeLabel: some View {
        let combined = customerName.isEmpty ? relativeTime : "\(customerName) · \(relativeTime)"
        return Text(combined)
            .font(AdminType.caption)
            .foregroundStyle(AdminSurface.secondaryText)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
            .truncationMode(.tail)
    }

    @ViewBuilder private var itemsPreviewLabel: some View {
        if !primaryItems.isEmpty {
            Text(primaryItems)
                .font(AdminType.caption)
                .foregroundStyle(AdminSurface.secondaryText)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var methodBadge: some View {
        Text(methodTitle)
            .font(AdminType.caption2Bold)
            .foregroundStyle(methodInk)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                methodAccent.opacity(colorScheme == .dark ? 0.18 : 0.11),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .fixedSize()
    }
}

// MARK: - ObjC Hosting Bridge

@objc public final class PaymentListHostingController: AdminPaymentListHostingController {
    convenience init(session: AdminSession) {
        self.init(nibName: nil, bundle: nil)
    }
}
