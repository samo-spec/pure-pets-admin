//
//  AdminProviderAccountingView.swift
//  PurePetsAdmin
//
//  Reimagined from absolute first principles for PurePets Flagship Admin.
//  Category-defining Server Ledger & Commission Accounting Interface (MIS-CTL).
//

import SwiftUI
import UIKit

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

    public static func parse(from totals: [[AnyHashable: Any]], rowCount: Int) -> ProviderLedgerSummary {
        var totalSales = 0.0
        var platformShare = 0.0
        var providerNet = 0.0
        var pendingBalance = 0.0
        var settledBalance = 0.0
        var voidedSales = 0.0
        var voidedPlatformShare = 0.0
        var currency = "QAR"

        for dict in totals {
            if let c = dict["currency"] as? String, !c.isEmpty { currency = c }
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

public struct ProviderIdentityItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let providerType: String
    public let status: String
    public let phone: String?
    public let email: String?
    public let photoURL: String?

    public init(id: String, name: String, providerType: String, status: String,
                phone: String? = nil, email: String? = nil, photoURL: String? = nil) {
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
    @Published public var recentProviderIDs: [String] = []
    @Published public var isChangingProvider: Bool = false
    @Published public var expandedRecordIDs: Set<String> = []
    @Published public var toastMessage: String? = nil
    @Published public var showToast: Bool = false

    private var ledgerRequestGeneration = 0
    private let recentKey = "PPProviderAccountingRecentListKey"
    private let lastKey = "PPProviderAccountingLastProviderID"

    public init(initialProviderID: String? = nil) {
        loadRecents()
        fetchApprovedProviders()

        let target = initialProviderID?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let target, !target.isEmpty {
            inputProviderID = target
            loadReport(for: target)
        } else if let last = UserDefaults.standard.string(forKey: lastKey), !last.isEmpty {
            inputProviderID = last
            loadReport(for: last)
        } else {
            isChangingProvider = true
        }
    }

    public func loadRecents() {
        recentProviderIDs = UserDefaults.standard.stringArray(forKey: recentKey) ?? []
    }

    public func saveRecent(providerID: String) {
        var recents = recentProviderIDs.filter { $0 != providerID }
        recents.insert(providerID, at: 0)
        if recents.count > 6 { recents = Array(recents.prefix(6)) }
        recentProviderIDs = recents
        UserDefaults.standard.set(recents, forKey: recentKey)
        UserDefaults.standard.set(providerID, forKey: lastKey)
    }

    public func fetchApprovedProviders() {
        isLoadingProviderDirectory = true
        providerDirectoryError = nil

        // Reuse the existing staff-authorized application directory. This
        // never grants accounting permissions or changes the server contract.
        PPProviderService.shared().fetchApplications { [weak self] apps, error in
            let approved = apps.filter { $0.status.lowercased() == "approved" }
            var seen = Set<String>()
            let identities: [ProviderIdentityItem] = approved.compactMap { app in
                let id = app.userId.isEmpty ? app.applicationID : app.userId
                guard !id.isEmpty, seen.insert(id).inserted else { return nil }

                let nameCandidates = [
                    app.form["storeName"] as? String,
                    app.form["businessName"] as? String,
                    app.form["name"] as? String,
                    app.userSummary["displayName"] as? String,
                    app.userSummary["name"] as? String
                ]
                let name = nameCandidates.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .first(where: { !$0.isEmpty }) ?? id
                let phone = app.form["phone"] as? String
                    ?? app.userSummary["phoneNumber"] as? String
                    ?? app.userSummary["phone"] as? String
                let email = app.form["email"] as? String ?? app.userSummary["email"] as? String
                let photo = app.userSummary["photoURL"] as? String
                    ?? app.form["storeLogoURL"] as? String
                return ProviderIdentityItem(
                    id: id, name: name, providerType: app.providerType,
                    status: app.status, phone: phone, email: email, photoURL: photo
                )
            }

            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isLoadingProviderDirectory = false
                if let error = error {
                    self.providerDirectoryError = error.localizedDescription
                } else {
                    self.providerDirectoryError = nil
                    self.verifiedProviders = identities
                }
                self.correlateCurrentIdentity()
            }
        }
    }

    public func correlateCurrentIdentity() {
        guard !currentProviderID.isEmpty else {
            currentIdentity = nil
            return
        }
        if let match = verifiedProviders.first(where: { $0.id == currentProviderID }) {
            currentIdentity = match
        } else {
            currentIdentity = ProviderIdentityItem(
                id: currentProviderID,
                name: currentProviderID,
                providerType: "",
                status: "unknown"
            )
        }
    }

    public func loadReport(for providerID: String) {
        let cleanID = providerID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanID.isEmpty else {
            triggerToast(Language.get("Providers_Accounting_ProviderRequired", alter: "أدخل معرّف المزود أولاً"))
            return
        }

        ledgerRequestGeneration += 1
        let requestGeneration = ledgerRequestGeneration
        withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
            isLoading = true
            errorMessage = nil
            currentProviderID = cleanID
            inputProviderID = cleanID
            isChangingProvider = false
        }
        correlateCurrentIdentity()
        saveRecent(providerID: cleanID)

        PPProviderService.shared().fetchCommissionReport(forProviderID: cleanID) { [weak self] fetchedRecords, fetchedTotals, error in
            let parsedSummary: ProviderLedgerSummary?
            if error == nil {
                let dicts = (fetchedTotals as? [[AnyHashable: Any]]) ?? []
                parsedSummary = ProviderLedgerSummary.parse(from: dicts, rowCount: fetchedRecords.count)
            } else {
                parsedSummary = nil
            }
            let errText = error?.localizedDescription

            DispatchQueue.main.async {
                guard let self = self else { return }
                guard requestGeneration == self.ledgerRequestGeneration else { return }
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    self.isLoading = false
                    self.isRefreshing = false
                    if let errText = errText {
                        self.errorMessage = errText
                        self.records = []
                        self.summary = nil
                    } else {
                        self.records = fetchedRecords
                        self.summary = parsedSummary
                        self.correlateCurrentIdentity()
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    }
                }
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

    public func copyRecordSummary(_ record: PPProviderCommissionRecord) {
        let text = """
        قيد دفتر الأستاذ المالي • PurePets MIS-CTL
        • رقم القيد: \(record.recordID)
        • الطلب المرجعي: \(record.orderID.isEmpty ? "—" : record.orderID)
        • إجمالي البيع: \(formatMoney(record.grossSaleAmount, currency: record.currency))
        • حصة المنصة (\(String(format: "%.1f", record.commissionRate * 100))%): \(formatMoney(record.platformCommissionAmount, currency: record.currency))
        • صافي المزود: \(formatMoney(record.providerNetAmount, currency: record.currency))
        • الحالة: \(record.status)
        • التوقيت: \(formatDate(record.createdAt))
        """
        UIPasteboard.general.string = text
        triggerToast(Language.get("Copied_To_Clipboard", alter: "تم نسخ تفاصيل القيد المالي"))
    }

    public func copyExecutiveSummary() {
        guard let s = summary else { return }
        let name = currentIdentity?.name ?? currentProviderID
        let text = """
        تقرير دفتر أستاذ العمولات • PurePets Flagship MIS-CTL
        ━━━━━━━━━━━━━━━━━━━━━━━━━━
        المزود: \(name) (\(currentProviderID))
        عدد العمليات: \(s.count) قيداً مصدقاً
        إجمالي المبيعات: \(formatMoney(s.totalSales, currency: s.currency))
        صافي استحقاق المزود: \(formatMoney(s.providerNet, currency: s.currency))
        عمولات المنصة: \(formatMoney(s.platformShare, currency: s.currency))
        الرصيد المسوى: \(formatMoney(s.settledBalance, currency: s.currency))
        الرصيد المعلق: \(formatMoney(s.pendingBalance, currency: s.currency))
        ━━━━━━━━━━━━━━━━━━━━━━━━━━
        دليل مالي خادم محصّن للقراءة فقط • READONLY_SERVER_LEDGER
        """
        UIPasteboard.general.string = text
        triggerToast(Language.get("Copied_To_Clipboard", alter: "تم نسخ التقرير المالي للأستاذ بنجاح"))
    }

    public func triggerToast(_ message: String) {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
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
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        let formatted = formatter.string(from: NSNumber(value: amount)) ?? String(format: "%.2f", amount)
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

// MARK: - Main Flagship View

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
        isEmbeddedInTab: Bool = false,
        onDismiss: (() -> Void)? = nil
    ) {
        _viewModel = StateObject(wrappedValue: ProviderAccountingViewModel(initialProviderID: initialProviderID))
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
                            providerRadarCapsule

                            if viewModel.isLoading {
                                shimmerLoadingSkeleton
                            } else if let error = viewModel.errorMessage {
                                errorStateCard(message: error)
                            } else if viewModel.currentProviderID.isEmpty {
                                zeroStateWelcomeHero
                            } else if let summary = viewModel.summary {
                                apexTelemetryHero(summary: summary, isRegular: isRegular)
                                ledgerControlsStrip(isRegular: isRegular)
                                ledgerStreamSection(isRegular: isRegular)
                            } else {
                                emptyLedgerStateCard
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
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .padding(.bottom, 24)
                }
            }
        }
        .ignoresSafeArea()
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .sheet(isPresented: $isProviderPickerPresented) {
            providerPickerSheet
                .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        }
    }

    // MARK: - Navigation Bar

    private var sovereignNavigationBar: some View {
        AdminSovereignNavigationBar(
            title: Language.get("Providers_Accounting_Title", alter: "دفتر العمولات المحاسبي"),
            subtitle: Language.get("Providers_Accounting_SecureLedger", alter: "READONLY_SERVER_LEDGER • سجل مالي خادم محصّن"),
            statusDotColor: Color(red: 0.08, green: 0.74, blue: 0.48),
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

                // Export / Summary Copy Action
                if viewModel.summary != nil {
                    Button {
                        viewModel.copyExecutiveSummary()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "doc.on.doc.fill")
                                .font(.system(size: 12, weight: .bold))
                            Text(Language.get("Export", alter: "تصدير"))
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
                    Text(Language.get("Providers_Accounting_SecureLedger", alter: "READONLY_SERVER_LEDGER"))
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
        viewModel.loadReport(for: provider.id)
    }

    private var filteredProviderDirectory: [ProviderIdentityItem] {
        let query = providerSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let providers = viewModel.verifiedProviders
        if !query.isEmpty {
            return providers.filter { provider in
                [provider.name, provider.id, provider.providerType,
                 provider.phone ?? "", provider.email ?? ""]
                    .contains(where: { $0.localizedStandardContains(query) })
            }
        }
        return providers.sorted { left, right in
            let leftIndex = viewModel.recentProviderIDs.firstIndex(of: left.id)
            let rightIndex = viewModel.recentProviderIDs.firstIndex(of: right.id)
            if let l = leftIndex, let r = rightIndex { return l < r }
            if leftIndex != nil { return true }
            if rightIndex != nil { return false }
            return left.name.localizedStandardCompare(right.name) == .orderedAscending
        }
    }

    private func providerTypeTitle(_ type: String) -> String {
        switch type.lowercased() {
        case "veterinarian", "vet": return Language.get("Veterinarian", alter: "طبيب بيطري")
        case "pharmacy": return Language.get("Pharmacy", alter: "صيدلية")
        case "delivery": return Language.get("Delivery", alter: "توصيل")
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

    private var providerRadarCapsule: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(Language.get("Providers_Accounting_SelectedProvider", alter: "حساب المزود"))
                        .font(AdminType.headline)
                        .foregroundColor(AdminSurface.primaryText)
                    Text(Language.get("Providers_Accounting_SelectionHint", alter: "اختر مزوداً لعرض دفتره المالي المعتمد"))
                        .font(AdminType.caption2)
                        .foregroundColor(AdminSurface.secondaryText)
                }
                Spacer(minLength: 0)
                Button(action: showProviderPicker) {
                    Label(
                        Language.get("Providers_Accounting_PickProvider", alter: "اختيار مزود"),
                        systemImage: "magnifyingglass"
                    )
                    .font(AdminType.captionBold)
                    .foregroundColor(.white)
                    .padding(.horizontal, 13)
                    .frame(minHeight: 44)
                    .background(AdminSurface.primary,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .accessibilityHint(Language.get("Providers_Accounting_SearchByNameHint",
                    alter: "بحث باسم المزود أو رقم التعريف ثم اختيار حسابه"))
            }

            if let identity = viewModel.currentIdentity {
                HStack(alignment: .center, spacing: 12) {
                    providerAvatar(identity, size: 56)

                    VStack(alignment: .leading, spacing: 5) {
                        Text(identity.name)
                            .font(AdminType.headline)
                            .foregroundColor(AdminSurface.primaryText)
                            .lineLimit(2)
                        HStack(spacing: 6) {
                            Text(providerTypeTitle(identity.providerType))
                                .font(AdminType.caption2Bold)
                                .foregroundColor(AdminSurface.secondaryText)
                            if identity.status.lowercased() == "approved" {
                                Image(systemName: "checkmark.seal.fill")
                                    .foregroundColor(Color(red: 0.08, green: 0.63, blue: 0.43))
                                    .accessibilityLabel(Language.get("Approved", alter: "معتمد"))
                            }
                        }
                        if let phone = identity.phone, !phone.isEmpty {
                            Text(phone)
                                .font(AdminType.caption2)
                                .foregroundColor(AdminSurface.secondaryText)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 8) {
                    Text(Language.get("Providers_Accounting_ProviderID", alter: "معرّف الحساب"))
                        .font(AdminType.caption2)
                        .foregroundColor(AdminSurface.secondaryText)
                    Text(identity.id)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundColor(AdminSurface.primaryText)
                        .textSelection(.enabled)
                    Spacer(minLength: 0)
                    Button {
                        UIPasteboard.general.string = identity.id
                        viewModel.triggerToast(Language.get("Copied_To_Clipboard", alter: "تم نسخ معرّف المزود"))
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(Language.get("Copy_ID", alter: "نسخ معرّف المزود"))
                }
                .padding(.leading, 10)
                .background(AdminSurface.control,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                Button(action: showProviderPicker) {
                    HStack(spacing: 12) {
                        Image(systemName: "person.crop.rectangle.stack")
                            .font(.system(size: 25, weight: .light))
                            .foregroundColor(AdminSurface.primary)
                            .frame(width: 52, height: 52)
                            .background(AdminSurface.primary.opacity(0.08),
                                        in: RoundedRectangle(cornerRadius: 14))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(Language.get("Providers_Accounting_ChooseFirst", alter: "لم يتم اختيار مزود بعد"))
                                .font(AdminType.headline)
                                .foregroundColor(AdminSurface.primaryText)
                            Text(Language.get("Providers_Accounting_FindProvider", alter: "ابحث بالاسم أو رقم المعرف للبدء"))
                                .font(AdminType.caption1)
                                .foregroundColor(AdminSurface.secondaryText)
                        }
                        Spacer()
                        Image(systemName: "chevron.forward")
                            .foregroundColor(AdminSurface.primary)
                    }
                }
                .buttonStyle(.plain)
                .frame(minHeight: 72)
            }
        }
        .padding(16)
        .background(AdminSurface.surface,
                    in: RoundedRectangle(cornerRadius: AdminRadius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AdminRadius.card, style: .continuous)
                .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.35), lineWidth: 0.7)
        )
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
                    TextField(
                        Language.get("Providers_Accounting_SearchProviders", alter: "ابحث بالاسم أو المعرّف أو الهاتف"),
                        text: $providerSearchText
                    )
                    .focused($providerSearchFocused)
                    .font(AdminType.body)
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
                                .frame(width: 36, height: 44)
                        }
                        .accessibilityLabel(Language.get("Clear", alter: "مسح البحث"))
                    }
                }
                .padding(.leading, 14)
                .padding(.trailing, 6)
                .frame(minHeight: 52)
                .background(AdminSurface.control,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                HStack(spacing: 7) {
                    Image(systemName: "checkmark.shield")
                        .foregroundColor(Color(red: 0.08, green: 0.63, blue: 0.43))
                    Text(Language.get("Providers_Verified_QuickSelect", alter: "المزودون المعتمدون"))
                        .font(AdminType.captionBold)
                        .foregroundColor(AdminSurface.primaryText)
                    Spacer()
                    Text("\(filteredProviderDirectory.count)")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundColor(AdminSurface.secondaryText)
                }

                ScrollView {
                    LazyVStack(spacing: 9) {
                        if viewModel.isLoadingProviderDirectory {
                            ProgressView(Language.get("Loading", alter: "جار تحميل المزودين"))
                                .frame(maxWidth: .infinity, minHeight: 140)
                        } else if let error = viewModel.providerDirectoryError {
                            VStack(spacing: 10) {
                                Image(systemName: "wifi.exclamationmark")
                                    .font(.system(size: 24))
                                    .foregroundColor(AdminSurface.secondaryText)
                                Text(error)
                                    .font(AdminType.caption1)
                                    .foregroundColor(AdminSurface.secondaryText)
                                    .multilineTextAlignment(.center)
                                Button(Language.get("Retry", alter: "إعادة المحاولة")) {
                                    viewModel.fetchApprovedProviders()
                                }
                                .font(AdminType.captionBold)
                            }
                            .frame(maxWidth: .infinity, minHeight: 140)
                        } else if filteredProviderDirectory.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "person.crop.circle.badge.questionmark")
                                    .font(.system(size: 28))
                                    .foregroundColor(AdminSurface.secondaryText)
                                Text(Language.get("Providers_Accounting_NoProviderMatch",
                                     alter: "لا يوجد مزود معتمد مطابق للبحث"))
                                    .font(AdminType.body)
                                    .foregroundColor(AdminSurface.primaryText)
                                Text(Language.get("Providers_Accounting_SearchAgain",
                                     alter: "جرّب اسماً آخر أو ابحث بمعرّف مختلف"))
                                    .font(AdminType.caption2)
                                    .foregroundColor(AdminSurface.secondaryText)
                            }
                            .frame(maxWidth: .infinity, minHeight: 140)
                        } else {
                            ForEach(filteredProviderDirectory) { provider in
                                providerDirectoryRow(provider)
                            }
                        }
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
                                viewModel.loadReport(for: id)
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
    }

    private func providerDirectoryRow(_ provider: ProviderIdentityItem) -> some View {
        let selected = viewModel.currentProviderID == provider.id
        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            selectProvider(provider)
        } label: {
            HStack(spacing: 12) {
                providerAvatar(provider, size: 50)
                VStack(alignment: .leading, spacing: 5) {
                    Text(provider.name)
                        .font(AdminType.headline)
                        .foregroundColor(AdminSurface.primaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 6) {
                        Text(providerTypeTitle(provider.providerType))
                            .font(AdminType.caption2Bold)
                        if let phone = provider.phone, !phone.isEmpty {
                            Text("•")
                            Text(phone)
                                .lineLimit(1)
                        }
                    }
                    .foregroundColor(AdminSurface.secondaryText)
                    Text(provider.id)
                        .font(.system(size: 11, weight: .regular, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundColor(AdminSurface.secondaryText)
                }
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
        .accessibilityLabel("\(provider.name), \(providerTypeTitle(provider.providerType)), \(provider.id)")
        .accessibilityHint(Language.get("Providers_Accounting_SelectAccountHint",
                                       alter: "عرض السجل المالي لهذا المزود"))
    }

    // MARK: - Apex Financial Telemetry Hero

    private func apexTelemetryHero(summary: ProviderLedgerSummary, isRegular: Bool) -> some View {
        let settledGreen = Color(red: 0.08, green: 0.63, blue: 0.43)

        return VStack(alignment: .leading, spacing: 17) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 5) {
                    Label(
                        Language.get("Providers_Accounting_SecureLedger", alter: "سجل مالي معتمد للقراءة فقط"),
                        systemImage: "lock.shield"
                    )
                    .font(AdminType.caption2Bold)
                    .foregroundColor(settledGreen)

                    Text(Language.get("Providers_Accounting_HeroTitle", alter: "ملخص العمولات والتسوية"))
                        .font(AdminType.title2)
                        .foregroundColor(AdminSurface.primaryText)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(summary.count)")
                        .font(.system(size: 21, weight: .bold, design: .rounded))
                        .foregroundColor(AdminSurface.primaryText)
                        .monospacedDigit()
                    Text(Language.get("Entries", alter: "قيد مالي"))
                        .font(AdminType.caption2)
                        .foregroundColor(AdminSurface.secondaryText)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(AdminSurface.control,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            // One dominant number answers the provider's central question.
            if isRegular {
                HStack(alignment: .top, spacing: 10) {
                    providerNetCard(summary: summary)
                    grossVolumeCard(summary: summary)
                    platformCommissionCard(summary: summary)
                }
            } else {
                providerNetCard(summary: summary)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 10) {
                        grossVolumeCard(summary: summary)
                        platformCommissionCard(summary: summary)
                    }
                    VStack(spacing: 10) {
                        grossVolumeCard(summary: summary)
                        platformCommissionCard(summary: summary)
                    }
                }
            }

            Divider()
                .overlay(AdminSurface.control)

            VStack(alignment: .leading, spacing: 10) {
                Text(Language.get("Financial_Distribution", alter: "توزيع قيمة المبيعات"))
                    .font(AdminType.captionBold)
                    .foregroundColor(AdminSurface.primaryText)

                if summary.totalSales > 0 {
                    let providerPercent = summary.providerRatio * 100
                    let platformRatio = min(
                        max(summary.platformShare / summary.totalSales, 0.0),
                        max(0.0, 1.0 - summary.providerRatio)
                    )
                    GeometryReader { bar in
                        ZStack(alignment: .leading) {
                            Capsule().fill(AdminSurface.control)
                            HStack(spacing: 0) {
                                settledGreen
                                    .frame(width: bar.size.width * CGFloat(summary.providerRatio))
                                AdminSurface.primary
                                    .frame(width: bar.size.width * CGFloat(platformRatio))
                            }
                            .clipShape(Capsule())
                        }
                    }
                    .frame(height: 9)
                    .accessibilityHidden(true)

                    HStack(spacing: 12) {
                        Label(String(format: "%.1f%%", providerPercent), systemImage: "circle.fill")
                            .foregroundColor(settledGreen)
                        Spacer()
                        Label(String(format: "%.1f%%", summary.effectiveTakeRate), systemImage: "circle.fill")
                            .foregroundColor(AdminSurface.primary)
                    }
                    .font(AdminType.caption2Bold)
                    .accessibilityElement(children: .combine)
                } else {
                    HStack(spacing: 7) {
                        Image(systemName: "chart.bar.xaxis")
                            .foregroundColor(AdminSurface.secondaryText)
                        Text(Language.get("Providers_Accounting_NoSalesSplit",
                             alter: "لا توجد مبيعات لتحديد نسب التوزيع بعد"))
                            .font(AdminType.caption2)
                            .foregroundColor(AdminSurface.secondaryText)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
                }
            }

            HStack(alignment: .top, spacing: 10) {
                settlementPill(
                    title: Language.get("Settled_Balance", alter: "تمت التسوية"),
                    amount: summary.settledBalance,
                    currency: summary.currency,
                    color: settledGreen,
                    symbol: "checkmark.circle.fill"
                )
                settlementPill(
                    title: Language.get("Pending_Balance", alter: "قيد المعالجة"),
                    amount: summary.pendingBalance,
                    currency: summary.currency,
                    color: Color(red: 0.81, green: 0.52, blue: 0.12),
                    symbol: "clock"
                )
            }

            if summary.voidedSales > 0 {
                settlementPill(
                    title: Language.get("Voided_Sales", alter: "مبيعات ملغاة"),
                    amount: summary.voidedSales,
                    currency: summary.currency,
                    color: Color(red: 0.82, green: 0.29, blue: 0.37),
                    symbol: "xmark.circle"
                )
            }
        }
        .padding(16)
        .background(AdminSurface.surface,
                    in: RoundedRectangle(cornerRadius: AdminRadius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AdminRadius.card, style: .continuous)
                .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.35), lineWidth: 0.7)
        )
    }

    private func grossVolumeCard(summary: ProviderLedgerSummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(Language.get("Gross_Volume", alter: "إجمالي المبيعات"))
                    .font(AdminType.caption2Bold)
                    .foregroundColor(AdminSurface.secondaryText)
                Spacer()
                Image(systemName: "chart.line.uptrend.xyaxis")
                    .font(.system(size: 12))
                    .foregroundColor(AdminSurface.primary)
            }

            Text(viewModel.formatMoney(summary.totalSales, currency: summary.currency))
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundColor(AdminSurface.primaryText)
                .minimumScaleFactor(0.7)
                .lineLimit(1)

            Text(Language.get("Gross_Volume_Desc", alter: "حجم التداولات الكلي"))
                .font(.system(size: 10))
                .foregroundColor(AdminSurface.secondaryText.opacity(0.8))
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func providerNetCard(summary: ProviderLedgerSummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(Language.get("Provider_Net", alter: "صافي المزود"))
                    .font(AdminType.caption2Bold)
                    .foregroundColor(Color(red: 0.08, green: 0.74, blue: 0.48))
                Spacer()
                Image(systemName: "banknote.fill")
                    .font(.system(size: 12))
                    .foregroundColor(Color(red: 0.08, green: 0.74, blue: 0.48))
            }

            Text(viewModel.formatMoney(summary.providerNet, currency: summary.currency))
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundColor(Color(red: 0.08, green: 0.74, blue: 0.48))
                .minimumScaleFactor(0.7)
                .lineLimit(1)

            Text(Language.get("Provider_Net_Desc", alter: "مستحقات الشريك المعتمدة"))
                .font(.system(size: 10))
                .foregroundColor(Color(red: 0.08, green: 0.74, blue: 0.48).opacity(0.8))
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(red: 0.08, green: 0.74, blue: 0.48).opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color(red: 0.08, green: 0.74, blue: 0.48).opacity(0.25), lineWidth: 0.75)
        )
    }

    private func platformCommissionCard(summary: ProviderLedgerSummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(Language.get("Platform_Share", alter: "عمولة المنصة"))
                    .font(AdminType.caption2Bold)
                    .foregroundColor(AdminSurface.primary)
                Spacer()
                HStack(spacing: 3) {
                    Image(systemName: "percent")
                        .font(.system(size: 9, weight: .bold))
                    Text(String(format: "%.1f%%", summary.effectiveTakeRate))
                        .font(.system(size: 10, weight: .bold))
                }
                .foregroundColor(AdminSurface.primary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(AdminSurface.primary.opacity(0.12), in: Capsule())
            }

            Text(viewModel.formatMoney(summary.platformShare, currency: summary.currency))
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundColor(AdminSurface.primary)
                .minimumScaleFactor(0.7)
                .lineLimit(1)

            Text(Language.get("Platform_Share_Desc", alter: "إيرادات الرسوم المقتطعة"))
                .font(.system(size: 10))
                .foregroundColor(AdminSurface.primary.opacity(0.8))
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AdminSurface.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(AdminSurface.primary.opacity(0.20), lineWidth: 0.75)
        )
    }

    private func settlementPill(title: String, amount: Double, currency: String, color: Color, symbol: String) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(AdminSurface.secondaryText)
                Text(viewModel.formatMoney(amount, currency: currency))
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundColor(color)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - Ledger Controls & Filter Strip

    private func ledgerControlsStrip(isRegular: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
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
            HStack(spacing: 8) {
                // In-Ledger Search Field
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13))
                        .foregroundColor(AdminSurface.secondaryText)

                    TextField(Language.get("Search_In_Ledger", alter: "بحث برقم الطلب أو القيد…"), text: $viewModel.inLedgerSearchText)
                        .font(AdminType.caption1)
                        .foregroundColor(AdminSurface.primaryText)

                    if !viewModel.inLedgerSearchText.isEmpty {
                        Button {
                            viewModel.inLedgerSearchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundColor(AdminSurface.secondaryText)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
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
                            .font(AdminType.caption2Bold)
                    }
                    .foregroundColor(AdminSurface.primaryText)
                    .padding(.horizontal, 10)
                    .frame(height: 36)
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
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                viewModel.selectedFilter = filter
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: filter.icon)
                                    .font(.system(size: 11, weight: isSelected ? .bold : .medium))

                                Text(filter.title)
                                    .font(isSelected ? AdminType.captionBold : AdminType.caption1)

                                Text("\(count)")
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(
                                        isSelected
                                            ? Color.white.opacity(0.25)
                                            : Color(uiColor: .ppSurfaceBorder).opacity(0.35),
                                        in: Capsule()
                                    )
                            }
                            .foregroundColor(isSelected ? .white : AdminSurface.primaryText)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                isSelected
                                    ? AnyView(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(filter.color)
                                            .shadow(color: filter.color.opacity(0.3), radius: 4, x: 0, y: 2)
                                    )
                                    : AnyView(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(AdminSurface.control)
                                    )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(isSelected ? 0 : 0.35), lineWidth: 0.5)
                            )
                        }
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
        let statusTitle = statusTitleFor(record.status)

        return VStack(spacing: 0) {
            // Card Header
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: "cart.fill")
                            .font(.system(size: 11))
                            .foregroundColor(AdminSurface.primary)

                        Text(record.orderID.isEmpty ? record.recordID : "#\(record.orderID)")
                            .font(.system(size: 14, weight: .bold, design: .monospaced))
                            .foregroundColor(AdminSurface.primaryText)

                        Button {
                            UIPasteboard.general.string = record.orderID.isEmpty ? record.recordID : record.orderID
                            viewModel.triggerToast(Language.get("Copied_To_Clipboard", alter: "تم نسخ معرّف الطلب"))
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 10))
                                .foregroundColor(AdminSurface.secondaryText)
                        }
                    }

                    Text(viewModel.formatDate(record.createdAt))
                        .font(.system(size: 11))
                        .foregroundColor(AdminSurface.secondaryText)
                }

                Spacer()

                // Status Badge
                HStack(spacing: 4) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 6, height: 6)
                    Text(statusTitle)
                        .font(AdminType.caption2Bold)
                        .foregroundColor(statusColor)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(statusColor.opacity(0.12), in: Capsule())
                .overlay(
                    Capsule().strokeBorder(statusColor.opacity(0.3), lineWidth: 0.5)
                )
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 10)

            Divider()
                .background(Color(uiColor: .ppSurfaceBorder).opacity(0.3))

            // Financial Waterfall Metrics
            HStack(spacing: 8) {
                // Gross Sale
                VStack(alignment: .leading, spacing: 2) {
                    Text(Language.get("Gross", alter: "الإجمالي"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(AdminSurface.secondaryText)
                    Text(viewModel.formatMoney(record.grossSaleAmount, currency: record.currency))
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundColor(AdminSurface.primaryText)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Platform Cut
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 2) {
                        Text(Language.get("Commission", alter: "العمولة"))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(AdminSurface.primary)
                        Text("(\(String(format: "%.0f", record.commissionRate * 100))%)")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(AdminSurface.primary)
                    }
                    Text(viewModel.formatMoney(record.platformCommissionAmount, currency: record.currency))
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundColor(AdminSurface.primary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Provider Net
                VStack(alignment: .leading, spacing: 2) {
                    Text(Language.get("Net", alter: "الصافي"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(Color(red: 0.08, green: 0.74, blue: 0.48))
                    Text(viewModel.formatMoney(record.providerNetAmount, currency: record.currency))
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundColor(Color(red: 0.08, green: 0.74, blue: 0.48))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(AdminSurface.control.opacity(0.5))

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

                        auditInfoRow(
                            label: Language.get("Rate", alter: "نسبة الاقتطاع:"),
                            value: String(format: "%.2f%%", record.commissionRate * 100)
                        )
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
                                .font(AdminType.caption2Bold)
                        }
                        .foregroundColor(AdminSurface.primary)
                        .frame(maxWidth: .infinity)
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
                        .font(AdminType.caption2)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
                .foregroundColor(AdminSurface.secondaryText)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(AdminSurface.surface)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(AdminSurface.surface)
                .shadow(color: Color.black.opacity(0.02), radius: 6, x: 0, y: 2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.35), lineWidth: 0.75)
        )
    }

    private func auditInfoRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(AdminType.caption2)
                .foregroundColor(AdminSurface.secondaryText)
            Spacer()
            Text(value)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundColor(AdminSurface.primaryText)
                .lineLimit(1)
        }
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
                .foregroundColor(Color(red: 0.94, green: 0.28, blue: 0.34))
            Text(Language.get("Providers_Accounting_LoadFailed", alter: "تعذر تحميل تقرير العمولات"))
                .font(AdminType.headline)
                .foregroundColor(AdminSurface.primaryText)
            Text(message)
                .font(AdminType.caption1)
                .foregroundColor(AdminSurface.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)

            Button {
                viewModel.refreshCurrent()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .bold))
                    Text(Language.get("Retry", alter: "إعادة المحاولة"))
                        .font(AdminType.captionBold)
                }
                .foregroundColor(.white)
                .padding(.horizontal, 20)
                .frame(height: 38)
                .background(AdminSurface.primary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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
        VStack(spacing: 14) {
            RoundedRectangle(cornerRadius: AdminRadius.card, style: .continuous)
                .fill(AdminSurface.control)
                .frame(height: 180)
                .overlay(
                    ProgressView()
                        .scaleEffect(1.2)
                )

            VStack(spacing: 10) {
                ForEach(0..<3) { _ in
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(AdminSurface.control)
                        .frame(height: 80)
                }
            }
        }
    }

    // MARK: - Toast Pill

    private func floatingToastPill(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(Color(red: 0.08, green: 0.74, blue: 0.48))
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

    @objc public init(providerID: String? = nil) {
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

        let host = UIHostingController(rootView: accountingView.ignoresSafeArea())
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
