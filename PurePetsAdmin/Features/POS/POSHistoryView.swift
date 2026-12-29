//
//  POSHistoryView.swift
//  PurePetsAdmin
//
//  Branch sales journal and the existing receipt, refund, void, and sharing flows.
//

import SwiftUI
import UIKit

// MARK: - Sendable & Identifiable Conformance

extension PPPOSReceipt: @unchecked Sendable {}

extension PPPOSReceipt: Identifiable {
    public var id: String { receiptID }
}

// MARK: - WhatsApp Digital Receipt Dispatcher (Direct Chat + PDF in Clipboard)

@MainActor
enum POSReceiptWhatsAppSender {
    static let brandColor = Color(red: 37 / 255.0, green: 211 / 255.0, blue: 102 / 255.0)

    static func buildReceiptMessage(for receipt: PPPOSReceipt) -> String {
        let completed = POSCompletedReceipt(receipt: receipt)
        return buildReceiptMessage(for: completed)
    }

    static func buildReceiptMessage(for receipt: POSCompletedReceipt) -> String {
        let isRTL = Language.isRTL()
        let formattedID = receipt.formattedReceiptID
        let customerName = receipt.customerName

        if receipt.isRefunded {
            let refundAmountFormatted = POSReceiptFormat.currency(receipt.refundedAmount, code: receipt.currency)
            let reasonSnippet: String
            if let reason = receipt.refundReason, !reason.isEmpty {
                reasonSnippet = "\n" + Language.get("POS_Receipt_RefundReason", alter: "سبب الاسترداد") + ": \(reason)"
            } else {
                reasonSnippet = ""
            }

            if isRTL {
                let greeting = !customerName.isEmpty ? "مرحباً بك يا \(customerName) في بيور بتس 🐾" : "مرحباً بكم في بيور بتس 🐾"
                let invoiceSnippet = !formattedID.isEmpty ? " (معاملة رقم: \(formattedID))" : ""
                let refundStatusDesc = receipt.isFullyRefunded ? "استرداد مالي كامل" : "استرداد مالي جزئي"

                return """
                \(greeting)
                نحيطكم علماً بأنه تم تسجيل عملية \(refundStatusDesc) بنجاح ✨

                مرفق إيصال الاسترداد المالي الإلكتروني\(invoiceSnippet) 🧾
                المبلغ المسترد: \(refundAmountFormatted)\(reasonSnippet)

                شاكرين ومقدّرين تعاملكم وثقتكم ببيور بتس 🤍

                بيور بتس | رعاية تليق بأليفك
                📞 خدمة العملاء: +974 5999 7720
                🌐 https://pure-pets.net
                """
            } else {
                let greeting = !customerName.isEmpty ? "Hello \(customerName), welcome to Pure Pets 🐾" : "Welcome to Pure Pets 🐾"
                let invoiceSnippet = !formattedID.isEmpty ? " (Transaction #\(formattedID))" : ""
                let refundStatusDesc = receipt.isFullyRefunded ? "full refund" : "partial refund"

                return """
                \(greeting)
                We would like to confirm that a \(refundStatusDesc) has been successfully processed ✨

                Attached is your official electronic refund receipt\(invoiceSnippet) 🧾
                Refunded Amount: \(refundAmountFormatted)\(reasonSnippet)

                Thank you for choosing Pure Pets! 🤍

                Pure Pets | Care Fitting Your Pet
                📞 Customer Care: +974 5999 7720
                🌐 https://pure-pets.net
                """
            }
        }

        return buildReceiptMessage(customerName: customerName, transactionID: receipt.transactionID)
    }

    static func buildReceiptMessage(customerName: String, transactionID: String) -> String {
        let isRTL = Language.isRTL()
        let formattedID = POSReceiptFormat.receiptID(transactionID)

        if isRTL {
            let greeting = !customerName.isEmpty ? "مرحباً بك يا \(customerName) في بيور بتس 🐾" : "مرحباً بكم في بيور بتس 🐾"
            let invoiceSnippet = !formattedID.isEmpty ? " (فاتورة رقم: \(formattedID))" : ""

            return """
            \(greeting)
            نسعد دائماً بخدمتكم ونتمنى لأليفكم دوام الصحة والعافية ✨

            مرفق إيصال الشراء الإلكتروني\(invoiceSnippet) 🧾
            شاكرين ومقدّرين ثقتكم واختياركم بيور بتس 🤍

            بيور بتس | رعاية تليق بأليفك
            📞 خدمة العملاء: +974 5999 7720
            🌐 https://pure-pets.net
            """
        } else {
            let greeting = !customerName.isEmpty ? "Hello \(customerName), welcome to Pure Pets 🐾" : "Welcome to Pure Pets 🐾"
            let invoiceSnippet = !formattedID.isEmpty ? " (Invoice #\(formattedID))" : ""

            return """
            \(greeting)
            It is our pleasure to serve you, and we wish your pet great health and happiness ✨

            Attached is your electronic receipt\(invoiceSnippet) 🧾
            Thank you for choosing Pure Pets! 🤍

            Pure Pets | Care Fitting Your Pet
            📞 Customer Care: +974 5999 7720
            🌐 https://pure-pets.net
            """
        }
    }

    @discardableResult
    static func sendReceipt(for receipt: PPPOSReceipt, onError: ((String) -> Void)? = nil) -> Bool {
        let completed = POSCompletedReceipt(receipt: receipt)
        return sendReceipt(for: completed, onError: onError)
    }

    @discardableResult
    static func sendReceipt(for receipt: POSCompletedReceipt, onError: ((String) -> Void)? = nil) -> Bool {
        let message = buildReceiptMessage(for: receipt)

        // 1. Render high-res receipt image and place directly on UIPasteboard
        // UIPasteboard.general.image automatically populates standard image representations (PNG/JPEG)
        // and sets hasImages = true while clearing text/documents, so WhatsApp exclusively prompts the image for pasting directly.
        if let pdfData = try? POSReceiptPDFExporter.pdfData(for: receipt),
           let image = POSReceiptPDFExporter.renderPDFPageToImage(pdfData: pdfData) {
            UIPasteboard.general.image = image
        }

        // 2. Feedback
        UINotificationFeedbackGenerator().notificationOccurred(.success)

        // 3. Format & Normalize Phone Number to ASCII digits (handling Arabic/Persian numerals & Qatar prefix)
        var cleanPhone = receipt.customerPhone.compactMap { character -> String? in
            guard let digit = character.wholeNumberValue else { return nil }
            return String(digit)
        }.joined()
        if cleanPhone.hasPrefix("00") {
            cleanPhone.removeFirst(2)
        }
        if cleanPhone.hasPrefix("0") && cleanPhone.count == 9 {
            cleanPhone.removeFirst()
        }
        if !cleanPhone.hasPrefix("974") && cleanPhone.count == 8 {
            cleanPhone = "974" + cleanPhone
        }
        if cleanPhone.count < 8 {
            cleanPhone = ""
        }

        // 4. Safely encode message for URL query (escaping +, &, #, =)
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&#=")
        let encodedText = message.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""

        // 5. Open direct WhatsApp chat with the customer
        let nativeURL: URL?
        let webURL: URL?

        if !cleanPhone.isEmpty {
            nativeURL = URL(string: "whatsapp://send?phone=\(cleanPhone)&text=\(encodedText)")
            webURL = URL(string: "https://wa.me/\(cleanPhone)?text=\(encodedText)")
        } else {
            nativeURL = URL(string: "whatsapp://send?text=\(encodedText)")
            webURL = URL(string: "https://api.whatsapp.com/send?text=\(encodedText)")
        }

        if let nativeURL, UIApplication.shared.canOpenURL(nativeURL) {
            UIApplication.shared.open(nativeURL, options: [:], completionHandler: nil)
            return true
        } else if let webURL, UIApplication.shared.canOpenURL(webURL) {
            UIApplication.shared.open(webURL, options: [:], completionHandler: nil)
            return true
        } else {
            let errorMsg = Language.get("POS_History_WhatsAppUnavailable", alter: "ثبّت واتساب على هذا الجهاز لمشاركة الإيصال.")
            onError?(errorMsg)
            return false
        }
    }
}

// MARK: - Date Horizons

enum POSDateHorizon: String, CaseIterable, Identifiable {
    case today
    case yesterday
    case week
    case month
    case all

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .today:
            return Language.get("POS_Horizon_Today", alter: "اليوم")
        case .yesterday:
            return Language.get("POS_Horizon_Yesterday", alter: "أمس")
        case .week:
            return Language.get("POS_Horizon_Week", alter: "الأسبوع")
        case .month:
            return Language.get("POS_Horizon_Month", alter: "الشهر")
        case .all:
            return Language.get("POS_Horizon_All", alter: "الكل")
        }
    }

    func matches(date: Date?) -> Bool {
        guard let date else { return self == .all }
        let calendar = Calendar.current
        let now = Date()

        switch self {
        case .today:
            return calendar.isDateInToday(date)
        case .yesterday:
            return calendar.isDateInYesterday(date)
        case .week:
            guard let sevenDaysAgo = calendar.date(byAdding: .day, value: -7, to: now) else { return true }
            return date >= sevenDaysAgo && date <= now
        case .month:
            guard let thirtyDaysAgo = calendar.date(byAdding: .day, value: -30, to: now) else { return true }
            return date >= thirtyDaysAgo && date <= now
        case .all:
            return true
        }
    }
}

// MARK: - Payment Method Filters

enum POSPaymentFilter: String, CaseIterable, Identifiable {
    case all
    case cash
    case card

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .all:
            return Language.get("POS_Filter_All", alter: "الكل")
        case .cash:
            return Language.get("POS_Filter_Cash", alter: "نقدي")
        case .card:
            return Language.get("POS_Filter_Card", alter: "شبكة")
        }
    }

    func matches(method: String) -> Bool {
        let lower = method.lowercased()
        switch self {
        case .all:
            return true
        case .cash:
            return lower.contains("cash")
        case .card:
            return lower.contains("card") || lower.contains("qib") || lower.contains("naps") || lower.contains("apple") || lower.contains("pos")
        }
    }
}

// MARK: - Status Filters

enum POSStatusFilter: String, CaseIterable, Identifiable {
    case all
    case completed
    case refunded
    case cancelled

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .all:
            return Language.get("POS_Filter_All", alter: "الكل")
        case .completed:
            return Language.get("POS_Filter_Completed", alter: "مكتمل")
        case .refunded:
            return Language.get("POS_Filter_Refunded", alter: "مسترد")
        case .cancelled:
            return Language.get("POS_Filter_Cancelled", alter: "ملغي")
        }
    }

    func matches(receipt: PPPOSReceipt) -> Bool {
        let status = receipt.status.lowercased()
        switch self {
        case .all:
            return true
        case .completed:
            return (status == "completed" || status.isEmpty) && receipt.refundedAmount <= 0
        case .refunded:
            return status == "refunded" || status == "partially_refunded" || receipt.refundedAmount > 0
        case .cancelled:
            return status == "cancelled" || status == "voided"
        }
    }
}

// MARK: - POS History ViewModel

@MainActor
final class POSHistoryViewModel: ObservableObject {
    @Published private(set) var receipts: [PPPOSReceipt] = []
    // No totals are confirmed before the first branch fetch starts on appearance.
    @Published private(set) var isLoading = true
    @Published var errorMessage: String?

    // Filters
    @Published var selectedHorizon: POSDateHorizon = .today
    @Published var selectedPaymentFilter: POSPaymentFilter = .all
    @Published var selectedStatusFilter: POSStatusFilter = .all
    @Published var searchQuery: String = ""

    // Reversal Operation In-Flight States
    @Published var isSubmittingReversal: Bool = false
    @Published var reversalError: String?

    private var loadGeneration = UUID()

    func load(branchID: String?) {
        let trimmed = branchID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let activeID = BranchContextStore.shared.activeBranch?.branchID.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let effectiveBranchID = !trimmed.isEmpty ? trimmed : activeID
        let generation = UUID()
        loadGeneration = generation
        receipts = []
        isLoading = true
        errorMessage = nil

        guard !effectiveBranchID.isEmpty else {
            isLoading = false
            errorMessage = Language.get("BranchContext_SelectBranch_Prompt", alter: "يرجى تحديد الفرع")
            return
        }

        PPPOSService.shared().fetchPOSHistory(branchID: effectiveBranchID) { [weak self] receipts, error in
            Task { @MainActor in
                guard let self, self.loadGeneration == generation else { return }
                self.isLoading = false
                if let error {
                    let nsError = error as NSError
                    if nsError.domain == "FIRFirestoreErrorDomain" && nsError.code == 7 ||
                       error.localizedDescription.localizedCaseInsensitiveContains("permission") ||
                       error.localizedDescription.localizedCaseInsensitiveContains("insufficient") {
                        self.errorMessage = Language.get(
                            "POS_Journal_PermissionDenied",
                            alter: "لا تملك صلاحية عرض إيصالات هذا الفرع."
                        )
                    } else if nsError.code == 14 ||
                              error.localizedDescription.localizedCaseInsensitiveContains("network") ||
                              error.localizedDescription.localizedCaseInsensitiveContains("unavailable") {
                        self.errorMessage = Language.get(
                            "POS_Journal_NetworkError",
                            alter: "تعذر الاتصال بالخادم لتحميل سجل المبيعات. يرجى التحقق من اتصال الإنترنت."
                        )
                    } else {
                        self.errorMessage = Language.get(
                            "POS_Journal_LoadFailed",
                            alter: "تعذر تحميل سجل المبيعات حالياً. يرجى المحاولة مرة أخرى."
                        )
                    }
                    return
                }
                let loaded = receipts ?? []
                self.receipts = loaded

                // Smart Horizon Default:
                // If "Today" is selected, but there are no sales recorded today,
                // and past sales exist in this branch, automatically switch to "All"
                // so the invoices/history are immediately visible to the operator!
                if self.selectedHorizon == .today && !loaded.isEmpty {
                    let todayReceipts = loaded.filter { POSDateHorizon.today.matches(date: $0.createdAt) }
                    if todayReceipts.isEmpty {
                        self.selectedHorizon = .all
                    }
                }
            }
        }
    }

    // MARK: - Horizon Filtered Set (Authoritative for Telemetry)

    var horizonReceipts: [PPPOSReceipt] {
        receipts.filter { selectedHorizon.matches(date: $0.createdAt) }
    }

    // MARK: - Filtered Receipts (Horizon + Query + Status + Payment)

    var filteredReceipts: [PPPOSReceipt] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).normalizedEnglishDigits.lowercased()
        return horizonReceipts.filter { receipt in
            // Payment filter
            guard selectedPaymentFilter.matches(method: receipt.paymentMethod) else { return false }

            // Status filter
            guard selectedStatusFilter.matches(receipt: receipt) else { return false }

            // Search query filter
            if !query.isEmpty {
                let idMatch = receipt.receiptID.normalizedEnglishDigits.lowercased().contains(query)
                let normIdMatch = POSReceiptFormat.receiptID(receipt.receiptID).normalizedEnglishDigits.lowercased().contains(query)
                let customerNameMatch = receipt.customerName.normalizedEnglishDigits.lowercased().contains(query)
                let customerPhoneMatch = receipt.customerPhone.normalizedEnglishDigits.lowercased().contains(query)
                let cashierMatch = (receipt.cashierName ?? "").normalizedEnglishDigits.lowercased().contains(query)
                let itemMatch = receipt.items.contains(where: { item in
                    item.name.normalizedEnglishDigits.lowercased().contains(query) ||
                    item.itemID.normalizedEnglishDigits.lowercased().contains(query) ||
                    item.unitRingTags.contains(where: { $0.normalizedEnglishDigits.lowercased().contains(query) })
                })
                return idMatch || normIdMatch || customerNameMatch || customerPhoneMatch || cashierMatch || itemMatch
            }

            return true
        }
    }

    // MARK: - Telemetry & Vital Signs (Based on selectedHorizon)

    var totalRevenue: Double {
        horizonReceipts.reduce(0.0) { sum, receipt in
            let status = receipt.status.lowercased()
            if status == "cancelled" || status == "voided" { return sum }
            let net = max(0.0, receipt.total - (receipt.creditContractVersion == 1 ? Double(receipt.creditedMinor) / 100 : receipt.refundedAmount))
            return sum + net
        }
    }

    var cashRevenue: Double {
        horizonReceipts.reduce(0.0) { sum, receipt in
            let status = receipt.status.lowercased()
            if status == "cancelled" || status == "voided" { return sum }
            guard receipt.creditContractVersion != 1, receipt.paymentMethod.lowercased() == "cash" else { return sum }
            return sum + max(0.0, receipt.total - receipt.refundedAmount)
        }
    }

    var cardRevenue: Double {
        horizonReceipts.reduce(0.0) { sum, receipt in
            let status = receipt.status.lowercased()
            if status == "cancelled" || status == "voided" { return sum }
            guard receipt.creditContractVersion != 1, ["card", "qib"].contains(receipt.paymentMethod.lowercased()) else { return sum }
            return sum + max(0.0, receipt.total - receipt.refundedAmount)
        }
    }

    var otherTenderRevenue: Double {
        horizonReceipts.reduce(0.0) { total, receipt in
            guard receipt.creditContractVersion != 1, !["cash", "card", "qib"].contains(receipt.paymentMethod.lowercased()), !["cancelled", "voided"].contains(receipt.status.lowercased()) else { return total }
            return total + max(0, receipt.total - receipt.refundedAmount)
        }
    }

    var totalRefunded: Double {
        horizonReceipts.reduce(0.0) { $0 + ($1.creditContractVersion == 1 ? Double($1.refundedMinor) / 100 : $1.refundedAmount) }
    }

    var totalTransactions: Int {
        horizonReceipts.filter {
            let st = $0.status.lowercased()
            return st != "cancelled" && st != "voided"
        }.count
    }

    var totalItemsSold: Double {
        horizonReceipts.reduce(0.0) { sum, receipt in
            let st = receipt.status.lowercased()
            if st == "cancelled" || st == "voided" { return sum }
            let itemsCount = receipt.items.reduce(0.0) { iSum, item in
                iSum + POSReceiptFormat.quantizedQuantity(item.quantityValue - item.refundedQuantityValue)
            }
            return sum + itemsCount
        }
    }

    var averageBasket: Double {
        guard totalTransactions > 0 else { return 0.0 }
        return totalRevenue / Double(totalTransactions)
    }

    var cashRatio: Double {
        let gross = cashRevenue + cardRevenue + otherTenderRevenue
        guard gross > 0 else { return 0.5 }
        return cashRevenue / gross
    }

    // MARK: - Reversal Actions

    @discardableResult
    func cancelTransaction(
        receipt: PPPOSReceipt,
        reason: String
    ) async -> Bool {
        isSubmittingReversal = true
        reversalError = nil

        let result: Result<Bool, Error> = await withCheckedContinuation { continuation in
            PPPOSService.shared().cancelTransaction(
                transactionID: receipt.receiptID,
                expectedStatus: receipt.status.isEmpty ? "completed" : receipt.status,
                reason: reason
            ) { success, error in
                if let error {
                    continuation.resume(returning: .failure(error))
                } else {
                    continuation.resume(returning: .success(success))
                }
            }
        }

        isSubmittingReversal = false
        switch result {
        case .success(let ok):
            if ok {
                load(branchID: BranchContextStore.shared.activeBranch?.branchID)
            }
            return ok
        case .failure(let error):
            reversalError = Self.localizedReversalError(error)
            return false
        }
    }

    @discardableResult
    func refundTransaction(
        receipt: PPPOSReceipt,
        refundAmount: Double,
        refundItems: [[String: Any]]?,
        reason: String,
        commandID: String? = nil
    ) async -> Bool {
        isSubmittingReversal = true
        reversalError = nil

        let result: Result<Bool, Error> = await withCheckedContinuation { continuation in
            PPPOSService.shared().refundTransaction(
                transactionID: receipt.receiptID,
                refundAmount: refundAmount,
                refundItems: refundItems,
                reason: reason,
                currency: receipt.currency.isEmpty ? "QAR" : receipt.currency,
                commandID: commandID
            ) { success, _, error in
                if let error {
                    continuation.resume(returning: .failure(error))
                } else {
                    continuation.resume(returning: .success(success))
                }
            }
        }

        isSubmittingReversal = false
        switch result {
        case .success(let ok):
            if ok {
                load(branchID: BranchContextStore.shared.activeBranch?.branchID)
            }
            return ok
        case .failure(let error):
            reversalError = Self.localizedReversalError(error)
            return false
        }
    }

    // MARK: - Reversal Error Localization

    static func localizedReversalError(_ error: Error) -> String {
        let nsError = error as NSError

        let detailsDict = (nsError.userInfo["details"] as? [String: Any])
            ?? (nsError.userInfo["FIRFunctionsErrorDetailsKey"] as? [String: Any])
            ?? [:]

        let domainCode = (detailsDict["domainCode"] as? String) ?? ""
        switch domainCode {
        case "POS_TRANSACTION_STATUS_CHANGED":
            return Language.get("POS_Error_StatusChanged", alter: "تغيرت حالة المعاملة، يرجى تحديث القائمة قبل المحاولة مجدداً.")
        case "POS_INSUFFICIENT_STOCK":
            return Language.get("POS_Error_InsufficientStock", alter: "الكمية المتاحة في المخزون لا تسمح بإتمام هذه العملية.")
        default:
            break
        }

        if let msg = detailsDict["message"] as? String, !msg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return msg
        }

        let trimmedDesc = nsError.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        let isFunctionsDomain = nsError.domain == "com.firebase.functions" || nsError.domain.contains("FIRFunctions")

        if isFunctionsDomain || trimmedDesc.uppercased() == "INTERNAL" {
            switch nsError.code {
            case 7: // Permission Denied
                return Language.get("POS_Error_PermissionDenied", alter: "ليس لديك صلاحية لإجراء استرداد أو إبطال المعاملات المالية (payments.refund).")
            case 16: // Unauthenticated
                return Language.get("POS_Error_Unauthenticated", alter: "انتهت صلاحية الجلسة، يرجى تسجيل الدخول مرة أخرى.")
            case 9: // Failed Precondition
                if trimmedDesc.contains("Non-cash") {
                    return Language.get("POS_Error_NonCash", alter: "لا يمكن استرداد العمليات غير النقدية تلقائياً؛ تتطلب تسوية عبر بوابة الدفع.")
                }
                if trimmedDesc.contains("already finalized") {
                    return Language.get("POS_Error_Finalized", alter: "تم إغلاق أو استرداد هذه المعاملة مسبقاً.")
                }
                if trimmedDesc.contains("Only completed") {
                    return Language.get("POS_Error_OnlyCompleted", alter: "يمكن استرداد المعاملات المكتملة فقط.")
                }
                return trimmedDesc
            case 13: // Internal
                return Language.get("POS_Error_InstanceUnavailable", alter: "الخادم قيد الاستجابة أو قيد بدء التشغيل السحابي. يرجى المحاولة مرة أخرى الآن.")
            case 14: // Unavailable
                return Language.get("POS_Error_Unavailable", alter: "تعذر الاتصال بالخادم، يرجى التحقق من الاتصال بالإنترنت والمحاولة مجدداً.")
            default:
                if trimmedDesc.uppercased() == "INTERNAL" {
                    return Language.get("POS_Error_InstanceUnavailable", alter: "الخادم قيد الاستجابة أو قيد بدء التشغيل السحابي. يرجى المحاولة مرة أخرى الآن.")
                }
                return trimmedDesc
            }
        }

        return trimmedDesc.isEmpty ? Language.get("Error_Unknown", alter: "حدث خطأ غير متوقع. يرجى المحاولة لاحقاً.") : trimmedDesc
    }
}

