//
//  PaymentListView.swift
//  PurePetsAdmin
//
//  Full SwiftUI payment management list. Header with stats, search bar,
//  status filter chips, date range picker, list of order cards. Pull to refresh.
//  Tap navigates to detail via AdminRouter.
//

import SwiftUI
import FirebaseFirestore

// MARK: - Sendable Conformance

extension PPPaymentAdminRecord: @unchecked Sendable {}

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
    private var hasMorePages = true

    var statusFilterKeys: [String] {
        PPPaymentAdminRecord.quickStatusFilterKeys() as? [String] ?? []
    }

    var statsTotal: Int { records.count }
    var statsPending: Int {
        records.filter {
            $0.workflowStatusKey() == "pending"
        }.count
    }
    var statsProcessing: Int {
        records.filter {
            $0.workflowStatusKey() == "processing"
        }.count
    }

    func statusDisplayTitle(_ key: String) -> String {
        key == "all" ? Language.get("PaymentMgmt_Filter_AllStatuses", alter: "كل الحالات") : PPPaymentAdminDisplayTitleForWorkflowStatus(key)
    }

    func invalidateQuery() {
        requestGeneration &+= 1
        records = []
        nextCursor = nil
        hasMorePages = false
        isLoading = true
        isRefreshing = false
        errorMessage = nil
    }

    func load() {
        replacePage(refresh: false)
    }

    func refresh() {
        replacePage(refresh: true)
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
            Task { @MainActor in
                guard let self, self.requestGeneration == generation else { return }
                self.isLoading = false
                self.isRefreshing = false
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
            Task { @MainActor in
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
    @StateObject private var viewModel = PaymentListViewModel()
    @State private var searchDebounceTask: Task<Void, Never>?
    @State private var selectedOrderID: String?

    init(session: AdminSession, onDismiss: (() -> Void)? = nil) {
        self.session = session
        self.onDismiss = onDismiss
    }

    var body: some View {
        paymentListContent
            .ignoresSafeArea()
    }

    private var paymentListContent: some View {
        VStack(spacing: 0) {
            dossierHeaderView
            ScrollView {
                VStack(spacing: 0) {
                    statsHeader
                    searchAndFilterBar
                    Divider().background(AdminSurface.hairline.opacity(0.3))

            if (viewModel.isLoading || viewModel.isRefreshing) && viewModel.records.isEmpty {
                Spacer()
                ProgressView()
                    .tint(AdminSurface.primary)
                    .scaleEffect(1.2)
                Spacer()
            } else if !viewModel.records.isEmpty {
                ordersList
            } else if let error = viewModel.errorMessage {
                Spacer()
                Text(error).font(AdminType.footnote).foregroundStyle(AdminSurface.secondaryText)
                    .padding(.horizontal, AdminSpacing.screenMargin)
                Spacer()
            } else {
                Spacer()
                AdminEmptyStateView(
                    symbol: "doc.text.magnifyingglass",
                    title: Language.get("PaymentMgmt_No_Orders", alter: "لا توجد طلبات"),
                    subtitle: Language.get("PaymentMgmt_No_Orders_Sub", alter: "لم يتم العثور على أي طلبات تطابق معايير البحث"),
                    actionTitle: Language.get("Refresh", alter: "تحديث"),
                    action: { viewModel.refresh() }
                )
                Spacer()
            }
                }
                .padding(.bottom, AdminSpacing.xxl)
            }
            .refreshable { await refreshAction() }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(AdminSurface.background)
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .background(paymentDetailPushLink)
        .onAppear { viewModel.load() }
        .onDisappear { searchDebounceTask?.cancel() }
    }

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
                title: Language.get("PaymentMgmt_Dashboard_Title", alter: "إدارة المدفوعات"),
                subtitle: Language.get("CommandCenter_Payments_Workspace", alter: "مساحة المدفوعات"),
                statusDotColor: nil,
                onBack: handleBackAction
            ) {
                if viewModel.isLoading || viewModel.isRefreshing {
                    ProgressView().tint(AdminSurface.primary)
                } else {
                    Button(action: { viewModel.refresh() }) {
                        Image(systemName: "arrow.clockwise")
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
                    .buttonStyle(.plain)
                    .accessibilityLabel(Language.get("Refresh", alter: "تحديث"))
                }
            }

            if let error = viewModel.errorMessage {
                AdminErrorBanner(message: error) {
                    viewModel.refresh()
                }
                .padding(.horizontal, AdminSpacing.screenMargin)
                .padding(.top, 4)
            }
        }
    }

    // MARK: - Stats Header

    private var statsHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(Language.get("SV11_LoadedPayments", alter: "الطلبات المحملة"))
                        .font(AdminType.footnote).foregroundStyle(AdminSurface.secondaryText)
                    Text((viewModel.isLoading || viewModel.isRefreshing || viewModel.errorMessage != nil) && viewModel.records.isEmpty ? "—" : "\(viewModel.statsTotal)")
                        .font(AdminType.largeTitle).monospacedDigit().foregroundStyle(AdminSurface.primaryText)
                }
                Spacer(minLength: 8)
                Image(systemName: "creditcard")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(AdminSurface.primary)
                    .frame(width: 56, height: 56)
                    .background(AdminSurface.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                    .accessibilityHidden(true)
            }
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { summaryMetrics }
                VStack(spacing: 8) { summaryMetrics }
            }
        }.padding(16)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 22))
            .padding(.horizontal, AdminSpacing.screenMargin)
            .padding(.vertical, AdminSpacing.sm)
    }

    private var unavailableMetrics: Bool {
        viewModel.records.isEmpty && (viewModel.isLoading || viewModel.isRefreshing || viewModel.errorMessage != nil)
    }

    @ViewBuilder private var summaryMetrics: some View {
        StatPill(title: Language.get("PaymentMgmt_Pending", alter: "معلق"),
                 value: unavailableMetrics ? "—" : "\(viewModel.statsPending)", color: .orange, symbol: "clock")
        StatPill(title: Language.get("PaymentMgmt_Processing", alter: "قيد المعالجة"),
                 value: unavailableMetrics ? "—" : "\(viewModel.statsProcessing)", color: .blue, symbol: "arrow.triangle.2.circlepath")
    }

    // MARK: - Search & Filter Bar

    private var searchAndFilterBar: some View {
        VStack(spacing: AdminSpacing.sm) {
            AdminSearchField(
                text: $viewModel.searchText,
                placeholder: Language.get("PaymentMgmt_Search_Placeholder", alter: "ابحث برقم الطلب أو المستخدم أو طريقة الدفع")
            )
            .onChange(of: viewModel.searchText) { _ in
                searchDebounceTask?.cancel()
                viewModel.invalidateQuery()
                searchDebounceTask = Task {
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    guard !Task.isCancelled else { return }
                    viewModel.load()
                }
            }
            .padding(.horizontal, AdminSpacing.screenMargin)

            HStack {
                Text(Language.get("SV11_FilterStatus", alter: "حالة الطلب"))
                    .font(AdminType.captionBold).foregroundStyle(AdminSurface.secondaryText)
                Spacer()
                Menu {
                    ForEach(dateRangeOptions, id: \.self) { range in
                        Button {
                            viewModel.setDateRange(range)
                        } label: {
                            if range == viewModel.selectedDateRange {
                                Label(dateRangeTitle(range), systemImage: "checkmark")
                            } else { Text(dateRangeTitle(range)) }
                        }
                    }
                } label: {
                    Label(dateRangeTitle(viewModel.selectedDateRange), systemImage: "calendar")
                        .font(AdminType.captionBold).foregroundStyle(AdminSurface.primaryText)
                        .padding(.horizontal, 12).frame(minHeight: 44)
                        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 12))
                }
            }.padding(.horizontal, AdminSpacing.screenMargin)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(viewModel.statusFilterKeys, id: \.self) { key in
                        FilterChip(title: viewModel.statusDisplayTitle(key),
                                   isSelected: (viewModel.selectedStatusFilter ?? "all") == key) {
                            viewModel.toggleStatusFilter(key)
                        }
                    }
                }.padding(.horizontal, AdminSpacing.screenMargin)
            }
        }
        .padding(.vertical, AdminSpacing.sm)
    }

    // MARK: - Orders List

    private var ordersList: some View {
        LazyVStack(spacing: AdminSpacing.sm) {
                ForEach(Array(viewModel.records.enumerated()), id: \.element.orderId) { idx, record in
                    Button {
                        selectedOrderID = record.orderId
                    } label: {
                        PaymentOrderCard(record: record)
                    }
                    .buttonStyle(.plain)
                    .onAppear {
                        if idx >= viewModel.records.count - 4 {
                            viewModel.loadMoreIfNeeded()
                        }
                    }
                }

                if viewModel.isLoading && !viewModel.records.isEmpty {
                    ProgressView().tint(AdminSurface.primary).padding()
                }
            }
            .padding(.horizontal, AdminSpacing.screenMargin)
            .padding(.vertical, AdminSpacing.sm)
    }

    private func refreshAction() async {
        viewModel.refresh()
        while viewModel.isRefreshing && !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 100_000_000)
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

    private func dateRangeSymbol(_ range: PPPaymentAdminDateRange) -> String? {
        switch range {
        case .all: return "infinity"
        case .today: return "sun.max.fill"
        case .last7Days: return "calendar"
        case .last30Days: return "calendar"
        case .last90Days: return "calendar.badge.clock"
        @unknown default: return nil
        }
    }
}