// MARK: - Journal Primitives

private struct POSJournalButtonStyle: ButtonStyle {
    var filled = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(filled ? Color.white : AdminSurface.primary)
            .background(
                filled
                    ? (configuration.isPressed ? AdminSurface.primaryPressed : AdminSurface.primary)
                    : (configuration.isPressed ? AdminSurface.backgroundSecondary : Color.clear),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .opacity(isEnabled ? 1 : 0.5)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Amounts stay in their own directional island; surrounding content keeps language direction.
private struct POSJournalAmount: View {
    let value: Double
    let currency: String
    var prominent = false
    var amountFont: Font? = nil

    private var currencyLabel: String {
        currency.isEmpty || currency.uppercased() == "QAR"
            ? Language.get("QAR", alter: "ر.ق")
            : currency.uppercased()
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                amount
                currencyText
            }
            .fixedSize(horizontal: true, vertical: false)
            .environment(\.layoutDirection, .leftToRight)
            VStack(alignment: .leading, spacing: 2) {
                amount
                currencyText
            }
            .environment(\.layoutDirection, .leftToRight)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(POSReceiptFormat.currency(value, code: currency))
    }

    private var amount: some View {
        Text(verbatim: value.englishDigits(decimals: 2))
            .font(amountFont ?? (prominent ? AdminType.title : AdminType.headline))
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
    }

    private var currencyText: some View {
        Text(currencyLabel)
            .font(prominent ? AdminType.subheadline : AdminType.captionBold)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct POSHistoryDayGroup: Identifiable {
    let day: Date?
    let receipts: [PPPOSReceipt]
    var id: String { day.map { String($0.timeIntervalSince1970) } ?? "undated" }

    var localizedTitle: String {
        guard let day else { return Language.get("POS_Journal_Undated", alter: "التاريخ غير متوفر") }
        if Calendar.current.isDateInToday(day) { return POSDateHorizon.today.localizedTitle }
        if Calendar.current.isDateInYesterday(day) { return POSDateHorizon.yesterday.localizedTitle }
        return day.formatted(
            Date.FormatStyle(date: .complete, time: .omitted)
                .locale(Locale(identifier: Language.isRTL() ? "ar_QA" : "en_US"))
        )
    }

    static func make(from receipts: [PPPOSReceipt]) -> [Self] {
        let calendar = Calendar.current
        let groups = Dictionary(grouping: receipts) { receipt in
            receipt.createdAt.map { calendar.startOfDay(for: $0) }
        }
        return groups.map { Self(day: $0.key, receipts: $0.value) }
            .sorted {
                switch ($0.day, $1.day) {
                case let (lhs?, rhs?): return lhs > rhs
                case (_?, nil): return true
                default: return false
                }
            }
    }
}

// MARK: - Journal workspace shared by sales and quotations

/// The available window may be much narrower than the physical iPad screen.
struct POSJournalViewport<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder let content: (CGFloat?) -> Content

    var body: some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            GeometryReader { viewport in
                let width = viewport.size.width
                content(width >= 800 && typeSize < .xxxLarge ? width : nil)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            content(nil)
        }
    }
}

/// Preserve the original reading order on compact presentations. On a wide
/// canvas a long manifest can scroll without pushing the other controls away.
struct POSJournalForm<Leading: View, Trailing: View>: View {
    var alignment: HorizontalAlignment = .center
    let spacing: CGFloat
    var top: CGFloat = AdminSpacing.screenMargin
    var bottom: CGFloat = AdminSpacing.screenMargin
    var horizontal: CGFloat = AdminSpacing.screenMargin
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        POSJournalViewport { width in
            if width != nil {
                HStack(alignment: .top, spacing: 0) {
                    ScrollView {
                        VStack(alignment: alignment, spacing: spacing) { leading() }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(AdminSpacing.screenMargin)
                    }
                    Divider().overlay(AdminSurface.hairline)
                    ScrollView {
                        VStack(alignment: alignment, spacing: spacing) { trailing() }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(AdminSpacing.screenMargin)
                    }
                }
                .frame(maxWidth: 1320)
            } else {
                ScrollView {
                    VStack(alignment: alignment, spacing: spacing) {
                        leading()
                        trailing()
                    }
                    .padding(.horizontal, horizontal)
                    .padding(.top, top)
                    .padding(.bottom, bottom)
                }
            }
        }
    }
}

/// Only the detail scroll position belongs to the selected document.
/// The journal keeps its focus, refresh owner and scroll position across selections.
struct POSJournalWorkspace<Record: Identifiable, Journal: View, Detail: View>: View where Record.ID == String {
    let selection: () -> Record?
    let journal: (String?) -> Journal
    let detail: (Record) -> Detail

    var body: some View {
        POSJournalViewport { width in
            if UIDevice.current.userInterfaceIdiom == .pad {
                let record = width == nil ? nil : selection()
                HStack(spacing: 0) {
                    journal(record?.id)
                        .frame(width: record == nil ? nil : width.map { min(560, max(376, $0 * 0.45)) })
                    if let record {
                        Divider().overlay(AdminSurface.hairline)
                        detail(record)
                            .id(record.id)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(AdminSurface.background)
                    }
                }
            } else {
                journal(nil)
            }
        }
    }
}

struct POSJournalReview<Status: View, Content: View>: View {
    let number: String
    let actionTitle: String
    let onOpen: () -> Void
    @ViewBuilder let status: () -> Status
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: AdminSpacing.md) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: number)
                        .font(AdminType.title2)
                        .monospacedDigit()
                        .foregroundStyle(AdminSurface.primaryText)
                        .environment(\.layoutDirection, .leftToRight)
                    status()
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)

                Button(action: onOpen) {
                    HStack(spacing: 8) {
                        Text(actionTitle)
                            .font(AdminType.headline)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.up.forward")
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(POSJournalButtonStyle())
                .background(AdminSurface.primarySoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                content()
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(AdminSpacing.screenMargin)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

// MARK: - Branch Sales Journal

struct AdminPOSHistoryView: View {
    let session: AdminSession
    var onDismiss: (() -> Void)? = nil
    var onStartFastSell: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var branchStore = BranchContextStore.shared
    @StateObject private var viewModel = POSHistoryViewModel()

    // Presentation States
    @State private var selectedDossierReceipt: PPPOSReceipt? = nil
    @State private var previewID: String?
    @State private var receiptForThermalPrint: POSCompletedReceipt? = nil
    @State private var receiptNoticeForPrint: String? = nil
    @State private var receiptForRefund: PPPOSReceipt? = nil
    @State private var receiptForLivePetReturn: PPPOSReceipt? = nil
    @State private var receiptForCancel: PPPOSReceipt? = nil
    @State private var copyToastText: String? = nil
    @State private var copyToastID = UUID()
    @State private var isShowingFastSell: Bool = false
    @State private var isPeriodDetailsExpanded = false
    @FocusState private var isSearchFocused: Bool
    @ScaledMetric(relativeTo: .body) private var searchControlHeight: CGFloat = 44

    init(session: AdminSession, onDismiss: (() -> Void)? = nil, onStartFastSell: (() -> Void)? = nil) {
        self.session = session
        self.onDismiss = onDismiss
        self.onStartFastSell = onStartFastSell
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AdminSurface.background.ignoresSafeArea()

                VStack(spacing: 0) {
                    navigationHeaderView
                    POSJournalWorkspace(
                        selection: currentPreview,
                        journal: journalList,
                        detail: journalReview
                    )
                }

                // Copy Toast Notification
                if let toast = copyToastText {
                    VStack {
                        Spacer()
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(Color(uiColor: .ppSuccess))
                            Text(toast)
                                .font(AdminType.captionBold)
                                .foregroundColor(.white)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.85), in: Capsule())
                        .padding(.bottom, 16)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                        .accessibilityElement(children: .combine)
                        .allowsHitTesting(false)
                    }
                    .zIndex(100)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if AdminRoute.pointOfSale.isAuthorized(for: session) && !isSearchFocused {
                    newSaleRail
                }
            }
            .navigationBarHidden(true)
            .toolbar(.hidden, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
            .environment(\.locale, Locale(identifier: Language.isRTL() ? "ar_QA" : "en_US"))
            .task(id: copyToastID) {
                guard let text = copyToastText else { return }
                do { try await Task.sleep(nanoseconds: 2_200_000_000) } catch { return }
                if copyToastText == text {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { copyToastText = nil }
                }
            }
            .onAppear {
                viewModel.load(branchID: branchStore.activeBranch?.branchID)
            }
            .onChange(of: branchStore.activeBranch?.branchID) { branchID in
                previewID = nil
                viewModel.load(branchID: branchID)
            }
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("PPAccountingDataDidChangeNotification"))) { notification in
                if let branchID = notification.userInfo?["branchId"] as? String,
                   branchID != branchStore.activeBranch?.branchID { return }
                viewModel.load(branchID: branchStore.activeBranch?.branchID)
            }
            // Thermal Receipt Sheet
            .sheet(item: $receiptForThermalPrint, onDismiss: { receiptNoticeForPrint = nil }) { completedReceipt in
                POSCompletedReceiptSheet(receipt: completedReceipt, notice: receiptNoticeForPrint)
            }
            // Transaction Dossier Push Navigation
            .navigationDestination(item: $selectedDossierReceipt) { original in
                let receipt = viewModel.receipts.first(where: { $0.receiptID == original.receiptID }) ?? original
                POSTransactionDossierSheet(
                    receipt: receipt,
                    onPrint: {
                        selectedDossierReceipt = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            receiptNoticeForPrint = (receipt.refundedAmount > 0 || receipt.status.lowercased() == "refunded" || receipt.status.lowercased() == "partially_refunded")
                                ? Language.get("POS_Receipt_RefundDossier_Notice", alter: "معاملة مستردة - إيصال الاسترداد المالي المعتمد.")
                                : nil
                            receiptForThermalPrint = POSCompletedReceipt(receipt: receipt)
                        }
                    },
                    onRefund: {
                        selectedDossierReceipt = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            if receipt.hasIndividuallyTrackedLivePets && !receipt.hasGenericMerchandise {
                                receiptForLivePetReturn = receipt
                            } else {
                                receiptForRefund = receipt
                            }
                        }
                    },
                    onCancel: {
                        selectedDossierReceipt = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            receiptForCancel = receipt
                        }
                    },
                    onCopied: { text in
                        showToast(text)
                    }
                )
            }
            // Live Pet Return Coordinator (Full Screen)
            .fullScreenCover(item: $receiptForLivePetReturn) { receipt in
                LivePetReturnCoordinatorView(
                    receipt: receipt,
                    onProceedToMerchandiseRefund: { mixedReceipt in
                        receiptForLivePetReturn = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            receiptForRefund = mixedReceipt
                        }
                    },
                    onComplete: { returnCase in
                        receiptForLivePetReturn = nil
                        viewModel.load(branchID: BranchContextStore.shared.activeBranch?.branchID)
                        showToast(Language.get("LivePet_Confirm_SuccessTitle", alter: "تم تسجيل استرجاع الحيوان بنجاح"))
                    }
                )
            }
            // Refund Studio Push Navigation
            .navigationDestination(item: $receiptForRefund) { receipt in
                POSRefundStudioSheet(
                    receipt: receipt,
                    viewModel: viewModel,
                    onSuccess: { refundedReceipt in
                        receiptForRefund = nil
                        showToast(Language.get("POS_Refund_Success_Title", alter: "تم الاسترداد بنجاح"))
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                            receiptNoticeForPrint = Language.get(
                                "POS_Receipt_RefundSuccess_Notice",
                                alter: "تم تسجيل الاسترداد بنجاح في النظام. إيصال الاسترداد جاهز للطباعة والمشاركة."
                            )
                            receiptForThermalPrint = POSCompletedReceipt(receipt: refundedReceipt)
                        }
                    }
                )
            }
            // Cancel / Void Confirmation Sheet
            .sheet(item: $receiptForCancel) { receipt in
                POSCancelConfirmationSheet(
                    receipt: receipt,
                    viewModel: viewModel,
                    onSuccess: {
                        receiptForCancel = nil
                        showToast(Language.get("POS_Cancel_Success_Title", alter: "تم إلغاء المعاملة"))
                    }
                )
                .posRegisterPage()
            }
            // Fast Sell Push Navigation
            .background(
                NavigationLink(
                    isActive: $isShowingFastSell,
                    destination: {
                        AdminPOSFastSellView(session: session) {
                            isShowingFastSell = false
                            viewModel.load(branchID: branchStore.activeBranch?.branchID)
                        }
                        .navigationTitle("")
                        .navigationBarTitleDisplayMode(.inline)
                        .navigationBarBackButtonHidden(true)
                        .navigationBarHidden(true)
                        .toolbar(.hidden, for: .navigationBar)
                        .ignoresSafeArea()
                    },
                    label: {
                        EmptyView()
                    }
                )
                .hidden()
                .accessibilityHidden(true)
            )
            .enableSwipeToPop {
                let impact = UIImpactFeedbackGenerator(style: .light)
                impact.impactOccurred()
                if let onDismiss {
                    onDismiss()
                } else {
                    dismiss()
                }
            }
        }
    }

    private func currentPreview() -> PPPOSReceipt? {
        guard !viewModel.isLoading, viewModel.errorMessage == nil else { return nil }
        let visible = viewModel.filteredReceipts
        if let previewID, let match = visible.first(where: { $0.id == previewID }) { return match }
        return visible.first
    }

    private func journalList(activeID: String?) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                PPAdminBranchSwitcherBar(style: .journal, horizontalPadding: 0)
                periodStatement
                receiptLocator
                ledgerSection(previewID: activeID)
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(.horizontal, AdminSpacing.screenMargin)
            .padding(.top, 20)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable {
            viewModel.load(branchID: branchStore.activeBranch?.branchID)
            // Keep the refresh indicator tied to this fetch, not a cosmetic delay.
            while viewModel.isLoading && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
    }

    private func journalReview(_ receipt: PPPOSReceipt) -> some View {
        POSJournalReview(
            number: POSReceiptFormat.receiptID(receipt.receiptID),
            actionTitle: Language.get("POS_Card_TapToView", alter: "فتح تفاصيل المعاملة وإجراءاتها"),
            onOpen: {
                isSearchFocused = false
                selectedDossierReceipt = receipt
            },
            status: { POSTransactionCard.statusLabel(for: receipt) }
        ) {
            DossierFinancialCard(receipt: receipt, effectiveRefundedAmount: DossierFinancialCard.refundedAmount(for: receipt))
            Text(Language.get("POS_Dossier_Items_Section", alter: "العناصر المشتراة"))
                .font(AdminType.headline)
                .foregroundStyle(AdminSurface.primaryText)
                .accessibilityAddTraits(.isHeader)
            ForEach(receipt.items.indices, id: \.self) { index in
                DossierItemRow(
                    item: receipt.items[index],
                    isLast: index == receipt.items.count - 1,
                    currency: receipt.currency
                )
            }
        }
    }

    // MARK: - Document Heading

    private var navigationHeaderView: some View {
        HStack(alignment: .center, spacing: 12) {
            AdminSquircleBackButton {
                isSearchFocused = false
                if let onDismiss { onDismiss() } else { dismiss() }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(Language.get("POS_History_Title", alter: "سجل المبيعات"))
                    .font(PPBrandFont.bold(20, relativeTo: .title3))
                    .foregroundStyle(AdminSurface.primaryText)
                    .accessibilityAddTraits(.isHeader)
                if !dynamicTypeSize.isAccessibilitySize {
                    Text(loadStatus)
                        .font(PPBrandFont.regular(12, relativeTo: .caption))
                        .foregroundStyle(AdminSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                isSearchFocused = false
                viewModel.load(branchID: branchStore.activeBranch?.branchID)
            } label: {
                Group {
                    if viewModel.isLoading {
                        ProgressView().tint(AdminSurface.primary)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 19, weight: .medium))
                    }
                }
                .frame(width: 44, height: 44)
            }
            .buttonStyle(POSReceiptActionStyle(cornerRadius: 14))
            .disabled(viewModel.isLoading)
            .accessibilityLabel(Language.get("Refresh", alter: "تحديث"))
            .accessibilityValue(loadStatus)
        }
        .padding(.horizontal, AdminSpacing.screenMargin)
        .padding(.vertical, 8)
        .frame(maxWidth: 1040)
    }

    private var loadStatus: String {
        if viewModel.isLoading { return Language.get("POS_Journal_Loading", alter: "جارٍ تحميل إيصالات الفرع…") }
        if viewModel.errorMessage != nil { return Language.get("POS_Journal_Unavailable", alter: "تعذر تحميل الإيصالات") }
        return Language.get("POS_Journal_Loaded", alter: "تم تحميل إيصالات الفرع")
    }

    // MARK: - Period Statement

    private var periodStatement: some View {
        VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 16) {
                    netRevenueLabel
                    Spacer(minLength: 8)
                    periodControl
                }
                VStack(alignment: .leading, spacing: 4) {
                    netRevenueLabel
                    periodControl
                }
            }
            if !viewModel.isLoading && viewModel.errorMessage == nil {
                POSJournalAmount(value: viewModel.totalRevenue, currency: "QAR", prominent: true)
                    .foregroundStyle(AdminSurface.primary)
                Text(String(
                    format: Language.get("POS_Journal_ActivityFormat", alter: "%@ معاملات · %@ قطع مباعة"),
                    viewModel.totalTransactions.englishDigits,
                    POSReceiptFormat.quantity(viewModel.totalItemsSold)
                ))
                .font(AdminType.subheadline)
                .foregroundStyle(AdminSurface.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

                DisclosureGroup(isExpanded: $isPeriodDetailsExpanded) {
                    periodFacts
                        .padding(.top, 12)
                        .padding(.bottom, 4)
                } label: {
                    Text(Language.get("POS_Journal_PeriodDetails", alter: "تفاصيل الفترة"))
                        .font(AdminType.subheadlineBold)
                        .frame(minHeight: 44, alignment: .leading)
                }
                .tint(AdminSurface.primary)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: isPeriodDetailsExpanded)
            } else if viewModel.isLoading {
                HStack(spacing: 12) {
                    ProgressView().tint(AdminSurface.primary)
                    Text(Language.get("POS_Journal_Loading", alter: "جارٍ تحميل إيصالات الفرع…"))
                        .font(AdminType.body)
                        .foregroundStyle(AdminSurface.secondaryText)
                }
                .padding(.vertical, 12)
            }
            Text(Language.get("POS_Journal_Scope", alter: "إجماليات الفترة محسوبة من أحدث ٢٥٠ إيصالًا للفرع كحد أقصى."))
                .font(AdminType.caption)
                .foregroundStyle(AdminSurface.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Divider().overlay(AdminSurface.hairline)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var netRevenueLabel: some View {
        Text(Language.get("POS_Telemetry_NetRevenue", alter: "صافي الإيرادات"))
            .font(AdminType.subheadlineBold)
            .foregroundStyle(AdminSurface.primaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var periodControl: some View {
        Menu {
            Picker(Language.get("POS_Journal_Period", alter: "الفترة"), selection: $viewModel.selectedHorizon) {
                ForEach(POSDateHorizon.allCases) { horizon in
                    Text(periodTitle(horizon)).tag(horizon)
                }
            }
        } label: {
            Label {
                Text(periodTitle(viewModel.selectedHorizon))
                    .font(AdminType.subheadlineBold)
            } icon: {
                Image(systemName: "calendar")
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .foregroundStyle(AdminSurface.primary)
            .background(AdminSurface.backgroundSecondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .accessibilityLabel(Language.get("POS_Journal_Period", alter: "الفترة"))
        .accessibilityValue(periodTitle(viewModel.selectedHorizon))
    }

    private func periodTitle(_ horizon: POSDateHorizon) -> String {
        switch horizon {
        case .week: return Language.get("POS_Journal_Last7Days", alter: "آخر ٧ أيام")
        case .month: return Language.get("POS_Journal_Last30Days", alter: "آخر ٣٠ يومًا")
        case .all: return Language.get("POS_Journal_LatestReceipts", alter: "أحدث الإيصالات")
        default: return horizon.localizedTitle
        }
    }

    @ViewBuilder
    private var periodFacts: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 18) { periodFactContent }
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 24, alignment: .leading)], alignment: .leading, spacing: 18) {
                periodFactContent
            }
        }
    }

    @ViewBuilder
    private var periodFactContent: some View {
        periodFact(title: Language.get("POS_Telemetry_Cash", alter: "نقدي"), amount: viewModel.cashRevenue)
        periodFact(title: POSCreditAccountCopy.text("card"), amount: viewModel.cardRevenue)
        periodFact(title: POSCreditAccountCopy.text("OtherTenderSales"), amount: viewModel.otherTenderRevenue)
        POSCreditReportLink(branchID: branchStore.activeBranch?.branchID ?? "")
        periodFact(title: Language.get("POS_Telemetry_AvgBasket", alter: "متوسط السلة"), amount: viewModel.averageBasket)
        periodFact(title: Language.get("POS_Telemetry_Refunds", alter: "المستردات"), amount: viewModel.totalRefunded)
    }

    private func periodFact(title: String, amount: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(AdminType.caption)
                .foregroundStyle(AdminSurface.secondaryText)
            POSJournalAmount(value: amount, currency: "QAR")
                .foregroundStyle(AdminSurface.primaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Receipt Locator

    private var receiptLocator: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(AdminSurface.secondaryText)
                    .accessibilityHidden(true)
                TextField(Language.get("POS_Journal_Search", alter: "ابحث عن إيصال"), text: $viewModel.searchQuery, prompt: Text(""))
                    .font(AdminType.body)
                    .foregroundStyle(AdminSurface.primaryText)
                    .multilineTextAlignment(.leading)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .focused($isSearchFocused)
                    .onSubmit { isSearchFocused = false }
                    .frame(minHeight: searchControlHeight)
                    .overlay(alignment: .leading) {
                        if viewModel.searchQuery.isEmpty {
                            Text(Language.get("POS_Journal_Search", alter: "ابحث عن إيصال"))
                                .font(AdminType.body)
                                .foregroundStyle(AdminSurface.secondaryText)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
                    .accessibilityLabel(Language.get("POS_Journal_Search", alter: "ابحث عن إيصال"))
                    .accessibilityHint(Language.get("POS_Journal_SearchHint", alter: "رقم الإيصال، العميل، الهاتف، الصنف أو رقم الحلقة"))
                if !viewModel.searchQuery.isEmpty {
                    Button { viewModel.searchQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(POSJournalButtonStyle())
                    .accessibilityLabel(Language.get("Clear", alter: "مسح"))
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, viewModel.searchQuery.isEmpty ? 14 : 2)
            .padding(.vertical, 4)
            .frame(minHeight: 52)
            .background(AdminSurface.backgroundSecondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
            layout {
                Menu {
                    Picker(Language.get("POS_Journal_Payment", alter: "الدفع"), selection: $viewModel.selectedPaymentFilter) {
                        ForEach(POSPaymentFilter.allCases) { filter in
                            Text(filter.localizedTitle).tag(filter)
                        }
                    }
                } label: {
                    filterLabel(title: Language.get("POS_Journal_Payment", alter: "الدفع"), value: viewModel.selectedPaymentFilter.localizedTitle, isFiltered: viewModel.selectedPaymentFilter != .all)
                }
                .accessibilityLabel(Language.get("POS_Journal_Payment", alter: "الدفع"))
                .accessibilityValue(viewModel.selectedPaymentFilter.localizedTitle)
                Menu {
                    Picker(Language.get("POS_Journal_Status", alter: "الحالة"), selection: $viewModel.selectedStatusFilter) {
                        ForEach(POSStatusFilter.allCases) { filter in
                            Text(filter.localizedTitle).tag(filter)
                        }
                    }
                } label: {
                    filterLabel(title: Language.get("POS_Journal_Status", alter: "الحالة"), value: viewModel.selectedStatusFilter.localizedTitle, isFiltered: viewModel.selectedStatusFilter != .all)
                }
                .accessibilityLabel(Language.get("POS_Journal_Status", alter: "الحالة"))
                .accessibilityValue(viewModel.selectedStatusFilter.localizedTitle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if hasReceiptFilters {
                Button {
                    isSearchFocused = false
                    viewModel.selectedPaymentFilter = .all
                    viewModel.selectedStatusFilter = .all
                    viewModel.searchQuery = ""
                } label: {
                    Label(Language.get("POS_Journal_ClearFilters", alter: "مسح الفلاتر"), systemImage: "xmark")
                        .font(AdminType.captionBold)
                        .frame(minHeight: 44)
                }
                .buttonStyle(POSJournalButtonStyle())
            }
        }
    }

    private var hasReceiptFilters: Bool {
        viewModel.selectedPaymentFilter != .all || viewModel.selectedStatusFilter != .all || !viewModel.searchQuery.isEmpty
    }

    private func filterLabel(title: String, value: String, isFiltered: Bool) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(AdminType.caption).foregroundStyle(AdminSurface.secondaryText)
                Text(value).font(AdminType.subheadlineBold)
            }
            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                .accessibilityHidden(true)
        }
        .foregroundStyle(isFiltered ? AdminSurface.primary : AdminSurface.primaryText)
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil, minHeight: 44, alignment: .leading)
        .background(AdminSurface.backgroundSecondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
    }

    // MARK: - Receipt Journal

    @ViewBuilder
    private func ledgerSection(previewID activeID: String?) -> some View {
        if let error = viewModel.errorMessage {
            journalNotice(symbol: "exclamationmark.triangle", title: Language.get("POS_Journal_ErrorTitle", alter: "تعذر تحميل إيصالات هذا الفرع"), message: error)
            Button {
                viewModel.load(branchID: branchStore.activeBranch?.branchID)
            } label: {
                Label(Language.get("Retry", alter: "إعادة المحاولة"), systemImage: "arrow.clockwise")
                    .font(AdminType.headline)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 48)
            }
            .buttonStyle(POSJournalButtonStyle(filled: true))
            Text(Language.get("POS_Journal_ErrorHelp", alter: "حدّث للمحاولة مجددًا، أو اختر فرعًا آخر."))
                .font(AdminType.caption)
                .foregroundStyle(AdminSurface.secondaryText)
        } else if viewModel.isLoading {
            // The period statement owns progress. No unconfirmed zero totals or empty claim.
            EmptyView()
        } else if viewModel.filteredReceipts.isEmpty {
            if viewModel.receipts.isEmpty {
                journalNotice(
                    symbol: "receipt",
                    title: Language.get("POS_History_Empty", alter: "لا توجد معاملات بيع"),
                    message: Language.get("POS_Journal_EmptyHelp", alter: "لم تُرجع النتائج إيصالات لهذا الفرع. تحقق من اختيار الفرع أو ابدأ عملية بيع جديدة.")
                )
            } else {
                journalNotice(
                    symbol: "magnifyingglass",
                    title: Language.get("POS_Journal_NoMatches", alter: "لا توجد إيصالات مطابقة"),
                    message: Language.get("POS_Journal_NoMatchesHelp", alter: "غيّر البحث أو الفلاتر، أو اعرض أحدث إيصالات هذا الفرع.")
                )
                Button {
                    isSearchFocused = false
                    viewModel.selectedHorizon = .all
                    viewModel.selectedPaymentFilter = .all
                    viewModel.selectedStatusFilter = .all
                    viewModel.searchQuery = ""
                } label: {
                    Label(Language.get("POS_Journal_LatestReceipts", alter: "أحدث الإيصالات"), systemImage: "clock.arrow.circlepath")
                        .font(AdminType.subheadlineBold)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 48)
                }
                .buttonStyle(POSJournalButtonStyle())
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        receiptsHeading
                        resultCount
                        Spacer(minLength: 4)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        receiptsHeading
                        resultCount
                    }
                }
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(POSHistoryDayGroup.make(from: viewModel.filteredReceipts)) { group in
                        Section {
                            ForEach(group.receipts, id: \.receiptID) { receipt in
                                POSTransactionCard(
                                    receipt: receipt,
                                    previewSelected: activeID.map { $0 == receipt.id },
                                    onTap: {
                                        isSearchFocused = false
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        if activeID != nil {
                                            previewID = receipt.id
                                        } else {
                                            selectedDossierReceipt = receipt
                                        }
                                    },
                                    onPrint: {
                                        isSearchFocused = false
                                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                        receiptForThermalPrint = POSCompletedReceipt(receipt: receipt)
                                    },
                                    onCopyID: { id in
                                        UIPasteboard.general.string = id
                                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                                        showToast(Language.get("POS_Receipt_Copy_Success", alter: "تم نسخ رقم الإيصال إلى الحافظة"))
                                    }
                                )
                                Divider().overlay(AdminSurface.hairline)
                            }
                        } header: {
                            Text(group.localizedTitle)
                                .font(AdminType.captionBold)
                                .foregroundStyle(AdminSurface.secondaryText)
                                .padding(.top, 10)
                                .padding(.bottom, 4)
                                .accessibilityAddTraits(.isHeader)
                        }
                    }
                }
            }
        }
    }

    private var receiptsHeading: some View {
        Text(Language.get("POS_Journal_Receipts", alter: "الإيصالات"))
            .font(AdminType.title3)
            .foregroundStyle(AdminSurface.primaryText)
            .accessibilityAddTraits(.isHeader)
    }

    private var resultCount: some View {
        Text(String(format: Language.get("POS_Journal_ResultCountFormat", alter: "%@ إيصالات مطابقة"), viewModel.filteredReceipts.count.englishDigits))
            .font(AdminType.caption)
            .foregroundStyle(AdminSurface.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func journalNotice(symbol: String, title: String, message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(AdminSurface.primary)
                .accessibilityHidden(true)
            Text(title)
                .font(AdminType.title2)
                .foregroundStyle(AdminSurface.primaryText)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(AdminType.body)
                .foregroundStyle(AdminSurface.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 14)
    }

    // MARK: - Sale Action

    private var newSaleRail: some View {
        VStack(spacing: 0) {
            Divider().overlay(AdminSurface.hairline)
            Button {
                guard AdminRoute.pointOfSale.isAuthorized(for: session),
                      branchStore.activeBranch != nil else { return }
                isSearchFocused = false
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                if let onStartFastSell { onStartFastSell() } else { isShowingFastSell = true }
            } label: {
                Label(Language.get("POS_Journal_NewSale", alter: "بيع جديد"), systemImage: "plus")
                    .font(AdminType.headline)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(POSJournalButtonStyle(filled: true))
            .disabled(branchStore.activeBranch == nil)
            .frame(maxWidth: 520)
            .padding(.horizontal, AdminSpacing.screenMargin)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .background(AdminSurface.surface)
    }

    private func showToast(_ text: String) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            copyToastID = UUID()
            copyToastText = text
        }
        UIAccessibility.post(notification: .announcement, argument: text)
    }

}

// MARK: - Living Transaction Dossier Card

/// Owns the local attachment until the share controller releases it, including cancellation.
private final class POSHistoryReceiptShare: Identifiable {
    let id = UUID()
    let fileURL: URL
    let message: String

    @MainActor
    init(receipt: POSCompletedReceipt) throws {
        fileURL = try POSReceiptPDFExporter.temporaryPDF(for: receipt)
        message = String(
            format: Language.get("POS_History_ReceiptMessage", alter: "مرحباً،\nمرفق إيصال معاملتكم رقم %@ من بيور بتس 🐾\nشكراً لتعاملكم معنا."),
            receipt.formattedReceiptID
        )
    }

    deinit {
        try? FileManager.default.removeItem(at: fileURL)
    }
}

private struct POSHistoryReceiptShareSheet: UIViewControllerRepresentable {
    let share: POSHistoryReceiptShare
    let onFailure: () -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIActivityViewController {
        // WhatsApp's URL scheme accepts text, not local attachments. The native share
        // extension receives both items and lets the operator choose the recipient.
        let controller = UIActivityViewController(
            activityItems: [share.fileURL, share.message],
            applicationActivities: nil
        )
        controller.completionWithItemsHandler = { _, _, _, error in
            Task { @MainActor in
                dismiss()
                if error != nil { onFailure() }
            }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Receipt utilities use quiet ink; their own disabled states remain legible.
private struct POSReceiptActionStyle: ButtonStyle {
    var surface: Color = AdminSurface.backgroundSecondary
    var cornerRadius: CGFloat = 10
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? AdminSurface.primaryText : AdminSurface.secondaryText)
            .background(
                configuration.isPressed ? AdminSurface.hairline : surface,
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct POSTransactionCard: View {
    let receipt: PPPOSReceipt
    let previewSelected: Bool?
    let onTap: () -> Void
    let onPrint: () -> Void
    let onCopyID: (String) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var receiptShare: POSHistoryReceiptShare?
    @State private var feedbackMessage: String?
    @State private var isPreparingReceipt = false
    @State private var shareFailed = false
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button(action: onTap) {
                receiptContent
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(POSJournalButtonStyle())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(previewSelected == true ? .isSelected : [])
            .accessibilityHint(previewSelected == nil
                ? Language.get("POS_Card_TapToView", alter: "فتح تفاصيل المعاملة وإجراءاتها")
                : Language.get("POS_Journal_OpenReceipt", alter: "مراجعة الإيصال"))
            copyIdentity
            contactActions
        }
        .padding(.vertical, 12)
        .multilineTextAlignment(.leading)
        .background {
            if previewSelected == true {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(AdminSurface.primarySoft)
                    .overlay(alignment: .leading) {
                        Capsule().fill(AdminSurface.primary).frame(width: 3).padding(.vertical, 12)
                    }
                    .padding(.horizontal, -9)
                    .allowsHitTesting(false)
            }
        }
        .sheet(item: $receiptShare, onDismiss: {
            if shareFailed {
                shareFailed = false
                feedbackMessage = Language.get("POS_History_ShareFailed", alter: "تعذرت مشاركة الإيصال. حاول مرة أخرى.")
            }
        }) { share in
            POSHistoryReceiptShareSheet(share: share) {
                shareFailed = true
            }
        }
        .onChange(of: feedbackMessage) { message in
            guard let message = message, !message.isEmpty else { return }
            PPAlertHelper.showError(
                in: nil,
                title: Language.get("POS_History_ContactFailed", alter: "تعذر إكمال الإجراء"),
                subtitle: message
            ) {
                feedbackMessage = nil
            }
        }
    }

    private var receiptContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
            layout {
                Text(customerIdentity)
                    .font(hasRecordedCustomer ? AdminType.headline : AdminType.subheadline)
                    .foregroundStyle(hasRecordedCustomer ? AdminSurface.primaryText : AdminSurface.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .environment(\.layoutDirection, customerIsPhone ? .leftToRight : (Language.isRTL() ? .rightToLeft : .leftToRight))
                    .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    POSJournalAmount(value: receipt.total, currency: receipt.currency, amountFont: AdminType.title3)
                        .foregroundStyle(receiptIsCancelled ? AdminSurface.secondaryText : AdminSurface.primaryText)
                    if receipt.refundedAmount > 0 {
                        Text(String(
                            format: Language.get("POS_Journal_RefundAmountFormat", alter: "%@ مسترد"),
                            "\u{2066}" + POSReceiptFormat.currency(receipt.refundedAmount, code: receipt.currency).normalizedEnglishDigits + "\u{2069}"
                        ))
                        .font(AdminType.captionBold)
                        .foregroundStyle(AdminSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 12) {
                    statusText
                    paymentText
                    timestamp
                }
                .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 4) {
                    statusText
                    paymentText
                    timestamp
                }
            }
            if !receipt.items.isEmpty {
                Text(itemsPreviewText)
                    .font(AdminType.subheadline)
                    .foregroundStyle(AdminSurface.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    itemsCount
                    if let cashier = receipt.cashierName, !cashier.isEmpty { cashierText(cashier) }
                    reviewAffordance
                }
                .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 4) {
                    itemsCount
                    if let cashier = receipt.cashierName, !cashier.isEmpty { cashierText(cashier) }
                    reviewAffordance
                }
            }
        }
    }

    private var reviewAffordance: some View {
        HStack(spacing: 6) {
            Text(Language.get("POS_Journal_OpenReceipt", alter: "مراجعة الإيصال"))
                .font(AdminType.captionBold)
            Image(systemName: Language.isRTL() ? "arrow.left" : "arrow.right")
                .font(.system(size: 11, weight: .medium))
                .accessibilityHidden(true)
        }
        .foregroundStyle(AdminSurface.primary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var hasRecordedCustomer: Bool {
        !receipt.customerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        !receipt.customerPhone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var customerIsPhone: Bool {
        receipt.customerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !receipt.customerPhone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var customerIdentity: String {
        let name = receipt.customerName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        let phone = receipt.customerPhone.trimmingCharacters(in: .whitespacesAndNewlines)
        return phone.isEmpty
            ? Language.get("POS_Journal_CustomerUnrecorded", alter: "لم يُسجّل العميل")
            : phone.normalizedEnglishDigits
    }

    private var itemsCount: some View {
        Text(receipt.items.count == 1
            ? Language.get("POS_Card_Item_Single", alter: "عنصر واحد")
            : String(format: Language.get("POS_Card_Items_Count", alter: "%@ أصناف"), receipt.items.count.englishDigits))
            .font(AdminType.caption)
            .foregroundStyle(AdminSurface.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func cashierText(_ cashier: String) -> some View {
        Text(String(format: Language.get("POS_Card_Cashier", alter: "الكاشير: %@"), cashier))
            .font(AdminType.caption)
            .foregroundStyle(AdminSurface.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var timestamp: some View {
        Group {
            if let date = receipt.createdAt {
                Text(date.formatted(Date.FormatStyle(date: .omitted, time: .shortened)
                    .locale(Locale(identifier: Language.isRTL() ? "ar_QA" : "en_US"))))
                    .environment(\.layoutDirection, .leftToRight)
            } else {
                Text(Language.get("POS_Journal_Undated", alter: "التاريخ غير متوفر"))
            }
        }
        .font(AdminType.caption)
        .foregroundStyle(AdminSurface.secondaryText)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var copyIdentity: some View {
        Button {
            onCopyID(receipt.receiptID)
        } label: {
            HStack(alignment: .center, spacing: 8) {
                Text(verbatim: POSReceiptFormat.receiptID(receipt.receiptID))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(AdminSurface.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .environment(\.layoutDirection, .leftToRight)
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 13, weight: .medium))
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(POSJournalButtonStyle())
        .accessibilityLabel(Language.get("POS_Journal_CopyID", alter: "نسخ رقم الإيصال"))
        .accessibilityValue(receipt.receiptID)
        .accessibilityHint(Language.get("POS_Journal_CopyHint", alter: "ينسخ رقم الإيصال كاملًا."))
    }

    private var contactActions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                printAction
                whatsAppAction
                callAction
            }
            .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 4) {
                printAction
                whatsAppAction
                callAction
            }
        }
    }

    private var printAction: some View {
        Button(action: onPrint) {
            Label(Language.get("POS_Journal_Print", alter: "طباعة"), systemImage: "printer")
                .font(AdminType.captionBold)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(POSReceiptActionStyle())
        .accessibilityLabel(Language.get("POS_Action_PrintReceipt", alter: "عرض الإيصال وطباعته"))
    }

    private var whatsAppAction: some View {
        Button(action: shareReceipt) {
            HStack(spacing: 7) {
                if isPreparingReceipt {
                    ProgressView().tint(AdminSurface.primary)
                } else {
                    Image("whatsapp")
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 17, height: 17)
                        .accessibilityHidden(true)
                }
                Text(Language.get("WhatsApp", alter: "واتساب"))
                    .font(AdminType.captionBold)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(POSReceiptActionStyle(surface: POSReceiptWhatsAppSender.brandColor.opacity(0.12)))
        .disabled(isPreparingReceipt || receiptShare != nil)
        .accessibilityLabel(Language.get("POS_Action_WhatsAppReceipt", alter: "إرسال الإيصال عبر واتساب"))
        .accessibilityHint(Language.get("POS_History_WhatsAppShareHint", alter: "فتح واتساب مع تجهيز الرسالة ونسخ صورة الفاتورة للصقها وإرسالها."))
    }

    private var callAction: some View {
        Button(action: callCustomer) {
            Label(
                customerCallURL == nil
                    ? Language.get("POS_History_CallNoPhone", alter: "اتصال · لا يوجد رقم")
                    : Language.get("Call", alter: "اتصال"),
                systemImage: "phone"
            )
            .font(AdminType.captionBold)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(POSReceiptActionStyle())
        .disabled(customerCallURL == nil)
        .accessibilityLabel(Language.get("POS_Customer_Call", alter: "اتصال هاتفي"))
        .accessibilityValue(customerCallURL == nil
            ? Language.get("POS_History_NoCustomerPhone", alter: "لا يوجد رقم هاتف صالح لهذه المعاملة")
            : receipt.customerPhone)
    }

    private var customerCallURL: URL? {
        let rawPhone = receipt.customerPhone.trimmingCharacters(in: .whitespacesAndNewlines)
        // Reject dial commands/extensions; normalize Arabic and Persian decimal digits.
        let digits = "0123456789٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹"
        guard rawPhone.allSatisfy({ digits.contains($0) || "+()- .".contains($0) }) else { return nil }
        var number = rawPhone.compactMap { character -> String? in
            guard digits.contains(character), let digit = character.wholeNumberValue else { return nil }
            return String(digit)
        }.joined()
        guard rawPhone.filter({ $0 == "+" }).count <= 1,
              !rawPhone.contains("+") || rawPhone.hasPrefix("+") else { return nil }
        let hasInternationalPrefix = rawPhone.hasPrefix("+") || number.hasPrefix("00")
        if number.hasPrefix("00") { number.removeFirst(2) }
        if !hasInternationalPrefix && number.count == 8 { number = "974" + number }
        guard (8...15).contains(number.count), number.first != "0" else { return nil }
        return URL(string: "tel:+\(number)")
    }

    private func callCustomer() {
        guard let url = customerCallURL else { return }
        UIApplication.shared.open(url, options: [:]) { opened in
            if !opened {
                Task { @MainActor in
                    feedbackMessage = Language.get("POS_History_CallFailed", alter: "تعذر بدء المكالمة من هذا الجهاز.")
                }
            }
        }
    }

    private func shareReceipt() {
        guard !isPreparingReceipt else { return }
        shareFailed = false
        isPreparingReceipt = true
        Task { @MainActor in
            await Task.yield()
            defer { isPreparingReceipt = false }
            let completed = POSCompletedReceipt(receipt: receipt)
            let success = POSReceiptWhatsAppSender.sendReceipt(for: completed) { errorMsg in
                feedbackMessage = errorMsg
            }
            if !success {
                // If direct WhatsApp launch failed, fallback to native share sheet
                do {
                    receiptShare = try POSHistoryReceiptShare(receipt: completed)
                } catch {
                    if feedbackMessage == nil {
                        feedbackMessage = Language.get("POS_History_WhatsAppUnavailable", alter: "ثبّت واتساب على هذا الجهاز لمشاركة الإيصال.")
                    }
                }
            }
        }
    }

    private var receiptIsCancelled: Bool {
        let st = receipt.status.lowercased()
        return st == "cancelled" || st == "voided"
    }

    private var itemsPreviewText: String {
        let names = receipt.items.prefix(2).map { "\($0.name) × \(POSReceiptFormat.quantity($0.quantityValue))" }
        let joined = names.joined(separator: " • ")
        if receipt.items.count > 2 {
            let extra = (receipt.items.count - 2).englishDigits
            return "\(joined) +\(extra)"
        }
        return joined
    }

    private var statusText: some View { Self.statusLabel(for: receipt) }

    static func statusLabel(for receipt: PPPOSReceipt) -> some View {
        let status = receipt.status.lowercased()
        let text: String
        let symbol: String
        let color: Color
        if status == "cancelled" || status == "voided" {
            text = Language.get("POS_Status_Cancelled", alter: "ملغي")
            symbol = "xmark.circle"
            color = AdminSurface.danger
        } else if status == "refunded" {
            text = Language.get("POS_Status_Refunded", alter: "مسترد")
            symbol = "arrow.uturn.backward.circle"
            color = AdminSurface.secondaryText
        } else if status == "partially_refunded" || receipt.refundedAmount > 0 {
            text = Language.get("POS_Status_PartiallyRefunded", alter: "مسترد جزئيًا")
            symbol = "arrow.uturn.backward.circle"
            color = AdminSurface.secondaryText
        } else if status == "completed" || status.isEmpty {
            text = Language.get("POS_Status_Completed", alter: "مكتمل")
            symbol = "checkmark.circle"
            color = AdminSurface.secondaryText
        } else {
            text = Language.get("POS_Journal_UnknownStatus", alter: "الحالة غير متوفرة")
            symbol = "questionmark.circle"
            color = AdminSurface.secondaryText
        }
        return Label(text, systemImage: symbol)
            .font(AdminType.captionBold)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var paymentText: some View {
        Label(
            POSReceiptFormat.paymentMethod(receipt.paymentMethod),
            systemImage: receipt.paymentMethod.lowercased().contains("cash") ? "banknote" : "creditcard"
        )
        .font(AdminType.caption)
        .foregroundStyle(AdminSurface.secondaryText)
        .fixedSize(horizontal: false, vertical: true)
    }

}

// MARK: - Transaction Dossier Sheet (Full-Screen Dual-Architecture Native Console)

private enum DossierFont {
    static func bold(_ size: CGFloat, relativeTo textStyle: Font.TextStyle = .body) -> Font {
        Font.custom("Beiruti-Bold", size: size, relativeTo: textStyle)
    }
    static func medium(_ size: CGFloat, relativeTo textStyle: Font.TextStyle = .body) -> Font {
        Font.custom("Beiruti-Medium", size: size, relativeTo: textStyle)
    }
    static func regular(_ size: CGFloat, relativeTo textStyle: Font.TextStyle = .body) -> Font {
        Font.custom("Beiruti-Regular", size: size, relativeTo: textStyle)
    }
}

@MainActor
private enum DossierHaptics {
    static func light() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
    static func medium() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
    static func warning() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }
}

enum DossierStatusKind {
    case completed
    case fullyRefunded
    case partiallyRefunded
    case cancelled

    var localizedTitle: String {
        switch self {
        case .completed:
            return Language.get("POS_Dossier_Status_Completed", alter: "مكتملة ومحصّلة")
        case .fullyRefunded:
            return Language.get("POS_Status_Refunded", alter: "مستردة بالكامل")
        case .partiallyRefunded:
            return Language.get("POS_Status_PartiallyRefunded", alter: "مستردة جزئياً")
        case .cancelled:
            return Language.get("POS_Status_Cancelled", alter: "معاملة ملغاة ومبطلة")
        }
    }

    var iconName: String {
        switch self {
        case .completed: return "checkmark.seal.fill"
        case .fullyRefunded: return "arrow.uturn.backward.circle.fill"
        case .partiallyRefunded: return "clock.arrow.circlepath"
        case .cancelled: return "xmark.octagon.fill"
        }
    }

    var tintColor: Color {
        switch self {
        case .completed: return Color(uiColor: .systemGreen)
        case .fullyRefunded: return Color(uiColor: .systemPurple)
        case .partiallyRefunded: return Color(uiColor: .systemOrange)
        case .cancelled: return Color(uiColor: .systemRed)
        }
    }
}

private struct DossierPaymentBadge: View {
    let paymentMethod: String

    private var info: (icon: String, title: String, color: Color) {
        let pm = paymentMethod.lowercased()
        if pm.contains("cash") {
            return ("banknote.fill", Language.get("POS_Payment_Cash", alter: "نقداً"), Color(uiColor: .systemGreen))
        } else if pm.contains("card") || pm.contains("qib") || pm.contains("visa") || pm.contains("mastercard") {
            return ("creditcard.fill", Language.get("POS_Payment_Card", alter: "بطاقة بنكية"), Color(uiColor: .systemBlue))
        } else if pm.contains("tabby") || pm.contains("tamara") {
            return ("sparkles", Language.get("POS_Payment_Installment", alter: "تقسيط"), Color(uiColor: .systemPurple))
        } else {
            return ("wallet.pass.fill", paymentMethod.isEmpty ? Language.get("POS_Payment_Other", alter: "أخرى") : paymentMethod, Color(uiColor: .systemOrange))
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: info.icon)
                .font(.system(size: 11, weight: .bold))
            Text(info.title)
                .font(DossierFont.medium(12, relativeTo: .caption))
        }
        .foregroundColor(info.color)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(info.color.opacity(0.12), in: Capsule())
    }
}

private struct DossierItemRow: View {
    let item: PPPOSCartItem
    let isLast: Bool
    let currency: String

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                // Item details
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name.isEmpty ? Language.get("POS_Receipt_UnnamedItem", alter: "عنصر") : item.name)
                        .font(DossierFont.bold(15, relativeTo: .body))
                        .foregroundColor(AdminSurface.primaryText)
                        .fixedSize(horizontal: false, vertical: true)

                    let isLive = item.isLivePet || (item.inventoryMode?.uppercased() == "INDIVIDUAL_TRACKED") || !item.unitRingTags.isEmpty || !item.unitIDs.isEmpty
                    if isLive {
                        HStack(spacing: 4) {
                            Image(systemName: "pawprint.fill")
                                .font(.system(size: 8, weight: .bold))
                            Text(Language.get("LiveAnimal", alter: "حيوان حي"))
                                .font(DossierFont.bold(11, relativeTo: .caption2))
                                .foregroundColor(AdminSurface.primary)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(AdminSurface.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    } else if let variant = item.variantOptionName?.trimmingCharacters(in: .whitespacesAndNewlines), !variant.isEmpty, !variant.lowercased().contains("catalog_"), !variant.lowercased().hasPrefix("catalog") {
                        if let smart = POSReceiptFormat.smartVariantOptionDisplay(variant) {
                            HStack(spacing: 4) {
                                Text(smart)
                                    .font(DossierFont.bold(11, relativeTo: .caption2))
                                    .foregroundColor(AdminSurface.primary)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(AdminSurface.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        }
                    }

                    HStack(spacing: 6) {
                        Text(verbatim: "\(POSReceiptFormat.quantity(item.quantityValue)) × \(POSReceiptFormat.currency(item.price, code: currency))")
                            .font(DossierFont.medium(12, relativeTo: .caption))
                            .foregroundColor(AdminSurface.secondaryText)

                        if item.refundedQuantityValue > 0 {
                            let remainingQuantity = POSReceiptFormat.quantizedQuantity(item.quantityValue - item.refundedQuantityValue)
                            let lineFullyRefunded = remainingQuantity == 0
                            let progressColor = lineFullyRefunded ? Color(uiColor: .systemGreen) : Color(uiColor: .systemOrange)
                            let progressText = lineFullyRefunded
                                ? String(
                                    format: Language.get("Proforma_ReceiptFullyRefundedQuantity", alter: nil),
                                    POSReceiptFormat.quantity(item.refundedQuantityValue)
                                )
                                : String(
                                    format: Language.get("Proforma_ReceiptRefundProgress", alter: nil),
                                    POSReceiptFormat.quantity(item.refundedQuantityValue),
                                    POSReceiptFormat.quantity(remainingQuantity)
                                )
                            Text(verbatim: progressText)
                                .font(DossierFont.bold(10, relativeTo: .caption2))
                                .foregroundColor(progressColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(progressColor.opacity(0.12), in: Capsule())
                        }
                    }

                    // Tracked Live Pet Ring Tag Chips
                    if !item.unitRingTags.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "pawprint.fill")
                                .font(.system(size: 10))
                                .foregroundColor(Color(uiColor: .ppPrimary))

                            ForEach(item.unitRingTags, id: \.self) { tag in
                                Text(verbatim: "#\(tag)")
                                    .font(DossierFont.bold(11, relativeTo: .caption2))
                                    .foregroundColor(Color(uiColor: .ppPrimary))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color(uiColor: .ppPrimary).opacity(0.1), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                        }
                        .padding(.top, 2)
                    }
                }

                Spacer()

                // Line Total
                let lineTotal = item.lineTotal > 0 ? item.lineTotal : (item.price * item.quantityValue)
                Text(verbatim: POSReceiptFormat.currency(lineTotal, code: currency))
                    .font(DossierFont.bold(15, relativeTo: .subheadline))
                    .foregroundColor(AdminSurface.primaryText)
                    .monospacedDigit()
            }

            if !isLast {
                Divider().background(AdminSurface.hairline)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct DossierCustomerCard: View {
    let customerName: String
    let customerPhone: String
    let isPreparingWhatsApp: Bool
    let onCall: () -> Void
    let onWhatsApp: () -> Void

    private var isWalkIn: Bool {
        customerName.isEmpty && customerPhone.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Language.get("POS_Dossier_Customer_Section", alter: "بيانات العميل"))
                .font(DossierFont.bold(13, relativeTo: .caption))
                .foregroundColor(AdminSurface.secondaryText)

            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(isWalkIn ? Color(uiColor: .ppBackgroundSecondary) : Color(uiColor: .ppPrimary).opacity(0.12))
                        .frame(width: 44, height: 44)

                    Image(systemName: isWalkIn ? "person.fill" : "person.crop.circle.fill")
                        .font(.system(size: 22))
                        .foregroundColor(isWalkIn ? AdminSurface.secondaryText : Color(uiColor: .ppPrimary))
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(isWalkIn ? Language.get("POS_Dossier_WalkInCustomer", alter: "عميل نقدي مباشر") : customerName)
                        .font(DossierFont.bold(15, relativeTo: .body))
                        .foregroundColor(AdminSurface.primaryText)

                    if !customerPhone.isEmpty {
                        Text(verbatim: customerPhone)
                            .font(DossierFont.medium(13, relativeTo: .caption))
                            .foregroundColor(AdminSurface.secondaryText)
                    } else if isWalkIn {
                        Text(Language.get("POS_Payment_Cash", alter: "نقداً"))
                            .font(DossierFont.regular(12, relativeTo: .caption2))
                            .foregroundColor(AdminSurface.secondaryText)
                    }
                }

                Spacer()

                if !customerPhone.isEmpty {
                    HStack(spacing: 8) {
                        Button(action: onCall) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color(uiColor: .systemBlue))
                                    .frame(width: 44, height: 44)
                                Image(systemName: "phone.fill")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(.white)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Language.get("POS_Customer_Call", alter: "اتصال هاتفي"))

                        Button(action: onWhatsApp) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(POSReceiptWhatsAppSender.brandColor)
                                    .frame(width: 44, height: 44)

                                if isPreparingWhatsApp {
                                    ProgressView().tint(.white)
                                        .scaleEffect(0.7)
                                } else {
                                    Image("whatsapp")
                                        .renderingMode(.template)
                                        .resizable()
                                        .scaledToFit()
                                        .frame(width: 18, height: 18)
                                        .foregroundColor(.white)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(isPreparingWhatsApp)
                        .accessibilityLabel(Language.get("POS_Action_WhatsAppReceipt", alter: "إرسال الإيصال عبر واتساب"))
                        .accessibilityHint(Language.get("POS_History_WhatsAppShareHint", alter: "فتح واتساب مع تجهيز الرسالة ونسخ صورة الفاتورة للصقها فوراً وإرسالها."))
                    }
                }
            }
        }
        .padding(14)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.8), lineWidth: 0.8)
        )
    }
}

private struct DossierFinancialCard: View {
    let receipt: PPPOSReceipt
    let effectiveRefundedAmount: Double

    static func refundedAmount(for receipt: PPPOSReceipt) -> Double {
        if receipt.refundedAmount > 0 { return receipt.refundedAmount }
        let sum = receipt.items.reduce(0.0) { $0 + ($1.refundedQuantityValue * $1.price) }
        return sum
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(Language.get("POS_Dossier_Financial_Section", alter: "التفاصيل المالية"))
                    .font(DossierFont.bold(13, relativeTo: .caption))
                    .foregroundColor(AdminSurface.secondaryText)

                Spacer()

                DossierPaymentBadge(paymentMethod: receipt.paymentMethod)
            }

                // Grand Total Banner
                VStack(alignment: .leading, spacing: 4) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Language.get("POS_GrandTotal", alter: "الإجمالي النهائي"))
                            .font(DossierFont.bold(15, relativeTo: .headline))
                            .foregroundColor(AdminSurface.primaryText)
                    }

                    Text(verbatim: POSReceiptFormat.currency(receipt.total, code: receipt.currency))
                        .font(DossierFont.bold(30, relativeTo: .largeTitle))
                        .foregroundColor(AdminSurface.primaryText)
                        .monospacedDigit()
                }
                .padding(.top, 2)
            Divider().background(AdminSurface.hairline)

            VStack(spacing: 9) {
                // Subtotal
                dossierRow(
                    label: Language.get("POS_Subtotal", alter: "المجموع الفرعي"),
                    value: POSReceiptFormat.currency(receipt.subtotal > 0 ? receipt.subtotal : max(0, receipt.total + receipt.discount - receipt.tax - receipt.deliveryFee), code: receipt.currency)
                )

                // Discount
                if receipt.discount > 0 {
                    dossierRow(
                        label: Language.get("POS_Discount", alter: "الخصم"),
                        value: "−" + POSReceiptFormat.currency(receipt.discount, code: receipt.currency),
                        valueColor: Color(uiColor: .systemGreen)
                    )
                }

                // Delivery Fee
                if receipt.deliveryFee > 0 {
                    dossierRow(
                        label: Language.get("POS_DeliveryFee", alter: "رسوم التوصيل"),
                        value: "+" + POSReceiptFormat.currency(receipt.deliveryFee, code: receipt.currency)
                    )
                }
                if receipt.tax > 0 {
                    dossierRow(
                        label: Language.get("Proforma_ReceiptTax", alter: nil),
                        value: POSReceiptFormat.currency(receipt.tax, code: receipt.currency)
                    )
                }

                // Cash details
                if receipt.paymentMethod.lowercased().contains("cash") {
                    if receipt.cashReceived > 0 {
                        dossierRow(
                            label: Language.get("POS_CashReceived", alter: "المبلغ المستلم نقداً"),
                            value: POSReceiptFormat.currency(receipt.cashReceived, code: receipt.currency)
                        )
                    }
                    if receipt.changeDue > 0 {
                        HStack {
                            Text(Language.get("POS_ChangeDue", alter: "المتبقي للعميل"))
                                .font(DossierFont.medium(14, relativeTo: .body))
                                .foregroundColor(AdminSurface.secondaryText)
                            Spacer()
                            HStack(spacing: 4) {
                                Text(verbatim: POSReceiptFormat.currency(receipt.changeDue, code: receipt.currency))
                                    .font(DossierFont.bold(14, relativeTo: .body))
                                    .foregroundColor(Color(uiColor: .systemBlue))
                                    .monospacedDigit()
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color(uiColor: .systemBlue).opacity(0.1), in: Capsule())
                        }
                    }
                }

                if effectiveRefundedAmount > 0 {
                    dossierRow(
                        label: Language.get("POS_Telemetry_Refunds", alter: "إجمالي المسترد"),
                        value: "−" + POSReceiptFormat.currency(effectiveRefundedAmount, code: receipt.currency),
                        valueColor: Color(uiColor: .systemOrange)
                    )
                    dossierRow(
                        label: Language.get("POS_Refund_NetRetained", alter: "صافي قيمة البيع المتبقية"),
                        value: POSReceiptFormat.currency(max(0, receipt.total - effectiveRefundedAmount), code: receipt.currency),
                        valueColor: Color(uiColor: .systemBlue)
                    )
                }


            }
        }
        .padding(14)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.8), lineWidth: 0.8)
        )
    }

    private func dossierRow(label: String, value: String, valueColor: Color = AdminSurface.primaryText) -> some View {
        HStack {
            Text(label)
                .font(DossierFont.medium(14, relativeTo: .body))
                .foregroundColor(AdminSurface.secondaryText)
            Spacer()
            Text(verbatim: value)
                .font(DossierFont.bold(14, relativeTo: .body))
                .foregroundColor(valueColor)
                .monospacedDigit()
        }
    }
}