// MARK: - Subviews

private struct StatPill: View {
    let title: String
    let value: String
    let color: Color
    let symbol: String

    var body: some View {
        HStack(spacing: AdminSpacing.sm) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(color)
                .frame(width: 32, height: 32)
                .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(value)
                    .font(AdminType.headline)
                    .foregroundColor(AdminSurface.primaryText)
                    .monospacedDigit()
                Text(title)
                    .font(AdminType.caption2)
                    .foregroundColor(AdminSurface.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AdminSpacing.md)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: AdminRadius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AdminRadius.card, style: .continuous)
                .stroke(AdminSurface.hairline.opacity(0.15), lineWidth: 0.5)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title): \(value)")
    }
}

private struct FilterChip: View {
    let title: String
    let isSelected: Bool
    var symbol: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 10, weight: .medium))
                }
                Text(title)
                    .font(AdminType.captionBold)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(
                isSelected
                    ? AdminSurface.primary
                    : AdminSurface.control,
                in: RoundedRectangle(cornerRadius: 12)
            )
            .foregroundColor(
                isSelected
                    ? .white
                    : AdminSurface.secondaryText
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(
                        isSelected ? Color.clear : AdminSurface.hairline,
                        lineWidth: 1
                    )
            )
        }
        .frame(minHeight: AdminTouchTarget.minimum)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct PaymentOrderCard: View {
    let record: PPPaymentAdminRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "doc.text")
                    .font(.system(size: 19, weight: .medium)).foregroundStyle(AdminSurface.primary)
                    .frame(width: 42, height: 42)
                    .background(AdminSurface.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "#\(record.displayOrderReference())")
                        .font(AdminType.headline).foregroundStyle(AdminSurface.primaryText)
                        .environment(\.layoutDirection, .leftToRight)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(record.userDisplayName ?? record.userEmail ?? "")
                        .font(AdminType.footnote).foregroundStyle(AdminSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: Language.isRTL() ? "chevron.left" : "chevron.right")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(AdminSurface.secondaryText)
                    .accessibilityHidden(true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center) { amount; Spacer(minLength: 8); statusBadge }
                VStack(alignment: .leading, spacing: 8) { amount; statusBadge }
            }
            Divider()
            if !primaryItems.isEmpty {
                Text(primaryItems).font(AdminType.footnote).foregroundStyle(AdminSurface.secondaryText)
                    .lineLimit(2)
            }
            ViewThatFits(in: .horizontal) {
                HStack { dateLabel; Spacer(minLength: 6); requestLabel }
                VStack(alignment: .leading, spacing: 6) { dateLabel; requestLabel }
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var amount: some View {
        Text(formatCurrency(record.totalAmount)).font(AdminType.title2).monospacedDigit()
            .foregroundStyle(AdminSurface.primaryText)
    }

    private var dateLabel: some View {
        Label(formattedDate(record.createdAt), systemImage: "clock")
            .font(AdminType.caption).foregroundStyle(AdminSurface.secondaryText)
    }

    @ViewBuilder private var requestLabel: some View {
        if hasOpenRequests {
            Label(Language.get("PaymentMgmt_Open_Request", alter: "طلب مفتوح"), systemImage: "exclamationmark.bubble")
                .font(AdminType.captionBold).foregroundStyle(AdminSurface.primaryText)
        }
    }

    private var statusBadge: some View {
        let statusKey = record.workflowStatusKey()
        let displayTitle = PPPaymentAdminDisplayTitleForWorkflowStatus(statusKey)
        let badgeStatus: AdminStatusBadge.Status = {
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

    private var hasOpenRequests: Bool {
        record.hasOpenRequests()
    }

    private var primaryItems: String {
        guard let items = record.items as? [[String: Any]], !items.isEmpty else { return "" }
        return items.prefix(3).compactMap { $0["name"] as? String }.joined(separator: "، ")
    }

    private func formatCurrency(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = (
            record.currency.isEmpty == false
        ) ? record.currency : "QAR"
        formatter.locale = Locale(identifier: Language.currentLanguageCode() == "ar" ? "ar_QA" : "en_QA")
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "QAR %.2f", value)
    }

    private func formattedDate(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.locale = Locale(identifier: Language.currentLanguageCode() == "ar" ? "ar" : "en")
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

// MARK: - ObjC Hosting Bridge

@objc public final class PaymentListHostingController: AdminPaymentListHostingController {
    convenience init(session: AdminSession) {
        self.init(nibName: nil, bundle: nil)
    }
}