private struct DossierAuditCard: View {
    let receipt: PPPOSReceipt
    let onCopyServerID: () -> Void

    private func formattedDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .medium
        formatter.locale = Locale(identifier: Language.isRTL() ? "ar_QA" : "en_US")
        return formatter.string(from: date)
    }

    var body: some View {
        VStack(spacing: 9) {
            // Timestamp
            HStack {
                Text(Language.get("POS_Dossier_Date", alter: "وقت المعاملة"))
                    .font(DossierFont.medium(12, relativeTo: .caption))
                    .foregroundColor(AdminSurface.secondaryText)
                Spacer()
                if let date = receipt.createdAt {
                    Text(formattedDate(date))
                        .font(DossierFont.bold(12, relativeTo: .caption))
                        .foregroundColor(AdminSurface.primaryText)
                }
            }

            // Cashier
            if let cashier = receipt.cashierName, !cashier.isEmpty {
                HStack {
                    Text(Language.get("POS_Dossier_Cashier", alter: "كاشير العملية"))
                        .font(DossierFont.medium(12, relativeTo: .caption))
                        .foregroundColor(AdminSurface.secondaryText)
                    Spacer()
                    HStack(spacing: 4) {
                        Image(systemName: "person.badge.key.fill")
                            .font(.system(size: 11))
                            .foregroundColor(Color(uiColor: .ppPrimary))
                        Text(cashier)
                            .font(DossierFont.bold(12, relativeTo: .caption))
                            .foregroundColor(AdminSurface.primaryText)
                    }
                }
            }

            // Server Transaction ID
            HStack {
                Text(Language.get("POS_Dossier_ServerID", alter: "معرّف المعاملة الخادمي"))
                    .font(DossierFont.medium(12, relativeTo: .caption))
                    .foregroundColor(AdminSurface.secondaryText)
                Spacer()
                Button(action: onCopyServerID) {
                    HStack(spacing: 5) {
                        Text(verbatim: String(receipt.receiptID.prefix(16)) + "...")
                            .font(DossierFont.bold(11, relativeTo: .caption2))
                            .foregroundColor(Color(uiColor: .ppPrimary))
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(AdminSurface.secondaryText)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color(uiColor: .ppPrimary).opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Language.get("POS_Dossier_CopyServerID", alter: "نسخ المعرّف الخادمي"))
            }
        }
        .padding(14)
        .background(Color(uiColor: .ppBackgroundSecondary).opacity(0.5), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct DossierStatusBanner: View {
    let statusKind: DossierStatusKind
    let receipt: PPPOSReceipt
    let effectiveRefundedAmount: Double

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: statusKind.iconName)
                .font(.system(size: 22))
                .foregroundColor(statusKind.tintColor)

            VStack(alignment: .leading, spacing: 4) {
                Text(statusKind.localizedTitle)
                    .font(DossierFont.bold(15, relativeTo: .headline))
                    .foregroundColor(statusKind.tintColor)

                if statusKind == .cancelled {
                    if let reason = receipt.cancellationReason, !reason.isEmpty {
                        Text(verbatim: reason)
                            .font(DossierFont.regular(13, relativeTo: .caption))
                            .foregroundColor(AdminSurface.primaryText)
                    }
                    if let by = receipt.cancelledBy, !by.isEmpty {
                        Text(verbatim: "\(Language.get("CancelledBy", alter: "بواسطة")): \(by)")
                            .font(DossierFont.medium(11, relativeTo: .caption2))
                            .foregroundColor(AdminSurface.secondaryText)
                    }
                } else if statusKind == .fullyRefunded || statusKind == .partiallyRefunded {
                    Text(verbatim: "\(Language.get("POS_Telemetry_Refunds", alter: "المبلغ المسترد")): \(POSReceiptFormat.currency(effectiveRefundedAmount, code: receipt.currency))")
                        .font(DossierFont.bold(13, relativeTo: .caption))
                        .foregroundColor(AdminSurface.primaryText)

                    if let reason = receipt.refundReason, !reason.isEmpty {
                        Text(verbatim: "\(Language.get("Reason", alter: "السبب")): \(reason)")
                            .font(DossierFont.regular(11, relativeTo: .caption2))
                            .foregroundColor(AdminSurface.secondaryText)
                    }
                }
            }
            Spacer()
        }
        .padding(14)
        .background(statusKind.tintColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(statusKind.tintColor.opacity(0.3), lineWidth: 1)
        )
    }
}

private struct DossierLivePetCasesSection: View {
    let returnCases: [LivePetReturnCase]
    let isLoading: Bool
    let onOpenCase: (LivePetReturnCase) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(Language.get("LivePet_ReturnDossier_SectionTitle", alter: "ملف استرجاع الحيوانات الأليفة"))
                    .font(DossierFont.bold(13, relativeTo: .caption))
                    .foregroundColor(AdminSurface.secondaryText)

                Spacer()

                if isLoading {
                    ProgressView()
                        .scaleEffect(0.7)
                }
            }

            ForEach(returnCases) { rCase in
                VStack(spacing: 12) {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "pawprint.circle.fill")
                            .font(.system(size: 26))
                            .foregroundColor(Color(uiColor: .ppPrimary))

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(verbatim: rCase.caseNumber)
                                    .font(DossierFont.bold(13, relativeTo: .subheadline))
                                    .foregroundColor(AdminSurface.primaryText)

                                Spacer()

                                Text(rCase.status.localizedTitle)
                                    .font(DossierFont.bold(11, relativeTo: .caption2))
                                    .foregroundColor(rCase.status.badgeColor)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(rCase.status.badgeColor.opacity(0.12), in: Capsule())
                            }

                            if !rCase.units.isEmpty {
                                let unitNames = rCase.units.map { $0.ringTag.isEmpty ? $0.unitId : $0.ringTag }.joined(separator: " • ")
                                Text(verbatim: "\(Language.get("LivePet_Units", alter: "الحيوانات")): \(unitNames)")
                                    .font(DossierFont.medium(12, relativeTo: .caption))
                                    .foregroundColor(AdminSurface.secondaryText)
                            }

                            if !rCase.reasonNotes.isEmpty {
                                Text(verbatim: "\(Language.get("Reason", alter: "السبب")): \(rCase.reasonNotes)")
                                    .font(DossierFont.regular(11, relativeTo: .caption2))
                                    .foregroundColor(AdminSurface.secondaryText)
                                    .lineLimit(2)
                            }
                        }
                    }

                    Divider().background(AdminSurface.hairline)

                    Button {
                        onOpenCase(rCase)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "folder.badge.gearshape.fill")
                                .font(.system(size: 13, weight: .bold))
                            Text(Language.get("LivePet_OpenDossierButton", alter: "فتح ملف الاسترجاع والمتابعة"))
                                .font(DossierFont.bold(13, relativeTo: .caption))
                            Spacer()
                            Image(systemName: Language.isRTL() ? "chevron.left" : "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundColor(Color(uiColor: .ppPrimary))
                        .padding(.vertical, 9)
                        .padding(.horizontal, 12)
                        .background(Color(uiColor: .ppPrimary).opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .padding(14)
                .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color(uiColor: .ppPrimary).opacity(0.3), lineWidth: 1)
                )
            }
        }
    }
}

// MARK: - iPhone Cockpit Architecture

struct POSTransactionDossier_iPhone: View {
    let receipt: PPPOSReceipt
    let statusKind: DossierStatusKind
    let isRefunded: Bool
    let isFullyRefunded: Bool
    let isCancelled: Bool
    let effectiveRefundedAmount: Double
    let returnCases: [LivePetReturnCase]
    let isLoadingReturnCases: Bool
    let isPreparingWhatsApp: Bool
    let onPrint: () -> Void
    let onRefund: () -> Void
    let onCancel: () -> Void
    let onSendWhatsApp: () -> Void
    let onCallCustomer: () -> Void
    let onCopyServerID: () -> Void
    let onOpenReturnCase: (LivePetReturnCase) -> Void
    let onDismiss: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    private var routesToLivePetReturn: Bool {
        receipt.hasIndividuallyTrackedLivePets && !receipt.hasGenericMerchandise
    }

    private var refundDisabled: Bool {
        isCancelled || (isFullyRefunded && !routesToLivePetReturn)
    }

    private var refundActionTitle: String {
        if routesToLivePetReturn {
            return isRefunded && !isFullyRefunded
                ? Language.get("LivePet_Action_ReturnAnother", alter: "استرجاع حيوان آخر")
                : Language.get("LivePet_Action_Return", alter: "استرجاع الحيوان")
        }
        return isRefunded && !isFullyRefunded
            ? Language.get("POS_Action_AdditionalRefund", alter: "استرداد عنصر آخر")
            : Language.get("POS_Action_Refund", alter: "استرداد")
    }

    private var dossierSubtitle: String {
        let id = POSReceiptFormat.receiptID(receipt.receiptID)
        if let branch = receipt.branchName ?? BranchContextStore.shared.activeBranch?.localizedName() {
            return "\(id) • \(branch)"
        }
        return id
    }

    var body: some View {
        ZStack {
            AdminSurface.background.ignoresSafeArea()

            VStack(spacing: 0) {
                // Sovereign Navigation Bar (Inventory Pattern)
                AdminSovereignNavigationBar(
                    title: Language.get("POS_Dossier_Title", alter: "ملف المعاملة المالية"),
                    subtitle: dossierSubtitle,
                    statusDotColor: statusKind.tintColor,
                    isModal: false,
                    customTopSpacing: 0,
                    showsTopFade: false,
                    onBack: onDismiss
                )

                // Scrollable Content
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: AdminSpacing.md) {
                        HStack(spacing: 8) {
                            Image(systemName: statusKind.iconName)
                                .accessibilityHidden(true)
                            Text(statusKind.localizedTitle)
                                .font(DossierFont.bold(14, relativeTo: .subheadline))
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .foregroundColor(AdminSurface.primaryText)
                        .padding(12)
                        .background(statusKind.tintColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityElement(children: .combine)

                        // Cancellation / Refund Banner
                        if statusKind != .completed {
                            DossierStatusBanner(
                                statusKind: statusKind,
                                receipt: receipt,
                                effectiveRefundedAmount: effectiveRefundedAmount
                            )
                        }

                        // Live Pet Return Cases
                        if !returnCases.isEmpty || isLoadingReturnCases {
                            DossierLivePetCasesSection(
                                returnCases: returnCases,
                                isLoading: isLoadingReturnCases,
                                onOpenCase: onOpenReturnCase
                            )
                        }

                        // Financial Ledger Card
                        DossierFinancialCard(
                            receipt: receipt,
                            effectiveRefundedAmount: effectiveRefundedAmount
                        )

                        // Customer Conduit Card
                        DossierCustomerCard(
                            customerName: receipt.customerName,
                            customerPhone: receipt.customerPhone,
                            isPreparingWhatsApp: isPreparingWhatsApp,
                            onCall: onCallCustomer,
                            onWhatsApp: onSendWhatsApp
                        )

                        // Itemized Products Manifest
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text(Language.get("POS_Dossier_Items_Section", alter: "العناصر المشتراة"))
                                    .font(DossierFont.bold(19, relativeTo: .headline))
                                    .foregroundColor(AdminSurface.primaryText)
                                    .accessibilityAddTraits(.isHeader)

                                Spacer(minLength: 8)

                                Text(String(format: Language.get("POS_Dossier_ItemsCount", alter: "%d عنصر"), receipt.items.count))
                                    .font(DossierFont.medium(12, relativeTo: .caption2))
                                    .foregroundColor(AdminSurface.secondaryText)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .background(Color(uiColor: .ppBackgroundSecondary), in: Capsule())
                            }

                            VStack(spacing: 0) {
                                ForEach(0..<receipt.items.count, id: \.self) { idx in
                                    DossierItemRow(
                                        item: receipt.items[idx],
                                        isLast: idx == receipt.items.count - 1,
                                        currency: receipt.currency
                                    )
                                }
                            }
                            .padding(14)
                            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.8), lineWidth: 0.8)
                            )
                        }

                        // Server Audit & Governance Card
                        DossierAuditCard(
                            receipt: receipt,
                            onCopyServerID: onCopyServerID
                        )


                    }
                    .padding(AdminSpacing.screenMargin)
                }

                // Bottom Elevated Action Dock
                VStack(spacing: 10) {
                    Divider().background(AdminSurface.hairline)

                    let dockLayout = typeSize >= .xxxLarge
                        ? AnyLayout(VStackLayout(spacing: 8))
                        : AnyLayout(HStackLayout(spacing: 8))
                    dockLayout {
                        // Print Button (Icon Only)
                        Button(action: onPrint) {
                            Image(systemName: "printer.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(AdminSurface.primaryText)
                                .frame(width: 48, height: 48)
                                .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(Color(uiColor: .ppSurfaceBorder), lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isRefunded ? Language.get("POS_Action_PrintRefundReceipt", alter: "طباعة إيصال الاسترداد") : Language.get("POS_Action_PrintReceipt", alter: "طباعة الإيصال"))

                        // Refund / Return Button
                        Button(action: onRefund) {
                            HStack(spacing: 6) {
                                Image(systemName: routesToLivePetReturn ? "pawprint.fill" : "arrow.uturn.backward.circle.fill")
                                    .font(.system(size: 14, weight: .bold))
                                Text(refundActionTitle)
                                    .font(DossierFont.bold(13, relativeTo: .subheadline))
                            }
                            .foregroundColor(refundDisabled ? AdminSurface.secondaryText : .white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(refundDisabled ? AdminSurface.control : AdminSurface.primary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(refundDisabled)

                        // Void / Cancel Button
                        Button(action: onCancel) {
                            HStack(spacing: 6) {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 14, weight: .bold))
                                Text(Language.get("POS_Action_Cancel", alter: "إلغاء"))
                                    .font(DossierFont.bold(13, relativeTo: .subheadline))
                            }
                            .foregroundColor(isCancelled || isRefunded ? AdminSurface.secondaryText : Color(uiColor: .systemRed))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(isCancelled || isRefunded)
                    }
                    .padding(.horizontal, AdminSpacing.screenMargin)
                    .padding(.bottom, 12)
                }
                .background(AdminSurface.surface)
            }
        }
    }
}

// MARK: - iPad Dual-Wing Studio Console Architecture

struct POSTransactionDossier_iPad: View {
    let receipt: PPPOSReceipt
    let statusKind: DossierStatusKind
    let isRefunded: Bool
    let isFullyRefunded: Bool
    let isCancelled: Bool
    let effectiveRefundedAmount: Double
    let returnCases: [LivePetReturnCase]
    let isLoadingReturnCases: Bool
    let isPreparingWhatsApp: Bool
    let onPrint: () -> Void
    let onRefund: () -> Void
    let onCancel: () -> Void
    let onSendWhatsApp: () -> Void
    let onCallCustomer: () -> Void
    let onCopyServerID: () -> Void
    let onOpenReturnCase: (LivePetReturnCase) -> Void
    let onDismiss: () -> Void

    private var routesToLivePetReturn: Bool {
        receipt.hasIndividuallyTrackedLivePets && !receipt.hasGenericMerchandise
    }

    private var refundDisabled: Bool {
        isCancelled || (isFullyRefunded && !routesToLivePetReturn)
    }

    private var refundActionTitle: String {
        if routesToLivePetReturn {
            return isRefunded && !isFullyRefunded
                ? Language.get("LivePet_Action_ReturnAnother", alter: "استرجاع حيوان آخر")
                : Language.get("LivePet_Action_Return", alter: "استرجاع الحيوان")
        }
        return isRefunded && !isFullyRefunded
            ? Language.get("POS_Action_AdditionalRefund", alter: "استرداد عنصر آخر")
            : Language.get("POS_Action_Refund", alter: "استرداد")
    }

    private var dossierSubtitle: String {
        let id = POSReceiptFormat.receiptID(receipt.receiptID)
        if let branch = receipt.branchName ?? BranchContextStore.shared.activeBranch?.localizedName() {
            return "\(id) • \(branch)"
        }
        return id
    }

    var body: some View {
        ZStack {
            AdminSurface.background.ignoresSafeArea()

            // Atmospheric Ambient Glow
            VStack {
                LinearGradient(
                    colors: [statusKind.tintColor.opacity(0.14), Color.clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 260)
                .ignoresSafeArea()
                Spacer()
            }

            VStack(spacing: 0) {
                // Sovereign Navigation Bar (Inventory Pattern)
                AdminSovereignNavigationBar(
                    title: Language.get("POS_Dossier_Title", alter: "ملف المعاملة المالية"),
                    subtitle: dossierSubtitle,
                    statusDotColor: statusKind.tintColor,
                    isModal: false,
                    customTopSpacing: 0,
                    showsTopFade: false,
                    onBack: onDismiss
                ) {
                    HStack(spacing: 12) {
                        // Status Pill
                        HStack(spacing: 6) {
                            Image(systemName: statusKind.iconName)
                                .font(.system(size: 12, weight: .bold))
                            Text(statusKind.localizedTitle)
                                .font(DossierFont.bold(12, relativeTo: .caption))
                        }
                        .foregroundColor(statusKind.tintColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(statusKind.tintColor.opacity(0.12), in: Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(statusKind.tintColor.opacity(0.3), lineWidth: 1)
                        )

                        // Quick Print Button in Header with ⌘P
                        Button(action: onPrint) {
                            HStack(spacing: 8) {
                                Image(systemName: "printer.fill")
                                    .font(.system(size: 14, weight: .bold))
                                Text(Language.get("POS_Dossier_PrintShortcutHint", alter: "طباعة (⌘P)"))
                                    .font(DossierFont.bold(13, relativeTo: .subheadline))
                            }
                            .foregroundColor(AdminSurface.primaryText)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Color(uiColor: .ppSurfaceBorder), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .hoverEffect(.highlight)
                        .keyboardShortcut("p", modifiers: .command)
                    }
                }

                // Dual-Wing Main Stage
                GeometryReader { geo in
                    let leadingWidth = max(340, geo.size.width * 0.40)

                    HStack(alignment: .top, spacing: 20) {
                        // Leading Wing: Financials, Customer & Commands (40%)
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(spacing: 16) {
                                // Financial Ledger Card
                                DossierFinancialCard(
                                    receipt: receipt,
                                    effectiveRefundedAmount: effectiveRefundedAmount
                                )

                                // Customer Conduit Card
                                DossierCustomerCard(
                                    customerName: receipt.customerName,
                                    customerPhone: receipt.customerPhone,
                                    isPreparingWhatsApp: isPreparingWhatsApp,
                                    onCall: onCallCustomer,
                                    onWhatsApp: onSendWhatsApp
                                )

                                // Action Command Horizon
                                VStack(spacing: 10) {
                                    // Print Button
                                    Button(action: onPrint) {
                                        HStack(spacing: 8) {
                                            Image(systemName: "printer.fill")
                                                .font(.system(size: 15, weight: .bold))
                                            Text(isRefunded ? Language.get("POS_Action_PrintRefundReceipt", alter: "طباعة إيصال الاسترداد") : Language.get("POS_Action_PrintReceipt", alter: "طباعة الإيصال"))
                                                .font(DossierFont.bold(14, relativeTo: .body))
                                            Spacer()
                                            Text("⌘P")
                                                .font(DossierFont.medium(12, relativeTo: .caption))
                                                .foregroundColor(AdminSurface.secondaryText)
                                        }
                                        .foregroundColor(AdminSurface.primaryText)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 50)
                                        .padding(.horizontal, 16)
                                        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .strokeBorder(Color(uiColor: .ppSurfaceBorder), lineWidth: 1)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .hoverEffect(.lift)

                                    // Refund / Return Button
                                    Button(action: onRefund) {
                                        HStack(spacing: 8) {
                                            Image(systemName: routesToLivePetReturn ? "pawprint.fill" : "arrow.uturn.backward.circle.fill")
                                                .font(.system(size: 15, weight: .bold))
                                            Text(refundActionTitle)
                                                .font(DossierFont.bold(14, relativeTo: .body))
                                            Spacer()
                                            Text("⌘R")
                                                .font(DossierFont.medium(12, relativeTo: .caption))
                                                .foregroundColor(Color(uiColor: .systemOrange).opacity(0.8))
                                        }
                                        .foregroundColor(refundDisabled ? AdminSurface.secondaryText.opacity(0.5) : Color(uiColor: .systemOrange))
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 50)
                                        .padding(.horizontal, 16)
                                        .background(Color(uiColor: .systemOrange).opacity(refundDisabled ? 0.04 : 0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(refundDisabled)
                                    .hoverEffect(.lift)
                                    .keyboardShortcut("r", modifiers: .command)

                                    // Void / Cancel Button
                                    Button(action: onCancel) {
                                        HStack(spacing: 8) {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.system(size: 15, weight: .bold))
                                            Text(Language.get("POS_Action_Cancel", alter: "إلغاء المعاملة"))
                                                .font(DossierFont.bold(14, relativeTo: .body))
                                            Spacer()
                                        }
                                        .foregroundColor(isCancelled || isRefunded ? AdminSurface.secondaryText.opacity(0.5) : Color(uiColor: .systemRed))
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 50)
                                        .padding(.horizontal, 16)
                                        .background(Color(uiColor: .systemRed).opacity(isCancelled || isRefunded ? 0.04 : 0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(isCancelled || isRefunded)
                                    .hoverEffect(.lift)
                                }
                            }
                            .padding(.vertical, 16)
                        }
                        .frame(width: leadingWidth)

                        // Trailing Wing: Manifest & Governance (60%)
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(spacing: 16) {
                                // Status Banner (if not completed)
                                if statusKind != .completed {
                                    DossierStatusBanner(
                                        statusKind: statusKind,
                                        receipt: receipt,
                                        effectiveRefundedAmount: effectiveRefundedAmount
                                    )
                                }

                                // Live Pet Return Cases
                                if !returnCases.isEmpty || isLoadingReturnCases {
                                    DossierLivePetCasesSection(
                                        returnCases: returnCases,
                                        isLoading: isLoadingReturnCases,
                                        onOpenCase: onOpenReturnCase
                                    )
                                }

                                // Itemized Manifest Table
                                VStack(alignment: .leading, spacing: 12) {
                                    HStack {
                                        Text(Language.get("POS_Dossier_Items_Section", alter: "العناصر المشتراة"))
                                            .font(DossierFont.bold(14, relativeTo: .caption))
                                            .foregroundColor(AdminSurface.secondaryText)

                                        Spacer()

                                        Text(String(format: Language.get("POS_Dossier_ItemsCount", alter: "%d عنصر"), receipt.items.count))
                                            .font(DossierFont.bold(12, relativeTo: .caption2))
                                            .foregroundColor(Color(uiColor: .ppPrimary))
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 3)
                                            .background(Color(uiColor: .ppPrimary).opacity(0.1), in: Capsule())
                                    }

                                    VStack(spacing: 0) {
                                        ForEach(0..<receipt.items.count, id: \.self) { idx in
                                            DossierItemRow(
                                                item: receipt.items[idx],
                                                isLast: idx == receipt.items.count - 1,
                                        currency: receipt.currency
                                            )
                                        }
                                    }
                                    .padding(16)
                                    .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.8), lineWidth: 0.8)
                                    )
                                }

                                // Server Audit & Governance Card
                                DossierAuditCard(
                                    receipt: receipt,
                                    onCopyServerID: onCopyServerID
                                )
                            }
                            .padding(.vertical, 16)
                        }
                    }
                    .padding(.horizontal, 24)
                }
            }
        }
    }
}

// MARK: - Root Transaction Dossier Container (Sheet Controller)

struct POSTransactionDossierSheet: View {
    let receipt: PPPOSReceipt
    let onPrint: () -> Void
    let onRefund: () -> Void
    let onCancel: () -> Void
    let onCopied: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isPreparingWhatsApp = false
    @State private var receiptShare: POSHistoryReceiptShare?
    @State private var feedbackMessage: String?
    @State private var returnCases: [LivePetReturnCase] = []
    @State private var isLoadingReturnCases = false
    @State private var selectedReturnCaseForDetail: LivePetReturnCase?
    @State private var toastMessage: String? = nil

    private var isCancelled: Bool {
        let st = receipt.status.lowercased()
        return st == "cancelled" || st == "voided"
    }

    private var effectiveRefundedAmount: Double {
        DossierFinancialCard.refundedAmount(for: receipt)
    }

    private var isRefunded: Bool {
        let st = receipt.status.lowercased()
        return st == "refunded" || st == "partially_refunded" || effectiveRefundedAmount > 0
    }

    private var isFullyRefunded: Bool {
        let st = receipt.status.lowercased()
        if st == "refunded" { return true }
        if !(receipt.proformaInvoiceID ?? "").isEmpty && st == "partially_refunded" { return false }
        if effectiveRefundedAmount >= receipt.total && receipt.total > 0 { return true }
        return !receipt.items.isEmpty && receipt.items.allSatisfy { $0.refundedQuantityValue + 0.000001 >= $0.quantityValue }
    }

    private var statusKind: DossierStatusKind {
        if isCancelled {
            return .cancelled
        } else if isFullyRefunded {
            return .fullyRefunded
        } else if isRefunded {
            return .partiallyRefunded
        } else {
            return .completed
        }
    }

    var body: some View {
        POSJournalViewport { width in
            dossier(isPad: width != nil)
        }
    }

    private func dossier(isPad: Bool) -> some View {
        ZStack {
            if isPad {
                POSTransactionDossier_iPad(
                    receipt: receipt,
                    statusKind: statusKind,
                    isRefunded: isRefunded,
                    isFullyRefunded: isFullyRefunded,
                    isCancelled: isCancelled,
                    effectiveRefundedAmount: effectiveRefundedAmount,
                    returnCases: returnCases,
                    isLoadingReturnCases: isLoadingReturnCases,
                    isPreparingWhatsApp: isPreparingWhatsApp,
                    onPrint: {
                        DossierHaptics.medium()
                        onPrint()
                    },
                    onRefund: {
                        DossierHaptics.medium()
                        if isRefunded {
                            // Post-first-refund only: historical return cases stay
                            // accessible from their dossier cards, while the primary
                            // action starts another eligible refund/return operation.
                            onRefund()
                        } else if let firstReturnCase = returnCases.first {
                            // Preserve the existing pre-first-refund behavior exactly:
                            // resume the active return case instead of creating another.
                            selectedReturnCaseForDetail = firstReturnCase
                        } else {
                            onRefund()
                        }
                    },
                    onCancel: {
                        DossierHaptics.warning()
                        onCancel()
                    },
                    onSendWhatsApp: sendWhatsAppReceipt,
                    onCallCustomer: callCustomer,
                    onCopyServerID: copyServerID,
                    onOpenReturnCase: { rCase in
                        DossierHaptics.light()
                        selectedReturnCaseForDetail = rCase
                    },
                    onDismiss: {
                        DossierHaptics.light()
                        dismiss()
                    }
                )
            } else {
                POSTransactionDossier_iPhone(
                    receipt: receipt,
                    statusKind: statusKind,
                    isRefunded: isRefunded,
                    isFullyRefunded: isFullyRefunded,
                    isCancelled: isCancelled,
                    effectiveRefundedAmount: effectiveRefundedAmount,
                    returnCases: returnCases,
                    isLoadingReturnCases: isLoadingReturnCases,
                    isPreparingWhatsApp: isPreparingWhatsApp,
                    onPrint: {
                        DossierHaptics.medium()
                        onPrint()
                    },
                    onRefund: {
                        DossierHaptics.medium()
                        if isRefunded {
                            // Post-first-refund only: historical return cases stay
                            // accessible from their dossier cards, while the primary
                            // action starts another eligible refund/return operation.
                            onRefund()
                        } else if let firstReturnCase = returnCases.first {
                            // Preserve the existing pre-first-refund behavior exactly:
                            // resume the active return case instead of creating another.
                            selectedReturnCaseForDetail = firstReturnCase
                        } else {
                            onRefund()
                        }
                    },
                    onCancel: {
                        DossierHaptics.warning()
                        onCancel()
                    },
                    onSendWhatsApp: sendWhatsAppReceipt,
                    onCallCustomer: callCustomer,
                    onCopyServerID: copyServerID,
                    onOpenReturnCase: { rCase in
                        DossierHaptics.light()
                        selectedReturnCaseForDetail = rCase
                    },
                    onDismiss: {
                        DossierHaptics.light()
                        dismiss()
                    }
                )
            }

            // In-App Toast Notification Banner
            if let toast = toastMessage {
                VStack {
                    Spacer()
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(Color(uiColor: .systemGreen))
                        Text(toast)
                            .font(DossierFont.bold(13, relativeTo: .subheadline))
                            .foregroundColor(.white)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.black.opacity(0.85), in: Capsule())
                    .shadow(color: Color.black.opacity(0.2), radius: 8, x: 0, y: 4)
                    .padding(.bottom, isPad ? 40 : 90)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
                .zIndex(99)
            }
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .sheet(item: $receiptShare) { share in
            POSHistoryReceiptShareSheet(share: share) {}
        }
        .safeAreaInset(edge: .bottom) {
            if receipt.creditContractVersion == 1, let customerID = receipt.customerID, let branchID = receipt.branchID {
                POSCreditAccountLink(customerID: customerID, branchID: branchID)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 6)
                    .background(AdminSurface.background)
            }
        }
        .fullScreenCover(item: $selectedReturnCaseForDetail) { rCase in
            ReturnCaseDetailView(returnCaseId: rCase.returnCaseId, initialCase: rCase)
        }
        .task {
            guard receipt.hasIndividuallyTrackedLivePets || isRefunded else { return }
            isLoadingReturnCases = true
            do {
                let cases = try await LivePetReturnRepository.shared.fetchReturnCases(for: receipt.receiptID)
                await MainActor.run {
                    self.returnCases = cases
                    self.isLoadingReturnCases = false
                }
            } catch {
                await MainActor.run {
                    self.isLoadingReturnCases = false
                }
            }
        }
        .navigationBarHidden(true)
        .toolbarBackground(.hidden, for: .navigationBar)
        .enableSwipeToPop {
            DossierHaptics.light()
            dismiss()
        }
        .onChange(of: feedbackMessage) { message in
            guard let message = message, !message.isEmpty else { return }
            PPAlertHelper.showError(
                in: nil,
                title: Language.get("POS_History_ContactFailed", alter: "تعذر إكمال الإجراء"),
                subtitle: message
            ) {
                feedbackMessage = nil
            }
        }
    }

    private func sendWhatsAppReceipt() {
        guard !isPreparingWhatsApp else { return }
        isPreparingWhatsApp = true
        DossierHaptics.light()
        Task { @MainActor in
            await Task.yield()
            defer { isPreparingWhatsApp = false }
            let completed = POSCompletedReceipt(receipt: receipt)
            let success = POSReceiptWhatsAppSender.sendReceipt(for: completed) { errorMsg in
                feedbackMessage = errorMsg
                DossierHaptics.warning()
            }
            if !success {
                do {
                    receiptShare = try POSHistoryReceiptShare(receipt: completed)
                } catch {
                    if feedbackMessage == nil {
                        feedbackMessage = Language.get("POS_History_WhatsAppUnavailable", alter: "ثبّت واتساب على هذا الجهاز لمشاركة الإيصال.")
                        DossierHaptics.warning()
                    }
                }
            } else {
                DossierHaptics.success()
            }
        }
    }

    private func callCustomer() {
        let clean = receipt.customerPhone.filter { $0.isNumber || $0 == "+" }
        guard !clean.isEmpty, let url = URL(string: "tel://\(clean)"), UIApplication.shared.canOpenURL(url) else {
            feedbackMessage = Language.get("POS_History_CallNoPhone", alter: "لا يتوفر رقم هاتف صحيح للاتصال بهذا العميل.")
            DossierHaptics.warning()
            return
        }
        DossierHaptics.medium()
        UIApplication.shared.open(url)
    }

    private func copyServerID() {
        UIPasteboard.general.string = receipt.receiptID
        DossierHaptics.success()
        onCopied(receipt.receiptID)
        withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) {
            toastMessage = Language.get("POS_Dossier_CopiedToast", alter: "تم نسخ معرّف العملية بنجاح")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            withAnimation(.easeOut(duration: 0.25)) {
                if toastMessage == Language.get("POS_Dossier_CopiedToast", alter: "تم نسخ معرّف العملية بنجاح") {
                    toastMessage = nil
                }
            }
        }
    }
}

// MARK: - POS Refund Studio Sheet

struct POSRefundStudioSheet: View {
    let receipt: PPPOSReceipt
    @ObservedObject var viewModel: POSHistoryViewModel
    let onSuccess: (PPPOSReceipt) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var isFullRefund: Bool = true
    @State private var itemQuantities: [String: Double] = [:]
    @State private var itemConditions: [String: String] = [:]
    @State private var selectedReason: String = ""
    @State private var customReason: String = ""
    @State private var isShowingLivePetCoordinator: Bool = false
    @State private var quantityInputError: String?
    @State private var pendingRefundCommandID: String?
    @State private var pendingRefundSignature: String = ""

    private struct ReturnConditionOption: Identifiable {
        let id: String
        let titleKey: String
        let defaultTitle: String
        let icon: String
        let tint: Color
        let defaultDisposition: String
    }

    private let returnConditionOptions: [ReturnConditionOption] = [
        ReturnConditionOption(
            id: "sellable",
            titleKey: "pos_refund_condition_sellable",
            defaultTitle: "سليم (صالح للبيع)",
            icon: "checkmark.seal.fill",
            tint: Color(uiColor: .systemGreen),
            defaultDisposition: "return_to_stock"
        ),
        ReturnConditionOption(
            id: "damaged",
            titleKey: "pos_refund_condition_damaged",
            defaultTitle: "تالف (عزل للإتلاف)",
            icon: "exclamationmark.triangle.fill",
            tint: Color(uiColor: .systemOrange),
            defaultDisposition: "hold_damaged"
        ),
        ReturnConditionOption(
            id: "expired",
            titleKey: "pos_refund_condition_expired",
            defaultTitle: "منتهي الصلاحية",
            icon: "clock.badge.xmark.fill",
            tint: Color(uiColor: .systemRed),
            defaultDisposition: "write_off"
        ),
        ReturnConditionOption(
            id: "quarantine",
            titleKey: "pos_refund_condition_quarantine",
            defaultTitle: "حجر (بحاجة لفحص)",
            icon: "cross.case.fill",
            tint: Color(uiColor: .systemPurple),
            defaultDisposition: "hold_for_inspection"
        )
    ]

    private let reasonPresets: [String] = [
        Language.get("POS_Refund_Reason_Chip_Customer", alter: "رغبة العميل"),
        Language.get("POS_Refund_Reason_Chip_Defect", alter: "عيب مصنعي"),
        Language.get("POS_Refund_Reason_Chip_Error", alter: "خطأ في الفاتورة"),
        Language.get("POS_Refund_Reason_Chip_Damaged", alter: "صنف تالف")
    ]

    var body: some View {
        ZStack {
            AdminSurface.background.ignoresSafeArea()

            VStack(spacing: 0) {
                // Sovereign Navigation Bar (Inventory Pattern)
                AdminSovereignNavigationBar(
                    title: Language.get("POS_RefundStudio_Title", alter: "استوديو الاسترداد المالي"),
                    subtitle: Language.get("POS_RefundStudio_Sub", alter: "إرجاع الكميات للمخزون واسترداد المبلغ"),
                    statusDotColor: Color(uiColor: .systemOrange),
                    isModal: false,
                    customTopSpacing: 0,
                    showsTopFade: false,
                    onBack: { dismiss() }
                )

                // Scrollable Body
                POSJournalForm(spacing: AdminSpacing.md) {
                    // Error Banner
                    if let error = viewModel.reversalError {
                        AdminErrorBanner(message: error)
                    }
                    if let error = quantityInputError {
                        AdminErrorBanner(message: error)
                    }

                    // Live Pet Return Banner (Routing Layer)
                    if receipt.hasIndividuallyTrackedLivePets {
                        livePetRoutingNotice
                    }

                    // Mode choice is a native adaptive control, not two competing CTAs.
                    let modeLayout = dynamicTypeSize >= .xxxLarge
                        ? AnyLayout(VStackLayout(spacing: 6))
                        : AnyLayout(HStackLayout(spacing: 6))
                    modeLayout {
                        modeButton(
                            title: Language.get("POS_Refund_Full_Action", alter: "استرداد كامل"),
                            isSelected: isFullRefund
                        ) {
                            isFullRefund = true
                            initializeQuantities()
                        }

                        modeButton(
                            title: Language.get("POS_Refund_Select_Items", alter: "تحديد أصناف"),
                            isSelected: !isFullRefund
                        ) {
                            isFullRefund = false
                        }
                    }
                    .padding(4)
                    .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16))

                    // Live amount stays ahead of the line editor.
                    refundSummarySection
                } trailing: {
                    // Item Selection & Condition Section (Always displayed)
                    itemSelectionSection

                    // Restock & Disposition Notice
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "shippingbox.and.arrow.backward.fill")
                            .font(.system(size: 18))
                            .foregroundColor(Color(uiColor: .ppPrimary))

                        Text(Language.get("pos_refund_disposition_notice", alter: "سيتم توجيه المنتج إلى قسم المخزون المخصص وفقًا لحالته المحددة."))
                            .font(AdminType.caption)
                            .foregroundColor(AdminSurface.secondaryText)
                    }
                    .padding(12)
                    .background(Color(uiColor: .ppPrimary).opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    // Reason Selection
                    reasonSection
                }

                // Submit Button
                VStack(spacing: 8) {
                    Divider().background(AdminSurface.hairline)

                    if !canSubmit && customReason.trimmingCharacters(in: .whitespacesAndNewlines).count < 3 {
                        Label(Language.get("POS_Refund_Reason_Title", alter: "سبب الاسترداد (مطلوب)"),
                              systemImage: "info.circle")
                            .font(AdminType.caption)
                            .foregroundColor(AdminSurface.secondaryText)
                            .padding(.horizontal, AdminSpacing.screenMargin)
                    }

                    Button(action: executeRefund) {
                        HStack(spacing: 8) {
                            if viewModel.isSubmittingReversal {
                                ProgressView()
                                    .tint(.white)
                            } else {
                                Image(systemName: "arrow.uturn.backward.circle.fill")
                                    .font(.system(size: 16, weight: .bold))
                            }

                            let amountStr = POSReceiptFormat.currency(calculatedRefundAmount, code: receipt.currency)
                            Text(String(format: Language.get("POS_Refund_Confirm_Button", alter: "تأكيد الاسترداد المالي (%@)"), amountStr))
                                .font(AdminType.headline)
                        }
                        .foregroundColor(canSubmit || viewModel.isSubmittingReversal ? .white : AdminSurface.secondaryText)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 52)
                        .background(
                            (canSubmit || viewModel.isSubmittingReversal) ? AdminSurface.primary : Color(uiColor: .ppBackgroundSecondary),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSubmit || viewModel.isSubmittingReversal)
                    .frame(maxWidth: UIDevice.current.userInterfaceIdiom == .pad ? 540 : nil)
                    .padding(.horizontal, AdminSpacing.screenMargin)
                    .padding(.bottom, 16)
                }
                .background(AdminSurface.surface)
            }
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .navigationBarHidden(true)
        .toolbarBackground(.hidden, for: .navigationBar)
        .enableSwipeToPop {
            dismiss()
        }
        .fullScreenCover(isPresented: $isShowingLivePetCoordinator) {
            LivePetReturnCoordinatorView(
                receipt: receipt,
                onProceedToMerchandiseRefund: { _ in
                    isShowingLivePetCoordinator = false
                },
                onComplete: { returnCase in
                    isShowingLivePetCoordinator = false
                }
            )
        }
        .onAppear {
            initializeQuantities()
        }
    }

    private func modeButton(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .accessibilityHidden(true)
                Text(title)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .font(AdminType.subheadlineBold)
            .foregroundColor(isSelected ? AdminSurface.primary : AdminSurface.primaryText)
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(isSelected ? AdminSurface.primary.opacity(0.10) : AdminSurface.control,
                        in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func initializeQuantities() {
        for item in receipt.items {
            let isLivePet = (item.inventoryMode?.uppercased() == "INDIVIDUAL_TRACKED") || !item.unitIDs.isEmpty
            let available = POSReceiptFormat.quantizedQuantity(item.quantityValue - item.refundedQuantityValue)
            itemQuantities[item.receiptLineID] = (isFullRefund && !isLivePet) ? available : 0
            if itemConditions[item.receiptLineID] == nil {
                itemConditions[item.receiptLineID] = "sellable"
            }
        }
    }

    private var livePetRoutingNotice: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "pawprint.fill")
                    .font(.system(size: 16))
                    .foregroundColor(AdminSurface.primary)

                Text(Language.get("LivePet_MixedReceiptNoticeTitle", alter: "تحتوي الفاتورة على حيوانات أليفة محجلة"))
                    .font(AdminType.captionBold)
                    .foregroundColor(AdminSurface.primaryText)

                Spacer()
            }

            Text(Language.get("LivePet_MixedReceiptNoticeSub", alter: "لاسترجاع الحيوانات الأليفة بدقة رقم الحجل وبروتوكول الفحص، يرجى استخدام استوديو الحيوانات الأليفة المخصص."))
                .font(AdminType.caption)
                .foregroundColor(AdminSurface.secondaryText)

            Button {
                isShowingLivePetCoordinator = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.swap")
                    Text(Language.get("LivePet_LaunchCoordinatorButton", alter: "الانتقال إلى استرجاع الحيوانات الأليفة"))
                }
                .font(AdminType.captionBold)
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .background(AdminSurface.primary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(AdminSurface.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(AdminSurface.primary.opacity(0.25), lineWidth: 1)
        )
    }

    private var itemSelectionSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(isFullRefund
                ? Language.get("pos_refund_items_condition_header", alter: "الأصناف المسترجعة وحالة المخزون")
                : Language.get("POS_Refund_Select_Items", alter: "تحديد الأصناف والكميات"))
                .font(AdminType.captionBold)
                .foregroundColor(AdminSurface.secondaryText)

            VStack(spacing: 8) {
                ForEach(receipt.items, id: \.receiptLineID) { item in
                    let isLivePet = (item.inventoryMode?.uppercased() == "INDIVIDUAL_TRACKED") || !item.unitIDs.isEmpty
                    let available = POSReceiptFormat.quantizedQuantity(item.quantityValue - item.refundedQuantityValue)
                    let currentQty = isFullRefund ? (isLivePet ? 0 : available) : (itemQuantities[item.receiptLineID] ?? 0)

                    VStack(alignment: .leading, spacing: 8) {
                        VStack(alignment: .leading, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.name)
                                        .font(AdminType.bodyBold)
                                        .foregroundColor(AdminSurface.primaryText)
                                        .fixedSize(horizontal: false, vertical: true)

                                    if !isLivePet, let variant = item.variantOptionName?.trimmingCharacters(in: .whitespacesAndNewlines), !variant.isEmpty, !variant.lowercased().contains("catalog_"), !variant.lowercased().hasPrefix("catalog") {
                                        if let smart = POSReceiptFormat.smartVariantOptionDisplay(variant) {
                                            Text(smart)
                                                .font(AdminType.caption2Bold)
                                                .foregroundColor(AdminSurface.primary)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1)
                                                .background(AdminSurface.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                        }
                                    }

                                    if isLivePet {
                                        Text(Language.get("LivePet_TrackedBadge", alter: "حيوان محجل"))
                                            .font(AdminType.caption2Bold)
                                            .foregroundColor(AdminSurface.primary)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(AdminSurface.primary.opacity(0.1), in: Capsule())
                                    }
                                }

                                Text(verbatim: isFullRefund
                                    ? "\(POSReceiptFormat.currency(item.price, code: receipt.currency)) • \(Language.get("Quantity", alter: "الكمية")): \(POSReceiptFormat.quantity(available))"
                                    : "\(POSReceiptFormat.currency(item.price, code: receipt.currency)) • \(Language.get("Available", alter: "المتاح")): \(POSReceiptFormat.quantity(available))")
                                    .font(AdminType.caption)
                                    .foregroundColor(AdminSurface.secondaryText)
                            }

                            HStack {
                            Spacer(minLength: 0)

                            if isLivePet {
                                Button {
                                    isShowingLivePetCoordinator = true
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "pawprint.fill")
                                            .font(.system(size: 11, weight: .bold))
                                        Text(Language.get("LivePet_SelectExactRingTag", alter: "تحديد الحجل"))
                                            .font(AdminType.caption2Bold)
                                    }
                                    .foregroundColor(AdminSurface.primary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(AdminSurface.primary.opacity(0.12), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            } else if isFullRefund {
                                Text(verbatim: "\(POSReceiptFormat.quantity(available))")
                                    .font(AdminType.headline)
                                    .foregroundColor(Color(uiColor: .ppPrimary))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(Color(uiColor: .ppPrimary).opacity(0.1), in: Capsule())
                            } else {
                                // Stepper: - / qty / +
                                HStack(spacing: 12) {
                                    Button {
                                        if currentQty > 0 {
                                            itemQuantities[item.receiptLineID] = POSReceiptFormat.quantizedQuantity(currentQty - 1)
                                        }
                                    } label: {
                                        Image(systemName: "minus.circle.fill")
                                            .font(.system(size: 24))
                                            .frame(width: 44, height: 44)
                                            .contentShape(Rectangle())
                                            .foregroundColor(currentQty > 0 ? Color(uiColor: .ppPrimary) : Color.gray.opacity(0.3))
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(currentQty <= 0)

                                    if item.permitsFractionalRefund {
                                        Button {
                                            promptQuantityEdit(for: item, currentQty: currentQty, available: available)
                                        } label: {
                                            Text(verbatim: POSReceiptFormat.quantity(currentQty))
                                                .font(AdminType.headline)
                                                .frame(minWidth: 44, minHeight: 44)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel(Language.get("Proforma_RefundQuantity", alter: nil))
                                    } else {
                                        Text(verbatim: POSReceiptFormat.quantity(currentQty))
                                            .font(AdminType.headline)
                                            .frame(minWidth: 24)
                                    }

                                    Button {
                                        if currentQty < available {
                                            itemQuantities[item.receiptLineID] = POSReceiptFormat.quantizedQuantity(min(available, currentQty + 1))
                                        }
                                    } label: {
                                        Image(systemName: "plus.circle.fill")
                                            .font(.system(size: 24))
                                            .frame(width: 44, height: 44)
                                            .contentShape(Rectangle())
                                            .foregroundColor(currentQty < available ? Color(uiColor: .ppPrimary) : Color.gray.opacity(0.3))
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(currentQty >= available)
                                }
                            }
                        }

                        }

                        // Each returned line exposes its current stock destination.
                        // Native menu makes all existing conditions discoverable without clipping.
                        if !isLivePet && currentQty > 0 {
                            conditionPicker(for: item)
                        }
                    }
                    .padding(.vertical, 4)

                    Divider().background(AdminSurface.hairline)
                }
            }
            .padding(14)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func conditionPicker(for item: PPPOSCartItem) -> some View {
        let selectedID = itemConditions[item.receiptLineID] ?? "sellable"
        let current = returnConditionOptions.first { $0.id == selectedID } ?? returnConditionOptions[0]
        return Menu {
            ForEach(returnConditionOptions) { option in
                Button {
                    itemConditions[item.receiptLineID] = option.id
                } label: {
                    Label(Language.get(option.titleKey, alter: option.defaultTitle),
                          systemImage: option.id == selectedID ? "checkmark" : option.icon)
                }
                .accessibilityAddTraits(option.id == selectedID ? .isSelected : [])
            }
        } label: {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: current.icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(current.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(Language.get("pos_refund_condition_title", alter: "حالة المنتج المرتجع ومصير المخزون"))
                        .font(AdminType.caption2)
                        .foregroundStyle(AdminSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(Language.get(current.titleKey, alter: current.defaultTitle))
                        .font(AdminType.subheadlineBold)
                        .foregroundStyle(AdminSurface.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AdminSurface.secondaryText)
                    .accessibilityHidden(true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 12))
        }
        .accessibilityLabel(Language.get("pos_refund_condition_title", alter: "حالة المنتج المرتجع ومصير المخزون"))
        .accessibilityValue(Language.get(current.titleKey, alter: current.defaultTitle))
    }

    private var reasonSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Language.get("POS_Refund_Reason_Title", alter: "سبب الاسترداد (مطلوب)"))
                .font(AdminType.captionBold)
                .foregroundColor(AdminSurface.secondaryText)

            // Preset Chips
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2), spacing: 8) {
                    ForEach(reasonPresets, id: \.self) { preset in
                        let isSelected = customReason == preset
                        Button {
                            selectedReason = preset
                            customReason = preset
                        } label: {
                            Text(preset)
                                .font(AdminType.caption)
                                .foregroundColor(isSelected ? .white : AdminSurface.primaryText)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(
                                    isSelected ? Color(uiColor: .ppPrimary) : Color(uiColor: .ppBackgroundSecondary),
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                    }
            }

            // Custom Reason Field
            TextField(Language.get("POS_Refund_Reason_Placeholder", alter: "اذكر سبب استرداد العميل..."), text: $customReason)
                .font(AdminType.body)
                .padding(12)
                .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color(uiColor: .ppSurfaceBorder), lineWidth: 0.8)
                )
        }
    }

    private var refundSummarySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Language.get("LivePet_TotalRefundDue", alter: "المبلغ الإجمالي المستحق"))
                    .font(AdminType.captionBold)
                    .foregroundColor(AdminSurface.secondaryText)

                Text(verbatim: POSReceiptFormat.currency(calculatedRefundAmount, code: receipt.currency))
                    .font(DossierFont.bold(38, relativeTo: .largeTitle))
                    .foregroundColor(AdminSurface.primaryText)
                    .monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(AdminSurface.hairline, lineWidth: 0.8)
                .allowsHitTesting(false)
        }
    }

    private var calculatedRefundAmount: Double {
        if !(receipt.proformaInvoiceID ?? "").isEmpty {
            return min(proformaRefundComponents.amount, max(0, receipt.total - receipt.refundedAmount))
        }
        var refundSubtotal: Double = 0
        if isFullRefund {
            for item in receipt.items {
                let isLivePet = (item.inventoryMode?.uppercased() == "INDIVIDUAL_TRACKED") || !item.unitIDs.isEmpty
                if !isLivePet {
                    let available = POSReceiptFormat.quantizedQuantity(item.quantityValue - item.refundedQuantityValue)
                    refundSubtotal = POSMoney.round(refundSubtotal + POSMoney.round(Double(available) * item.price))
                }
            }
        } else {
            for item in receipt.items {
                let isLivePet = (item.inventoryMode?.uppercased() == "INDIVIDUAL_TRACKED") || !item.unitIDs.isEmpty
                if !isLivePet {
                    let qty = itemQuantities[item.receiptLineID] ?? 0
                    refundSubtotal = POSMoney.round(refundSubtotal + POSMoney.round(Double(qty) * item.price))
                }
            }
        }
        guard refundSubtotal > 0 else { return 0 }

        // Align with transactions.js (lines 3066-3070):
        // canonicalReturnAmount = roundMoney(Math.max(0, refundSubtotal - proportionalDiscount))
        let originalSubtotal = receipt.subtotal > 0
            ? receipt.subtotal
            : receipt.items.reduce(0.0) { $0 + POSMoney.round($1.quantityValue * $1.price) }
        let discount = POSMoney.round(max(0.0, receipt.discount))
        let proportionalDiscount: Double
        if originalSubtotal > 0 && discount > 0 {
            proportionalDiscount = POSMoney.round((refundSubtotal / originalSubtotal) * discount)
        } else {
            proportionalDiscount = 0
        }
        let canonicalReturnAmount = POSMoney.round(max(0.0, refundSubtotal - proportionalDiscount))
        let maxRefundable = max(0.0, receipt.total - receipt.refundedAmount)
        return min(canonicalReturnAmount, maxRefundable)
    }

    /// Match the server's cumulative line allocation so successive decimal
    /// refunds consume the saved net/tax cents without independent-rounding drift.
    private var proformaRefundComponents: (amount: Double, tax: Double) {
        var netMinor = Decimal.zero
        var taxMinor = Decimal.zero
        for item in receipt.items {
            guard !item.isLivePet, item.unitIDs.isEmpty, item.quantityValue > 0 else { continue }
            let remaining = POSReceiptFormat.quantizedQuantity(item.quantityValue - item.refundedQuantityValue)
            let selected = isFullRefund ? remaining : min(remaining, itemQuantities[item.receiptLineID] ?? 0)
            guard selected > 0 else { continue }
            let whole = Decimal(string: POSReceiptFormat.quantity(item.quantityValue), locale: Locale(identifier: "en_US_POSIX")) ?? 0
            let previous = Decimal(string: POSReceiptFormat.quantity(item.refundedQuantityValue), locale: Locale(identifier: "en_US_POSIX")) ?? 0
            let quantity = Decimal(string: POSReceiptFormat.quantity(selected), locale: Locale(identifier: "en_US_POSIX")) ?? 0
            guard whole > 0 else { continue }
            func allocation(_ minor: Int64, at quantity: Decimal) -> Decimal {
                var value = Decimal(minor) * quantity / whole
                var rounded = Decimal.zero
                NSDecimalRound(&rounded, &value, 0, .plain)
                return rounded
            }
            netMinor += allocation(item.taxableMinor, at: previous + quantity) - allocation(item.taxableMinor, at: previous)
            taxMinor += allocation(item.taxMinor, at: previous + quantity) - allocation(item.taxMinor, at: previous)
        }
        return (
            NSDecimalNumber(decimal: (netMinor + taxMinor) / 100).doubleValue,
            NSDecimalNumber(decimal: taxMinor / 100).doubleValue
        )
    }

    private var canSubmit: Bool {
        let amount = calculatedRefundAmount
        let reason = customReason.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasReturnedQuantity = receipt.items.contains { item in
            guard !item.isLivePet, item.unitIDs.isEmpty else { return false }
            let remaining = POSReceiptFormat.quantizedQuantity(item.quantityValue - item.refundedQuantityValue)
            return remaining > 0 && (isFullRefund || (itemQuantities[item.receiptLineID] ?? 0) > 0)
        }
        return (amount > 0 || (!(receipt.proformaInvoiceID ?? "").isEmpty && hasReturnedQuantity)) && reason.count >= 3
    }

    private func promptQuantityEdit(for item: PPPOSCartItem, currentQty: Double, available: Double) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let title = Language.get("Proforma_RefundQuantity", alter: "تعديل كمية الاسترداد")
        let hint = String(format: Language.get("Proforma_RefundQuantityHint", alter: "الحد الأقصى المتاح للاسترداد: %@"), POSReceiptFormat.quantity(available))
        let id = item.receiptLineID

        PPAlertHelper.showTextField(
            in: nil,
            title: title,
            subtitle: hint,
            placeholder: Language.get("Proforma_Quantity", alter: "الكمية"),
            initialText: POSReceiptFormat.quantity(currentQty),
            confirmText: Language.get("Proforma_ApplyQuantity", alter: "تطبيق"),
            cancelText: Language.get("Proforma_Close", alter: "إلغاء")
        ) { text, didConfirm in
            guard didConfirm, let text = text else { return }
            if let value = ProformaDecimal.parse(text, scale: 3),
               value >= 0, value <= (Decimal(string: POSReceiptFormat.quantity(available)) ?? 0) {
                Task { @MainActor in
                    self.itemQuantities[id] = POSReceiptFormat.quantizedQuantity(NSDecimalNumber(decimal: value).doubleValue)
                    self.quantityInputError = nil
                }
            } else {
                Task { @MainActor in
                    let errorMsg = Language.get("Proforma_RefundQuantityError", alter: "الكمية المدخلة غير صالحة")
                    self.quantityInputError = errorMsg
                    PPAlertHelper.showError(in: nil, title: Language.get("Error", alter: "خطأ"), subtitle: errorMsg)
                }
            }
        }
    }

    private func executeRefund() {
        let finalReason = customReason.trimmingCharacters(in: .whitespacesAndNewlines)
        let amount = calculatedRefundAmount

        var mapped: [[String: Any]] = []
        for item in receipt.items {
            let isLivePet = (item.inventoryMode?.uppercased() == "INDIVIDUAL_TRACKED") || !item.unitIDs.isEmpty
            guard !isLivePet else { continue }
            let available = POSReceiptFormat.quantizedQuantity(item.quantityValue - item.refundedQuantityValue)
            let qty = POSReceiptFormat.quantizedQuantity(isFullRefund ? available : min(available, itemQuantities[item.receiptLineID] ?? 0))
            if qty > 0 {
                let cond = itemConditions[item.receiptLineID] ?? "sellable"
                let disp = returnConditionOptions.first(where: { $0.id == cond })?.defaultDisposition ?? "return_to_stock"
                let reasonCode = cond == "sellable" ? "customer_return_sellable" : "customer_return_\(cond)"
                var returnedItem: [String: Any] = [
                    "productId": item.itemID,
                    "quantity": qty,
                    "assertedUnitPrice": item.price,
                    "refundAmount": POSMoney.round(Double(qty) * item.price),
                    "condition": cond,
                    "disposition": disp,
                    "reasonCode": reasonCode,
                    "notes": finalReason
                ]
                if let lineID = item.proformaLineID, !lineID.isEmpty {
                    returnedItem["proformaLineId"] = lineID
                    returnedItem["quantityGroupId"] = item.quantityGroupId ?? "single"
                }
                mapped.append(returnedItem)
            }
        }
        let itemsPayload: [[String: Any]]? = mapped.isEmpty ? nil : mapped
        let itemsSignature = mapped
            .map { "\($0["productId"] ?? ""):\($0["quantity"] ?? 0):\($0["condition"] ?? "sellable")" }
            .sorted()
            .joined(separator: ",")
        let requestSignature = "\(receipt.receiptID)|\(isFullRefund)|\(POSMoney.minorUnits(amount))|\(finalReason)|\(itemsSignature)"
        let resolvedCommandID: String
        if let existingCommandID = pendingRefundCommandID, pendingRefundSignature == requestSignature {
            resolvedCommandID = existingCommandID
        } else {
            let newCommandID = "pos-refund-\(UUID().uuidString)"
            pendingRefundSignature = requestSignature
            pendingRefundCommandID = newCommandID
            resolvedCommandID = newCommandID
        }

        Task {
            let success = await viewModel.refundTransaction(
                receipt: receipt,
                refundAmount: amount,
                refundItems: itemsPayload,
                reason: finalReason,
                commandID: resolvedCommandID
            )
            if success {
                pendingRefundCommandID = nil
                pendingRefundSignature = ""
                // Update local receipt instance with refund facts
                if !(receipt.proformaInvoiceID ?? "").isEmpty {
                    receipt.refundedTax += proformaRefundComponents.tax
                }
                receipt.refundedAmount += amount
                receipt.refundReason = finalReason
                receipt.refundedAt = Date()
                let cashier = receipt.cashierName ?? receipt.operatorID
                if !cashier.isEmpty {
                    receipt.refundedBy = cashier
                }
                if receipt.refundedAmount >= (receipt.total - 0.001) {
                    receipt.status = "refunded"
                } else {
                    receipt.status = "partially_refunded"
                }
                for item in receipt.items {
                    let isLivePet = (item.inventoryMode?.uppercased() == "INDIVIDUAL_TRACKED") || !item.unitIDs.isEmpty
                    guard !isLivePet else { continue }
                    let available = POSReceiptFormat.quantizedQuantity(item.quantityValue - item.refundedQuantityValue)
                    let qty = POSReceiptFormat.quantizedQuantity(isFullRefund ? available : min(available, itemQuantities[item.receiptLineID] ?? 0))
                    if qty > 0 {
                        item.refundedQuantityValue += qty
                    }
                }
                if !(receipt.proformaInvoiceID ?? "").isEmpty {
                    receipt.status = receipt.items.allSatisfy { $0.refundedQuantityValue + 0.000001 >= $0.quantityValue }
                        ? "refunded" : "partially_refunded"
                }
                dismiss()
                NotificationCenter.default.post(name: Notification.Name("PPAccountingDataDidChangeNotification"), object: nil)
                onSuccess(receipt)
            }
        }
    }
}

// MARK: - POS Cancel / Void Confirmation Sheet (POSTransactionVoidStudio)

private struct VoidReasonPresetItem: Identifiable {
    let id: String
    let icon: String
    let title: String
}

struct TactileSlideToVoidControl: View {
    let isEnabled: Bool
    let isSubmitting: Bool
    let onConfirm: () -> Void

    @State private var dragOffset: CGFloat = 0
    @State private var isDragging: Bool = false
    @State private var isArmed: Bool = false
    @State private var chevronPulse: CGFloat = 0

    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.colorScheme) private var colorScheme

    private let thumbSize: CGFloat = 46
    private let trackHeight: CGFloat = 56
    private let horizontalPadding: CGFloat = 5

    var body: some View {
        GeometryReader { proxy in
            let totalWidth = proxy.size.width
            let maxSlide = max(10, totalWidth - thumbSize - (horizontalPadding * 2))
            let isRTL = (layoutDirection == .rightToLeft) || Language.isRTL()
            let progress = min(1.0, max(0.0, dragOffset / maxSlide))

            ZStack(alignment: .leading) {
                // 1. Background Track
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        colorScheme == .dark
                            ? Color(white: 0.12)
                            : Color(uiColor: .ppElevatedSurface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(
                                isEnabled
                                    ? Color(uiColor: .systemRed).opacity(isArmed ? 0.65 : (0.25 + 0.35 * Double(progress)))
                                    : Color(uiColor: .ppSurfaceBorder),
                                lineWidth: isArmed ? 1.5 : 1.2
                            )
                    )

                // 2. Active Illuminated Progress Fill (Follows Thumb from leading edge)
                if isEnabled && (dragOffset > 0 || isSubmitting) {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(uiColor: .systemRed).opacity(0.35),
                                    Color(uiColor: .systemRed).opacity(isArmed ? 0.95 : 0.85)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: isSubmitting ? totalWidth : max(thumbSize + (horizontalPadding * 2), dragOffset + thumbSize + (horizontalPadding * 2)))
                }

                // 3. Center Guidance Prompt & Directional Chevrons
                HStack {
                    Spacer(minLength: thumbSize + 12)

                    if isSubmitting {
                        HStack(spacing: 8) {
                            ProgressView()
                                .tint(.white)
                            Text(Language.get("POS_Void_Submitting", alter: "جاري إبطال المعاملة واسترداد المخزون..."))
                                .font(AdminType.subheadlineBold)
                                .foregroundColor(.white)
                        }
                    } else if !isEnabled {
                        HStack(spacing: 8) {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(AdminSurface.secondaryText)
                            Text(Language.get("POS_Cancel_Reason_Placeholder", alter: "اكتب سبب إبطال هذه المعاملة للتفعيل..."))
                                .font(AdminType.caption)
                                .foregroundColor(AdminSurface.secondaryText)
                        }
                    } else {
                        HStack(spacing: 8) {
                            Text(Language.get("POS_Void_Slide_To_Confirm", alter: "اسحب لإبطال المعاملة واسترداد المخزون"))
                                .font(AdminType.subheadlineBold)
                                .foregroundColor(progress > 0.45 ? .white : AdminSurface.primaryText)

                            Image(systemName: isRTL ? "chevron.left.2" : "chevron.right.2")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(progress > 0.45 ? .white : Color(uiColor: .systemRed))
                                .flipsForRightToLeftLayoutDirection(false)
                                .offset(x: isRTL ? -chevronPulse : chevronPulse)
                        }
                    }

                    Spacer(minLength: thumbSize + 12)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(isSubmitting ? 1.0 : max(0.0, 1.0 - (progress * 2.2)))

                // 4. Kinetic Tactile Draggable Thumb Knob
                if !isSubmitting {
                    ZStack {
                        // Ambient Glow Ring
                        if isDragging || isArmed {
                            Circle()
                                .fill(Color(uiColor: .systemRed).opacity(isArmed ? 0.35 : 0.20))
                                .frame(width: thumbSize + 10, height: thumbSize + 10)
                        }

                        // Knob Core
                        Circle()
                            .fill(
                                isEnabled
                                    ? LinearGradient(
                                        colors: [
                                            Color(uiColor: .systemRed),
                                            Color(uiColor: .systemRed).opacity(0.88)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                    : LinearGradient(
                                        colors: [
                                            Color.gray.opacity(0.35),
                                            Color.gray.opacity(0.25)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                            )
                            .overlay(
                                Circle()
                                    .strokeBorder(
                                        isEnabled ? Color.white.opacity(0.4) : Color.clear,
                                        lineWidth: 1.0
                                    )
                            )
                            .shadow(
                                color: isEnabled ? Color(uiColor: .systemRed).opacity(isDragging ? 0.45 : 0.25) : .clear,
                                radius: isDragging ? 8 : 4,
                                y: 2
                            )

                        // Glyph Icon
                        if !isEnabled {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(.white.opacity(0.85))
                        } else if isArmed {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 18, weight: .black))
                                .foregroundColor(.white)
                        } else if isDragging {
                            Image(systemName: isRTL ? "arrow.left" : "arrow.right")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundColor(.white)
                        } else {
                            Image(systemName: "xmark")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundColor(.white)
                        }
                    }
                    .frame(width: thumbSize, height: thumbSize)
                    .scaleEffect(isArmed ? 1.12 : (isDragging ? 1.06 : 1.0))
                    .animation(.spring(response: 0.24, dampingFraction: 0.75), value: isDragging)
                    .animation(.spring(response: 0.24, dampingFraction: 0.75), value: isArmed)
                    .padding(.leading, horizontalPadding)
                    .offset(x: isRTL ? -dragOffset : dragOffset)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard isEnabled && !isSubmitting else { return }
                                if !isDragging {
                                    isDragging = true
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                }
                                let rawDelta = isRTL ? -value.translation.width : value.translation.width
                                let clamped = min(maxSlide, max(0, rawDelta))
                                dragOffset = clamped

                                if clamped >= maxSlide * 0.80 && !isArmed {
                                    isArmed = true
                                    UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                                } else if clamped < maxSlide * 0.80 && isArmed {
                                    isArmed = false
                                }
                            }
                            .onEnded { value in
                                guard isEnabled && !isSubmitting else { return }
                                isDragging = false
                                let rawDelta = isRTL ? -value.translation.width : value.translation.width
                                if rawDelta >= maxSlide * 0.80 {
                                    withAnimation(.spring(response: 0.22, dampingFraction: 0.8)) {
                                        dragOffset = maxSlide
                                    }
                                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                                    onConfirm()
                                } else {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    withAnimation(.spring(response: 0.35, dampingFraction: 0.72)) {
                                        dragOffset = 0
                                        isArmed = false
                                    }
                                }
                            }
                    )
                }
            }
            .frame(height: trackHeight)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .onAppear {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    chevronPulse = 4.0
                }
            }
        }
        .frame(height: trackHeight)
    }
}

struct POSCancelConfirmationSheet: View {
    let receipt: PPPOSReceipt
    @ObservedObject var viewModel: POSHistoryViewModel
    let onSuccess: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var cancelReason: String = ""
    @State private var selectedPresetId: String? = nil

    private let presets: [VoidReasonPresetItem] = [
        VoidReasonPresetItem(
            id: "item_error",
            icon: "cart.badge.minus",
            title: Language.get("POS_Void_Reason_Preset_1", alter: "خطأ في إدخال الأصناف أو السعر")
        ),
        VoidReasonPresetItem(
            id: "duplicate",
            icon: "doc.on.doc.fill",
            title: Language.get("POS_Void_Reason_Preset_2", alter: "عملية مكررة بالخطأ")
        ),
        VoidReasonPresetItem(
            id: "payment_failed",
            icon: "creditcard.trianglebadge.exclamationmark",
            title: Language.get("POS_Void_Reason_Preset_3", alter: "فشل استلام الدفع الخارجي")
        ),
        VoidReasonPresetItem(
            id: "customer_void",
            icon: "person.crop.circle.badge.xmark",
            title: Language.get("POS_Void_Reason_Preset_4", alter: "طلب العميل الإلغاء فوراً")
        )
    ]

    var body: some View {
        ZStack {
            AdminSurface.background.ignoresSafeArea()

            VStack(spacing: 0) {
                // Header Bar
                studioHeader

                // Scrollable Content
                POSJournalForm(spacing: AdminSpacing.base, top: AdminSpacing.sm, bottom: AdminSpacing.md) {
                    // Financial consequence first, then receipt identity.
                    financialReversalHero
                    dossierIdentityCard

                    // Live Restock Manifest
                    restockManifestSection
                } trailing: {
                    // System Impact Matrix (4 Pillars)
                    systemImpactMatrix

                    // Error Banner if present
                    if let error = viewModel.reversalError {
                        AdminErrorBanner(message: error)
                    }

                    // Intelligent Reason Studio
                    reasonStudioSection
                }

                // Pinned Bottom Slide-to-Void Dock
                bottomDock
            }
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
    }

    // MARK: - Header Bar

    private var studioHeader: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(Color(uiColor: .systemRed))
                    Text(Language.get("POS_Void_Studio_Title", alter: "وحدة إبطال المعاملة واسترداد المخزون"))
                        .font(AdminType.headline)
                        .foregroundColor(AdminSurface.primaryText)
                }

                Text(Language.get("POS_Void_Dossier_Badge", alter: "قيد تدقيق مالي وإداري قطعي"))
                    .font(AdminType.caption2)
                    .foregroundColor(AdminSurface.secondaryText)
            }

            Spacer()

            AdminSquircleCloseButton {
                dismiss()
            }
        }
        .padding(.horizontal, AdminSpacing.screenMargin)
        .padding(.vertical, AdminSpacing.md)
        .background(AdminSurface.surface.opacity(0.85))
        .overlay(
            Divider().background(AdminSurface.hairline),
            alignment: .bottom
        )
    }

    // MARK: - Dossier Identity Card

    private var dossierIdentityCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(verbatim: POSReceiptFormat.receiptID(receipt.receiptID))
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                    .foregroundColor(Color(uiColor: .ppPrimary))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color(uiColor: .ppPrimary).opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                if let branch = receipt.branchName ?? BranchContextStore.shared.activeBranch?.localizedName() {
                    HStack(spacing: 4) {
                        Image(systemName: "mappin.circle.fill")
                            .font(.system(size: 12))
                        Text(branch)
                            .font(AdminType.caption)
                    }
                    .foregroundColor(AdminSurface.secondaryText)
                }

                Spacer()

                HStack(spacing: 4) {
                    Image(systemName: paymentMethodIcon)
                        .font(.system(size: 12))
                    Text(paymentMethodLabel)
                        .font(AdminType.captionBold)
                }
                .foregroundColor(AdminSurface.primaryText)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color(uiColor: .ppBackgroundSecondary), in: Capsule())
            }

            HStack(spacing: 12) {
                if let cashier = receipt.cashierName ?? (!receipt.operatorID.isEmpty ? receipt.operatorID : nil) {
                    HStack(spacing: 4) {
                        Image(systemName: "person.badge.shield.checkmark.fill")
                            .font(.system(size: 11))
                            .foregroundColor(AdminSurface.secondaryText)
                        Text(verbatim: cashier)
                            .font(AdminType.caption2)
                            .foregroundColor(AdminSurface.secondaryText)
                    }
                }

                if let createdAt = receipt.createdAt {
                    HStack(spacing: 4) {
                        Image(systemName: "clock.fill")
                            .font(.system(size: 11))
                            .foregroundColor(AdminSurface.secondaryText)
                        Text(POSReceiptFormat.relativeDate(createdAt))
                            .font(AdminType.caption2)
                            .foregroundColor(AdminSurface.secondaryText)
                    }
                }

                if !receipt.customerName.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "person.fill")
                            .font(.system(size: 11))
                            .foregroundColor(Color(uiColor: .ppPrimary))
                        Text(receipt.customerName)
                            .font(AdminType.caption2Bold)
                            .foregroundColor(AdminSurface.primaryText)
                    }
                }
            }
        }
        .padding(14)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(AdminSurface.hairline, lineWidth: 0.8)
        )
    }

    // MARK: - Financial Reversal Hero Display

    private var financialReversalHero: some View {
        VStack(spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Language.get("POS_Void_Reversal_Hero", alter: "المبلغ المطلوب إرجاعه للعميل"))
                        .font(AdminType.captionBold)
                        .foregroundColor(Color(uiColor: .systemRed))

                    Text(verbatim: "−" + POSReceiptFormat.currency(receipt.total, code: receipt.currency))
                        .font(DossierFont.bold(34, relativeTo: .largeTitle))
                        .foregroundColor(Color(uiColor: .systemRed))
                        .monospacedDigit()
                }

                Spacer()

                ZStack {
                    Circle()
                        .fill(Color(uiColor: .systemRed).opacity(0.12))
                        .frame(width: 54, height: 54)
                    Image(systemName: "arrow.counterclockwise.circle.fill")
                        .font(.system(size: 32, weight: .bold))
                        .foregroundColor(Color(uiColor: .systemRed))
                }
            }

            Divider().background(Color(uiColor: .systemRed).opacity(0.2))

            HStack(spacing: 6) {
                Image(systemName: "info.circle.fill")
                    .font(.system(size: 12))
                    .foregroundColor(Color(uiColor: .systemRed))
                Text(paymentSettlementHint)
                    .font(AdminType.caption2)
                    .foregroundColor(AdminSurface.secondaryText)
                Spacer()
            }
        }
        .padding(16)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(AdminSurface.hairline, lineWidth: 1)
        )
    }

    // MARK: - Live Restock Manifest

    private var restockManifestSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "shippingbox.fill")
                        .font(.system(size: 14))
                        .foregroundColor(Color(uiColor: .systemGreen))
                    Text(Language.get("POS_Void_Restock_Manifest", alter: "بيان إعادة الأصناف لمخزون الفرع"))
                        .font(AdminType.captionBold)
                        .foregroundColor(AdminSurface.primaryText)
                }

                Spacer()

                let itemsCount = receipt.items.count.englishDigits
                Text(String(format: Language.get("POS_Items_Count", alter: "%@ أصناف"), itemsCount))
                    .font(AdminType.caption2)
                    .foregroundColor(AdminSurface.secondaryText)
            }

            VStack(spacing: 8) {
                ForEach(receipt.items, id: \.receiptLineID) { item in
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color(uiColor: .systemGreen).opacity(0.12))
                                .frame(width: 38, height: 38)
                            Image(systemName: "arrow.down.left.circle.fill")
                                .font(.system(size: 20))
                                .foregroundColor(Color(uiColor: .systemGreen))
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name)
                                .font(AdminType.bodyBold)
                                .foregroundColor(AdminSurface.primaryText)
                                .fixedSize(horizontal: false, vertical: true)

                            let isLive = item.isLivePet || (item.inventoryMode?.uppercased() == "INDIVIDUAL_TRACKED") || !item.unitRingTags.isEmpty || !item.unitIDs.isEmpty
                            if isLive {
                                HStack(spacing: 4) {
                                    Image(systemName: "pawprint.fill")
                                        .font(.system(size: 8, weight: .bold))
                                    Text(Language.get("LiveAnimal", alter: "حيوان حي"))
                                        .font(AdminType.caption2Bold)
                                        .foregroundColor(AdminSurface.primary)
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(AdminSurface.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            } else if let variant = item.variantOptionName?.trimmingCharacters(in: .whitespacesAndNewlines), !variant.isEmpty, !variant.lowercased().contains("catalog_"), !variant.lowercased().hasPrefix("catalog") {
                                if let smart = POSReceiptFormat.smartVariantOptionDisplay(variant) {
                                    Text(smart)
                                        .font(AdminType.caption2Bold)
                                        .foregroundColor(AdminSurface.primary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }

                            HStack(spacing: 6) {
                                if let tag = item.unitRingTags.first, !tag.isEmpty {
                                    Text(verbatim: "#" + tag)
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .foregroundColor(Color(uiColor: .ppPrimary))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color(uiColor: .ppPrimary).opacity(0.1), in: Capsule())
                                }

                                Text(verbatim: POSReceiptFormat.currency(item.price, code: receipt.currency))
                                    .font(AdminType.caption2)
                                    .foregroundColor(AdminSurface.secondaryText)
                            }
                        }

                        Spacer()

                        VStack(alignment: .trailing, spacing: 2) {
                            Text(String(format: Language.get("POS_Void_Restock_Unit", alter: "+%@ للمخزون"), POSReceiptFormat.quantity(item.quantityValue)))
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(Color(uiColor: .systemGreen))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color(uiColor: .systemGreen).opacity(0.12), in: Capsule())

                            Text(verbatim: POSReceiptFormat.currency(item.lineTotal, code: receipt.currency))
                                .font(AdminType.captionBold)
                                .foregroundColor(AdminSurface.primaryText)
                        }
                    }
                    .padding(10)
                    .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
        .padding(14)
        .background(Color(uiColor: .ppBackgroundSecondary), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - System Impact Matrix

    private var systemImpactMatrix: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Language.get("POS_Void_Impact_Title", alter: "أثر العملية على النظام فور التأكيد"))
                .font(AdminType.captionBold)
                .foregroundColor(AdminSurface.secondaryText)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2), spacing: 8) {
                impactPill(
                    icon: "shippingbox.and.arrow.backward.fill",
                    color: Color(uiColor: .systemGreen),
                    title: Language.get("POS_Void_Impact_Inventory_Title", alter: "المخزون"),
                    desc: Language.get("POS_Void_Impact_Inventory_Desc", alter: "إعادة الأصناف فوراً لرفوف الفرع")
                )

                impactPill(
                    icon: "banknote.fill",
                    color: Color(uiColor: .systemOrange),
                    title: Language.get("POS_Void_Impact_Finance_Title", alter: "المالية والخزينة"),
                    desc: Language.get("POS_Void_Impact_Finance_Desc", alter: "خصم القيمة من مبيعات الوردية اليومية")
                )

                impactPill(
                    icon: "shield.lefthalf.filled",
                    color: Color(uiColor: .ppPrimary),
                    title: Language.get("POS_Void_Impact_Audit_Title", alter: "سجل التدقيق"),
                    desc: Language.get("POS_Void_Impact_Audit_Desc", alter: "توثيق العملية باسم المشغل والتوقيت")
                )

                impactPill(
                    icon: "lock.shield.fill",
                    color: Color(uiColor: .systemRed),
                    title: Language.get("POS_Void_Impact_Finality_Title", alter: "إجراء قطعي"),
                    desc: Language.get("POS_Void_Impact_Finality_Desc", alter: "لا يمكن التراجع عن الإبطال نهائياً")
                )
            }
        }
    }

    private func impactPill(icon: String, color: Color, title: String, desc: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(color)
                Text(title)
                    .font(AdminType.captionBold)
                    .foregroundColor(AdminSurface.primaryText)
            }

            Text(desc)
                .font(AdminType.caption2)
                .foregroundColor(AdminSurface.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(AdminSurface.hairline, lineWidth: 0.8)
        )
    }

    // MARK: - Intelligent Reason Studio

    private var reasonStudioSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(Language.get("POS_Void_Reason_Section", alter: "سبب الإبطال والإلغاء (مطلوب)"))
                    .font(AdminType.captionBold)
                    .foregroundColor(AdminSurface.primaryText)

                Spacer()

                let count = cancelReason.trimmingCharacters(in: .whitespacesAndNewlines).count
                HStack(spacing: 4) {
                    if count >= 3 {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(Color(uiColor: .systemGreen))
                    }
                    Text(verbatim: "\(count.englishDigits) / 500")
                        .font(AdminType.caption2)
                        .foregroundColor(count >= 3 ? Color(uiColor: .systemGreen) : AdminSurface.secondaryText)
                }
            }

            // 2x2 Preset Tiles
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2), spacing: 8) {
                ForEach(presets) { preset in
                    let isSelected = selectedPresetId == preset.id
                    Button {
                        selectedPresetId = preset.id
                        cancelReason = preset.title
                        UISelectionFeedbackGenerator().selectionChanged()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: preset.icon)
                                .font(.system(size: 14))
                                .foregroundColor(isSelected ? .white : Color(uiColor: .systemRed))

                            Text(preset.title)
                                .font(AdminType.caption)
                                .foregroundColor(isSelected ? .white : AdminSurface.primaryText)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)

                            Spacer(minLength: 0)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                        .background(
                            isSelected ? Color(uiColor: .systemRed) : AdminSurface.surface,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(
                                    isSelected ? Color(uiColor: .systemRed) : AdminSurface.hairline,
                                    lineWidth: isSelected ? 1.5 : 0.8
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            // Freeform Reason Input
            TextField(Language.get("POS_Void_Notes_Prompt", alter: "ملاحظات إضافية وتفاصيل السبب..."), text: $cancelReason)
                .font(AdminType.body)
                .padding(12)
                .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            canSubmit ? Color(uiColor: .systemRed).opacity(0.5) : AdminSurface.hairline,
                            lineWidth: 0.8
                        )
                )
        }
        .padding(14)
        .background(Color(uiColor: .ppBackgroundSecondary), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - Pinned Bottom Dock

    private var bottomDock: some View {
        VStack(spacing: 8) {
            TactileSlideToVoidControl(
                isEnabled: canSubmit,
                isSubmitting: viewModel.isSubmittingReversal,
                onConfirm: executeCancel
            )
            .frame(maxWidth: UIDevice.current.userInterfaceIdiom == .pad ? 540 : nil)
        }
        .padding(.horizontal, AdminSpacing.screenMargin)
        .padding(.top, 10)
        .padding(.bottom, 16)
        .background(
            AdminSurface.surface
                .overlay(alignment: .top) { Divider().background(AdminSurface.hairline) }
                .ignoresSafeArea(edges: .bottom)
        )
    }

    // MARK: - Helpers

    private var canSubmit: Bool {
        cancelReason.trimmingCharacters(in: .whitespacesAndNewlines).count >= 3
    }

    private var paymentMethodIcon: String {
        switch receipt.paymentMethod.lowercased() {
        case "cash": return "banknote.fill"
        case "card": return "creditcard.fill"
        case "qib": return "qrcode"
        default: return "creditcard.and.123"
        }
    }

    private var paymentMethodLabel: String {
        switch receipt.paymentMethod.lowercased() {
        case "cash": return Language.get("POS_Payment_Cash", alter: "نقداً")
        case "card": return Language.get("POS_Payment_Card", alter: "بطاقة")
        case "qib": return "QIB Pay"
        default: return receipt.paymentMethod
        }
    }

    private var paymentSettlementHint: String {
        if receipt.paymentMethod.lowercased() == "cash" {
            return Language.get("POS_Void_Hint_Cash", alter: "تم الدفع نقداً: يلزم إعادة المبلغ للعميل من درج النقدية بالفرع.")
        } else {
            return Language.get("POS_Void_Hint_Card", alter: "تم الدفع إلكترونياً: يلزم إرجاع المبلغ عبر جهاز نقاط البيع البنكي.")
        }
    }

    private func executeCancel() {
        let reason = cancelReason.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            let success = await viewModel.cancelTransaction(receipt: receipt, reason: reason)
            if success {
                dismiss()
                NotificationCenter.default.post(name: Notification.Name("PPAccountingDataDidChangeNotification"), object: nil)
                onSuccess()
            }
        }
    }
}
