//
//  POSReceiptDocument.swift
//  PurePetsAdmin
//
//  Native, localized post-sale receipt preview, PDF export, share, and AirPrint.
//  The authoritative projection is read from transactions/{transactionId}.
//

import SwiftUI
import UIKit

// MARK: - Receipt Projection

struct POSCompletedReceipt: Identifiable, Sendable {
    struct Line: Identifiable, Sendable {
        let id: String
        let name: String
        let quantity: Double
        let unitPrice: Double
        let lineTotal: Double
        let ringTags: [String]
        let subSubKind: String?
        let subSubKindItem: String?
        let unitSubSubKinds: [String]
        let unitSubSubKindItems: [String]
        let refundedQuantity: Double
        let isLivePet: Bool
        let variantOptionName: String?

        var isRefunded: Bool { refundedQuantity > 0 }
        var isFullyRefunded: Bool { refundedQuantity >= quantity }

        var variantOptionFormatted: String? {
            if isLivePet {
                return Language.get("LiveAnimal", alter: "حيوان حي")
            }
            guard let option = variantOptionName?.trimmingCharacters(in: .whitespacesAndNewlines), !option.isEmpty else {
                return nil
            }
            let lowered = option.lowercased()
            if lowered.contains("catalog_") || lowered.hasPrefix("catalog") {
                return nil
            }
            return POSReceiptFormat.smartVariantOptionDisplay(option)
        }

        var subSubKindFormatted: String {
            var parts: [String] = []
            if let subSub = subSubKind, !subSub.isEmpty {
                parts.append(subSub)
            } else if !unitSubSubKinds.isEmpty {
                parts.append(unitSubSubKinds.joined(separator: "، "))
            }
            if let item = subSubKindItem, !item.isEmpty {
                parts.append("(\(item))")
            } else if !unitSubSubKindItems.isEmpty {
                parts.append("(\(unitSubSubKindItems.joined(separator: "، ")))")
            }
            return parts.joined(separator: " ")
        }
    }

    let transactionID: String
    let createdAt: Date
    let lines: [Line]
    let subtotal: Double
    let discount: Double
    let deliveryFee: Double
    let tax: Double
    let total: Double
    let cashReceived: Double
    let changeDue: Double
    let paymentMethod: String
    let currency: String
    let status: String
    let customerName: String
    let customerPhone: String
    let note: String
    let isAuthoritative: Bool
    let refundedAmount: Double
    let refundReason: String?
    let refundedAt: Date?
    let refundedBy: String?
    let creditSummary: POSCreditReceiptSummary?

    var id: String { transactionID }
    var formattedReceiptID: String { POSReceiptFormat.receiptID(transactionID) }

    var isRefunded: Bool {
        refundedAmount > 0 || status.lowercased() == "refunded" || status.lowercased() == "partially_refunded"
    }

    var isFullyRefunded: Bool {
        if status.lowercased() == "partially_refunded" { return false }
        return isRefunded && (refundedAmount >= (total - 0.01) || status.lowercased() == "refunded")
    }

    var isPartiallyRefunded: Bool {
        isRefunded && !isFullyRefunded
    }

    var netAfterRefund: Double {
        max(0.0, total - refundedAmount)
    }

    init(receipt: PPPOSReceipt) { self.init(receipt: receipt, creditSummary: nil) }

    init(receipt: PPPOSReceipt, creditSummary: POSCreditReceiptSummary?) {
        self.creditSummary = creditSummary
        transactionID = receipt.receiptID
        createdAt = receipt.createdAt ?? Date()
        lines = receipt.items.enumerated().map { index, item in
            let quantity = max(item.quantityValue, 0.001)
            let derivedTotal = item.price * Double(quantity)
            let isLive = item.isLivePet || (item.inventoryMode?.uppercased() == "INDIVIDUAL_TRACKED") || !item.unitRingTags.isEmpty || !item.unitIDs.isEmpty
            let rawVariant = item.variantOptionName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let variantOption: String?
            if isLive {
                variantOption = Language.get("LiveAnimal", alter: "حيوان حي")
            } else if let raw = rawVariant, !raw.isEmpty, !raw.lowercased().contains("catalog_"), !raw.lowercased().hasPrefix("catalog") {
                variantOption = raw
            } else {
                variantOption = nil
            }
            return Line(
                id: item.itemID.isEmpty ? "line-\(index)" : "\(item.itemID)-\(index)",
                name: item.name.isEmpty
                    ? Language.get("POS_Receipt_UnnamedItem", alter: "عنصر")
                    : item.name,
                quantity: quantity,
                unitPrice: item.price,
                lineTotal: item.lineTotal > 0 ? item.lineTotal : derivedTotal,
                ringTags: item.unitRingTags,
                subSubKind: item.subSubKindName,
                subSubKindItem: item.subSubKindItemName,
                unitSubSubKinds: item.unitSubSubKinds,
                unitSubSubKindItems: item.unitSubSubKindItems,
                refundedQuantity: max(0, item.refundedQuantityValue),
                isLivePet: isLive,
                variantOptionName: variantOption
            )
        }
        subtotal = receipt.subtotal > 0 ? receipt.subtotal : max(0, receipt.total + receipt.discount - receipt.tax - receipt.deliveryFee)
        discount = max(receipt.discount, 0)
        deliveryFee = max(receipt.deliveryFee, 0)
        tax = max(receipt.tax, 0)
        total = receipt.total
        cashReceived = max(receipt.cashReceived, 0)
        changeDue = max(receipt.changeDue, 0)
        paymentMethod = receipt.paymentMethod
        currency = receipt.currency.isEmpty ? "QAR" : receipt.currency
        status = receipt.status.isEmpty ? "completed" : receipt.status
        customerName = creditSummary?.customerName ?? receipt.customerName
        customerPhone = receipt.customerPhone
        note = receipt.note
        isAuthoritative = true
        refundedAmount = max(0, receipt.refundedAmount)
        refundReason = receipt.refundReason
        refundedAt = receipt.refundedAt
        refundedBy = receipt.refundedBy
    }

    /// Confirmed-response fallback used only when the post-commit Firestore read
    /// is temporarily unavailable. It preserves the server transaction ID/total
    /// and the exact cart snapshot that produced the accepted command.
    @MainActor
    init(
        transactionID: String,
        subtotal: Double = 0,
        discount: Double = 0,
        deliveryFee: Double = 0,
        tax: Double = 0,
        total: Double,
        currency: String,
        paymentMethod: String,
        cashReceived: Double,
        cartItems: [POSCartItem],
        customerName: String = "",
        customerPhone: String = "",
        refundedAmount: Double = 0,
        refundReason: String? = nil,
        refundedAt: Date? = nil,
        refundedBy: String? = nil
    ) {
        creditSummary = nil
        self.transactionID = transactionID
        createdAt = Date()
        lines = cartItems.enumerated().map { index, item in
            let isLive = item.accessory.isLivePet || item.isIndividuallyTracked || !item.unitRingTags.isEmpty
            let smartDesc = item.accessory.pos_smartVariantDescription?.trimmingCharacters(in: .whitespacesAndNewlines)
            let variantName = item.accessory.pos_variantDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
            let rawVariant = smartDesc.flatMap { $0.isEmpty ? nil : $0 } ?? variantName
            let effective: String?
            if isLive {
                effective = Language.get("LiveAnimal", alter: "حيوان حي")
            } else if rawVariant.lowercased().contains("catalog_") || rawVariant.lowercased().hasPrefix("catalog") || rawVariant == item.accessory.accessoryID || rawVariant == item.accessory.sku {
                effective = nil
            } else {
                effective = rawVariant.isEmpty ? nil : rawVariant
            }
            return Line(
                id: "\(item.accessory.accessoryID)-\(index)",
                name: item.accessory.name,
                quantity: Double(item.quantity),
                unitPrice: item.unitPriceDisplay,
                lineTotal: item.lineTotal,
                ringTags: item.unitRingTags,
                subSubKind: item.unitSubSubKinds.first,
                subSubKindItem: item.unitSubSubKindItems.first,
                unitSubSubKinds: item.unitSubSubKinds,
                unitSubSubKindItems: item.unitSubSubKindItems,
                refundedQuantity: 0,
                isLivePet: isLive,
                variantOptionName: effective
            )
        }
        self.subtotal = subtotal > 0 ? subtotal : max(0, total + discount - tax - deliveryFee)
        self.discount = max(discount, 0)
        self.deliveryFee = max(deliveryFee, 0)
        self.tax = max(tax, 0)
        self.total = total
        self.cashReceived = paymentMethod == "cash" ? max(cashReceived, total) : 0
        changeDue = paymentMethod == "cash" ? max(cashReceived - total, 0) : 0
        self.paymentMethod = paymentMethod
        self.currency = currency.isEmpty ? "QAR" : currency
        status = "completed"
        self.customerName = customerName
        self.customerPhone = customerPhone
        note = ""
        isAuthoritative = false
        self.refundedAmount = refundedAmount
        self.refundReason = refundReason
        self.refundedAt = refundedAt
        self.refundedBy = refundedBy
    }
}

// MARK: - Receipt Sheet

struct POSCompletedReceiptSheet: View {
    let receipt: POSCompletedReceipt
    let notice: String?

    private let fromQuickSale: Bool
    @Environment(\.dynamicTypeSize) private var receiptTypeSize

    init(receipt: POSCompletedReceipt, notice: String? = nil, fromQuickSale: Bool = false) {
        self.fromQuickSale = fromQuickSale
        self.receipt = receipt
        self.notice = notice
    }

    @Environment(\.dismiss) private var dismiss
    @State private var temporaryReceiptURL: URL?
    @State private var isSharing = false
    @State private var feedbackMessage: String?
    @State private var copiedLabel: String?
    @State private var copiedToastTask: Task<Void, Never>?
    @State private var isPreparingWhatsApp = false

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    var body: some View {
        if #available(iOS 18.0, *), isPad {
            receiptSheet.presentationSizing(.page)
        } else {
            receiptSheet
        }
    }

    private var receiptSheet: some View {
        Group {
            if isPad {
                GeometryReader { viewport in
                    let wide = viewport.size.width >= 744
                        && receiptTypeSize <= .xLarge
                        && !receipt.lines.isEmpty
                    receiptLayout(wide: wide)
                }
            } else {
                receiptLayout(wide: false)
            }
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .sheet(isPresented: $isSharing, onDismiss: removeTemporaryReceipt) {
            if let temporaryReceiptURL {
                POSReceiptShareSheet(url: temporaryReceiptURL)
            }
        }
        .onChange(of: feedbackMessage) { message in
            guard let message = message, !message.isEmpty else { return }
            PPAlertHelper.showError(
                in: nil,
                title: Language.get("POS_Receipt_ActionFailedTitle", alter: "تعذر تجهيز الإيصال"),
                subtitle: message
            ) {
                feedbackMessage = nil
            }
        }
    }

    private func receiptLayout(wide: Bool) -> some View {
        ZStack {
            AdminSurface.background.ignoresSafeArea()

            VStack(spacing: 0) {
                header

                if wide {
                    wideReceipt
                } else {
                    ScrollView {
                        VStack(spacing: 14) {
                            if let notice, !notice.isEmpty {
                                noticeBanner(notice)
                            }
                            receiptPaper
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 8)
                        .padding(.bottom, 20)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            actionBar(wide: wide)
        }
    }

    // Keep the payment breakdown visible while inspecting a long manifest.
    private var wideReceipt: some View {
        HStack(alignment: .top, spacing: 0) {
            ScrollView {
                VStack(spacing: 18) {
                    receiptHeading
                    Divider().background(AdminSurface.hairline)
                    receiptLines
                    Divider().background(AdminSurface.hairline)
                    receiptFooter
                }
                .frame(maxWidth: .infinity)
                .padding(20)
            }
            .background(AdminSurface.surface)

            Divider().overlay(AdminSurface.hairline)

            ScrollView {
                VStack(spacing: 18) {
                    if let notice, !notice.isEmpty {
                        noticeBanner(notice)
                    }
                    receiptMetadata
                    Divider().background(AdminSurface.hairline)
                    totals

                    if !receipt.customerName.isEmpty || !receipt.customerPhone.isEmpty || !receipt.note.isEmpty {
                        Divider().background(AdminSurface.hairline)
                        customerDetails
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(20)
            }
        }
        .frame(maxWidth: 1080)
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(receipt.isRefunded
                          ? (receipt.isFullyRefunded ? Color(uiColor: .systemPurple).opacity(0.15) : Color(uiColor: .systemOrange).opacity(0.15))
                          : Color.green.opacity(0.13))
                    .frame(width: 44, height: 44)
                Image(systemName: receipt.isRefunded ? (receipt.isFullyRefunded ? "checkmark.seal.fill" : "arrow.uturn.backward.circle.fill") : "checkmark.seal.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundColor(receipt.isRefunded
                                     ? (receipt.isFullyRefunded ? Color(uiColor: .systemPurple) : Color(uiColor: .systemOrange))
                                     : .green)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(receipt.isRefunded
                     ? Language.get("POS_Receipt_Refund_Ready", alter: "إيصال الاسترداد جاهز")
                     : Language.get("POS_Receipt_Ready", alter: "الإيصال جاهز"))
                    .font(Font.custom("Beiruti-Bold", size: 21, relativeTo: .headline))
                    .foregroundColor(AdminSurface.primaryText)
                Text(receipt.isRefunded
                     ? Language.get("POS_Receipt_Refund_Ready_Sub", alter: "يمكنك طباعة إيصال استرداد المعاملة أو مشاركته مع العميل.")
                     : Language.get("POS_Receipt_Ready_Subtitle", alter: "يمكنك طباعة إيصال عملية البيع المكتملة أو مشاركته."))
                    .font(Font.custom("Beiruti-Regular", size: 13, relativeTo: .caption))
                    .foregroundColor(AdminSurface.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(AdminSurface.primaryText)
                    .frame(width: isPad ? 44 : 40, height: isPad ? 44 : 40)
                    .background(AdminSurface.control, in: Circle())
            }
            .accessibilityLabel(Language.get("Close", alter: "إغلاق"))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(AdminSurface.surface)
        .overlay(alignment: .bottom) {
            Rectangle().fill(AdminSurface.hairline).frame(height: 1)
        }
    }

    private func noticeBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(.orange)
                .padding(.top, 1)
            Text(message)
                .font(Font.custom("Beiruti-Regular", size: 13, relativeTo: .caption))
                .foregroundColor(AdminSurface.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.orange.opacity(0.24), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
    }

    private var receiptPaper: some View {
        VStack(spacing: fromQuickSale ? 12 : 16) {
            receiptHeading

            receiptMetadata
            Divider().background(AdminSurface.hairline)
            receiptLines
            Divider().background(AdminSurface.hairline)
            totals

            if !receipt.customerName.isEmpty || !receipt.customerPhone.isEmpty || !receipt.note.isEmpty {
                Divider().background(AdminSurface.hairline)
                customerDetails
            }

            receiptFooter
        }
        .padding(.horizontal, 18)
        .padding(.vertical, fromQuickSale ? 14 : 22)
        .frame(maxWidth: isPad ? 600 : 520)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(AdminSurface.hairline, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.07), radius: 18, y: 8)
        .accessibilityElement(children: .contain)
    }

    private var receiptHeading: some View {
        let heading = fromQuickSale && !receipt.isRefunded && receiptTypeSize < .xxLarge
            ? AnyLayout(HStackLayout(alignment: .center, spacing: 10))
            : AnyLayout(VStackLayout(spacing: 7))
        return heading {
            Image("LogoV5")
                .resizable()
                .scaledToFit()
                .frame(width: fromQuickSale ? 40 : 68, height: fromQuickSale ? 40 : 68)
                .accessibilityHidden(true)

            Text(Language.isRTL() ? "بيور بتس" : "PURE PETS")
                .font(Font.custom("Beiruti-Bold", size: 22, relativeTo: .title3))
                .foregroundColor(AdminSurface.primaryText)

            if receipt.isRefunded {
                Text(receipt.isFullyRefunded
                     ? Language.get("POS_Receipt_Refund_Title_Full", alter: "إيصال استرداد مالي (كامل)")
                     : Language.get("POS_Receipt_Refund_Title_Partial", alter: "إيصال استرداد مالي (جزئي)"))
                    .font(Font.custom("Beiruti-Bold", size: 16, relativeTo: .callout))
                    .foregroundColor(receipt.isFullyRefunded ? Color(uiColor: .systemPurple) : Color(uiColor: .systemOrange))

                Text(receipt.isFullyRefunded
                     ? Language.get("POS_Receipt_Badge_FullyRefunded", alter: "مسترد بالكامل")
                     : Language.get("POS_Receipt_Badge_PartiallyRefunded", alter: "مسترد جزئياً"))
                    .font(Font.custom("Beiruti-Bold", size: 11, relativeTo: .caption2))
                    .foregroundColor(receipt.isFullyRefunded ? Color(uiColor: .systemPurple) : Color(uiColor: .systemOrange))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(
                        (receipt.isFullyRefunded ? Color(uiColor: .systemPurple) : Color(uiColor: .systemOrange)).opacity(0.12),
                        in: Capsule()
                    )
            } else {
                Text(Language.get("POS_Receipt_Title", alter: "إيصال بيع"))
                    .font(Font.custom("Beiruti-Medium", size: 15, relativeTo: .callout))
                    .foregroundColor(AdminSurface.secondaryText)
            }
        }
    }

    private var receiptFooter: some View {
        VStack(spacing: 6) {
            Text(Language.get("POS_Receipt_ThankYou", alter: "شكرًا لاختياركم بيوربيتس"))
                .font(Font.custom("Beiruti-Bold", size: 14, relativeTo: .caption))
                .foregroundColor(AdminSurface.primary)
                .multilineTextAlignment(.center)

            VStack(spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: "globe")
                        .font(.system(size: 10))
                    Text("https://pure-pets.net")
                        .font(Font.custom("Beiruti-Regular", size: 11, relativeTo: .caption2))
                }
                .foregroundColor(AdminSurface.secondaryText)

                HStack(spacing: 10) {
                    HStack(spacing: 4) {
                        Image(systemName: "envelope.fill")
                            .font(.system(size: 9))
                        Text("support@pure-pets.net")
                            .font(Font.custom("Beiruti-Regular", size: 11, relativeTo: .caption2))
                    }

                    Text("•")
                        .foregroundColor(AdminSurface.hairline)

                    HStack(spacing: 4) {
                        Image(systemName: "phone.fill")
                            .font(.system(size: 9))
                        Text("+974 5999 7720")
                            .font(Font.custom("Beiruti-Bold", size: 11, relativeTo: .caption2))
                            .monospacedDigit()
                    }
                }
                .foregroundColor(AdminSurface.secondaryText)
            }
            .padding(.top, 2)
        }
        .padding(.top, 2)
    }

    private var receiptMetadata: some View {
        VStack(spacing: 8) {
            receiptValueRow(
                Language.get("POS_Receipt_Transaction", alter: "رقم المعاملة"),
                value: receipt.formattedReceiptID,
                monospaced: true,
                copyableValue: receipt.formattedReceiptID
            )
            receiptValueRow(
                Language.get("POS_Receipt_Date", alter: "التاريخ"),
                value: POSReceiptFormat.date(receipt.createdAt)
            )
            if receipt.isRefunded, let refDate = receipt.refundedAt {
                receiptValueRow(
                    Language.get("POS_Receipt_RefundDate", alter: "تاريخ الاسترداد"),
                    value: POSReceiptFormat.date(refDate)
                )
            }
            receiptValueRow(
                Language.get("POS_Receipt_Payment", alter: "طريقة الدفع"),
                value: POSReceiptFormat.paymentMethod(receipt.paymentMethod)
            )
            receiptValueRow(
                Language.get("POS_Receipt_Status", alter: "الحالة"),
                value: receiptStatusText
            )
            if receipt.isRefunded, let reason = receipt.refundReason, !reason.isEmpty {
                receiptValueRow(
                    Language.get("POS_Receipt_RefundReason", alter: "سبب الاسترداد"),
                    value: reason
                )
            }
            if receipt.isRefunded, let by = receipt.refundedBy, !by.isEmpty {
                receiptValueRow(
                    Language.get("POS_Receipt_RefundedBy", alter: "المسؤول عن الاسترداد"),
                    value: by
                )
            }
        }
    }

    private var receiptStatusText: String {
        if receipt.isFullyRefunded {
            return Language.get("POS_Status_Refunded", alter: "مستردة بالكامل")
        } else if receipt.isPartiallyRefunded {
            return Language.get("POS_Status_PartiallyRefunded", alter: "مستردة جزئياً")
        } else {
            return Language.get("POS_Receipt_Completed", alter: "مكتملة")
        }
    }

    private var receiptLines: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Language.get("POS_Receipt_Items", alter: "العناصر"))
                .font(Font.custom("Beiruti-Bold", size: 14, relativeTo: .caption))
                .foregroundColor(AdminSurface.secondaryText)

            ForEach(receipt.lines) { line in
                HStack(alignment: .top, spacing: 10) {
                    Text("\(POSReceiptFormat.quantity(line.quantity))×")
                        .font(Font.custom("Beiruti-Bold", size: 14, relativeTo: .caption))
                        .foregroundColor(AdminSurface.primary)
                        .monospacedDigit()
                        .frame(minWidth: 28, alignment: .leading)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(line.name)
                            .font(Font.custom("Beiruti-Bold", size: 15, relativeTo: .callout))
                            .foregroundColor(AdminSurface.primaryText)
                            .fixedSize(horizontal: false, vertical: true)

                        if let variant = line.variantOptionFormatted {
                            if line.isLivePet {
                                HStack(spacing: 4) {
                                    Image(systemName: "pawprint.fill")
                                        .font(.system(size: 8, weight: .bold))
                                    Text(variant)
                                        .font(Font.custom("Beiruti-Bold", size: 11, relativeTo: .caption2))
                                }
                                .foregroundColor(AdminSurface.primary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(AdminSurface.primary.opacity(0.08), in: Capsule())
                            } else {
                                Text(variant)
                                    .font(Font.custom("Beiruti-Bold", size: 12, relativeTo: .caption2))
                                    .foregroundColor(AdminSurface.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }

                        let subSubDesc = line.subSubKindFormatted
                        if !subSubDesc.isEmpty {
                            Text(subSubDesc)
                                .font(Font.custom("Beiruti-SemiBold", size: 12, relativeTo: .caption2))
                                .foregroundColor(AdminSurface.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        if !line.ringTags.isEmpty {
                            Text(
                                Language.get("POS_Receipt_Rings", alter: "الحلقات / الوسوم")
                                + ": " + line.ringTags.joined(separator: "، ")
                            )
                            .font(Font.custom("Beiruti-Regular", size: 12, relativeTo: .caption2))
                            .foregroundColor(AdminSurface.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        }

                        if line.refundedQuantity > 0 {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.uturn.backward.circle.fill")
                                    .font(.system(size: 10))
                                Text(String(format: Language.get("Proforma_ReceiptRefundedQuantity", alter: nil), POSReceiptFormat.quantity(line.refundedQuantity)))
                                    .font(Font.custom("Beiruti-Bold", size: 11, relativeTo: .caption2))
                            }
                            .foregroundColor(Color(uiColor: .systemOrange))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color(uiColor: .systemOrange).opacity(0.12), in: Capsule())
                        }
                    }

                    Spacer(minLength: 8)

                    Text(POSReceiptFormat.currency(line.lineTotal, code: receipt.currency))
                        .font(Font.custom("Beiruti-Bold", size: 15, relativeTo: .callout))
                        .foregroundColor(AdminSurface.primaryText)
                        .monospacedDigit()
                        .multilineTextAlignment(.trailing)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var totals: some View {
        VStack(spacing: 9) {
            receiptValueRow(
                Language.get("POS_Receipt_Subtotal", alter: "المجموع الفرعي"),
                value: POSReceiptFormat.currency(receipt.subtotal, code: receipt.currency)
            )
            if receipt.discount > 0 {
                receiptValueRow(
                    Language.get("POS_Receipt_Discount", alter: "الخصم"),
                    value: "−" + POSReceiptFormat.currency(receipt.discount, code: receipt.currency)
                )
            }
            if receipt.deliveryFee > 0 {
                receiptValueRow(
                    Language.get("POS_Receipt_DeliveryFee", alter: "رسوم التوصيل"),
                    value: "+" + POSReceiptFormat.currency(receipt.deliveryFee, code: receipt.currency)
                )
            }
            if receipt.tax > 0 {
                receiptValueRow(
                    Language.get("Proforma_ReceiptTax", alter: nil),
                    value: POSReceiptFormat.currency(receipt.tax, code: receipt.currency)
                )
            }

            if receipt.isRefunded {
                receiptValueRow(
                    Language.get("POS_Receipt_OriginalTotal", alter: "إجمالي المعاملة الأصلية"),
                    value: POSReceiptFormat.currency(receipt.total, code: receipt.currency)
                )

                receiptValueRow(
                    Language.get("POS_Receipt_RefundedAmount", alter: "المبلغ المسترد"),
                    value: "−" + POSReceiptFormat.currency(receipt.refundedAmount, code: receipt.currency)
                )

                HStack(alignment: .firstTextBaseline) {
                    Text(Language.get("POS_Receipt_NetAfterRefund", alter: "الصافي بعد الاسترداد"))
                        .font(Font.custom("Beiruti-Bold", size: 19, relativeTo: .headline))
                        .foregroundColor(AdminSurface.primaryText)
                    Spacer()
                    Text(POSReceiptFormat.currency(receipt.netAfterRefund, code: receipt.currency))
                        .font(Font.custom("Beiruti-Bold", size: 24, relativeTo: .title2))
                        .foregroundColor(receipt.isFullyRefunded ? Color(uiColor: .systemPurple) : AdminSurface.primary)
                        .monospacedDigit()
                }
            } else {
                HStack(alignment: .firstTextBaseline) {
                    Text(Language.get("POS_Receipt_Total", alter: "الإجمالي"))
                        .font(Font.custom("Beiruti-Bold", size: 20, relativeTo: .headline))
                        .foregroundColor(AdminSurface.primaryText)
                    Spacer()
                    Text(POSReceiptFormat.currency(receipt.total, code: receipt.currency))
                        .font(Font.custom("Beiruti-Bold", size: 26, relativeTo: .title2))
                        .foregroundColor(AdminSurface.primary)
                        .monospacedDigit()
                }
            }

            if receipt.paymentMethod.lowercased() == "cash" {
                receiptValueRow(
                    Language.get("POS_Receipt_CashReceived", alter: "المبلغ المستلم"),
                    value: POSReceiptFormat.currency(receipt.cashReceived, code: receipt.currency)
                )
                receiptValueRow(
                    Language.get("POS_Receipt_ChangeDue", alter: "الباقي"),
                    value: POSReceiptFormat.currency(receipt.changeDue, code: receipt.currency)
                )
            }
            if let credit = receipt.creditSummary {
                Divider()
                Text(Language.get("POS_Credit_AtSale", alter: nil)).font(AdminType.footnote)
                receiptValueRow(Language.get("POS_Credit_CollectedNow", alter: nil), value: POSReceiptFormat.currency(Double(credit.amountPaidMinor) / 100, code: receipt.currency))
                receiptValueRow(Language.get("POS_Credit_Pending", alter: nil), value: POSReceiptFormat.currency(Double(credit.pendingAmountMinor) / 100, code: receipt.currency))
                receiptValueRow(Language.get("POS_Credit_Remaining", alter: nil), value: POSReceiptFormat.currency(Double(credit.amountDueMinor) / 100, code: receipt.currency))
                Text(credit.wording).font(AdminType.body).frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .environment(\.layoutDirection, credit.agreement.locale == "ar" ? .rightToLeft : .leftToRight)
            }
        }
    }

    private var customerDetails: some View {
        VStack(spacing: 8) {
            if !receipt.customerName.isEmpty {
                receiptValueRow(
                    Language.get("POS_Receipt_Customer", alter: "العميل"),
                    value: receipt.customerName
                )
            }
            if !receipt.customerPhone.isEmpty {
                HStack(spacing: 8) {
                    receiptValueRow(
                        Language.get("POS_Receipt_Phone", alter: "الهاتف"),
                        value: receipt.customerPhone,
                        monospaced: true
                    )

                    Button(action: sendWhatsAppReceipt) {
                        ZStack {
                            Circle()
                                .fill(POSReceiptWhatsAppSender.brandColor)
                                .frame(width: 26, height: 26)
                            if isPreparingWhatsApp {
                                ProgressView().tint(.white)
                                    .scaleEffect(0.65)
                            } else {
                                Image("whatsapp")
                                    .renderingMode(.template)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 14, height: 14)
                                    .foregroundColor(.white)
                            }
                        }
                        .frame(minWidth: isPad ? 44 : nil, minHeight: isPad ? 44 : nil)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(POSWhatsAppPressButtonStyle())
                    .disabled(isPreparingWhatsApp)
                    .accessibilityLabel(Language.get("POS_Action_WhatsAppReceipt", alter: "إرسال الإيصال عبر واتساب"))
                    .accessibilityHint(Language.get("POS_History_WhatsAppShareHint", alter: "فتح واتساب مع تجهيز الرسالة ونسخ صورة الفاتورة للصقها فوراً وإرسالها."))
                }
            }
            if !receipt.note.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Language.get("POS_Receipt_Notes", alter: "ملاحظات"))
                        .font(Font.custom("Beiruti-Regular", size: 12, relativeTo: .caption2))
                        .foregroundColor(AdminSurface.secondaryText)
                    Text(receipt.note)
                        .font(Font.custom("Beiruti-Regular", size: 13, relativeTo: .caption))
                        .foregroundColor(AdminSurface.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func receiptValueRow(
        _ label: String,
        value: String,
        monospaced: Bool = false,
        copyableValue: String? = nil
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(Font.custom("Beiruti-Regular", size: 13, relativeTo: .caption))
                .foregroundColor(AdminSurface.secondaryText)
            Spacer(minLength: 12)

            if let copyableValue {
                Button {
                    copyValue(copyableValue, label: label)
                } label: {
                    HStack(spacing: 5) {
                        if copiedLabel == label {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(.green)
                            Text(Language.get("Copied", alter: "تم النسخ"))
                                .font(Font.custom("Beiruti-Bold", size: 12, relativeTo: .caption))
                                .foregroundColor(.green)
                        } else {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(AdminSurface.primary.opacity(0.70))
                            Text(value)
                                .font(Font.custom("Beiruti-Bold", size: 13, relativeTo: .caption))
                                .foregroundColor(AdminSurface.primaryText)
                                .monospacedDigit()
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        copiedLabel == label
                            ? Color.green.opacity(0.12)
                            : AdminSurface.control.opacity(0.60),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                    .frame(minHeight: isPad ? 44 : nil)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(label): \(value)")
            } else {
                Group {
                    if monospaced {
                        Text(value).monospacedDigit()
                    } else {
                        Text(value)
                    }
                }
                .font(Font.custom("Beiruti-Bold", size: 13, relativeTo: .caption))
                .foregroundColor(AdminSurface.primaryText)
                .multilineTextAlignment(.trailing)
                .lineLimit(isPad ? nil : 3)
                .minimumScaleFactor(isPad ? 1 : 0.72)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func copyValue(_ text: String, label: String) {
        UIPasteboard.general.string = text
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.prepare()
        generator.impactOccurred()
        copiedToastTask?.cancel()
        withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
            copiedLabel = label
        }
        copiedToastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            withAnimation(.easeOut(duration: 0.2)) {
                if copiedLabel == label {
                    copiedLabel = nil
                }
            }
        }
    }

    private func actionBar(wide: Bool) -> some View {
        let actions = wide
            ? AnyLayout(HStackLayout(spacing: 14))
            : AnyLayout(VStackLayout(spacing: 10))
        return actions {
            HStack(spacing: 10) {
                receiptActionButton(
                    title: Language.get("POS_Receipt_Print", alter: "طباعة"),
                    symbol: "printer.fill",
                    emphasized: true,
                    action: printReceipt
                )
                receiptActionButton(
                    title: Language.get("POS_Receipt_Share", alter: "مشاركة PDF"),
                    symbol: "square.and.arrow.up",
                    emphasized: false,
                    action: shareReceipt
                )
                whatsAppActionButton
            }

            Button {
                dismiss()
            } label: {
                Text(Language.get(fromQuickSale ? "POS_Receipt_NextSale" : "POS_Receipt_Done", alter: nil))
                    .font(Font.custom("Beiruti-Bold", size: 16, relativeTo: .callout))
                    .foregroundColor(AdminSurface.primaryText)
                    .frame(maxWidth: wide ? 196 : .infinity, minHeight: wide ? 48 : 44)
                    .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .frame(maxWidth: isPad ? (wide ? 1040 : 600) : nil)
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .frame(maxWidth: isPad ? .infinity : nil)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Rectangle().fill(AdminSurface.hairline).frame(height: 1)
        }
    }

    private var whatsAppActionButton: some View {
        Button(action: sendWhatsAppReceipt) {
            ZStack {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(POSReceiptWhatsAppSender.brandColor)
                    .frame(width: 48, height: 48)
                    .shadow(color: POSReceiptWhatsAppSender.brandColor.opacity(0.32), radius: 6, x: 0, y: 3)
                if isPreparingWhatsApp {
                    ProgressView().tint(.white)
                } else {
                    Image("whatsapp")
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 25, height: 25)
                        .foregroundColor(.white)
                }
            }
        }
        .buttonStyle(POSWhatsAppPressButtonStyle())
        .disabled(isPreparingWhatsApp)
        .accessibilityLabel(Language.get("POS_Action_WhatsAppReceipt", alter: "إرسال الإيصال عبر واتساب"))
        .accessibilityHint(Language.get("POS_History_WhatsAppShareHint", alter: "فتح واتساب مع تجهيز الرسالة ونسخ صورة الفاتورة للصقها فوراً وإرسالها."))
    }

    private func sendWhatsAppReceipt() {
        guard !isPreparingWhatsApp else { return }
        isPreparingWhatsApp = true
        Task { @MainActor in
            await Task.yield()
            defer { isPreparingWhatsApp = false }
            let success = POSReceiptWhatsAppSender.sendReceipt(for: receipt) { errorMsg in
                feedbackMessage = errorMsg
            }
            if !success {
                shareReceipt()
            }
        }
    }

    private func receiptActionButton(
        title: String,
        symbol: String,
        emphasized: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(Font.custom("Beiruti-Bold", size: 16, relativeTo: .callout))
                .foregroundColor(emphasized ? .white : AdminSurface.primary)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(
                    emphasized ? AdminSurface.primary : AdminSurface.primary.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                )
        }
        .accessibilityLabel(title)
    }

private struct POSWhatsAppPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .opacity(configuration.isPressed ? 0.85 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

    private func printReceipt() {
        do {
            let data = try POSReceiptPDFExporter.pdfData(for: receipt)
            POSReceiptPrintCoordinator.present(data: data, receipt: receipt) { error in
                if error != nil {
                    feedbackMessage = Language.get(
                        "POS_Receipt_PrintFailed",
                        alter: "تعذرت طباعة الإيصال. يمكنك مشاركته كملف PDF بدلاً من ذلك."
                    )
                }
            }
        } catch {
            feedbackMessage = Language.get(
                "POS_Receipt_ExportFailed",
                alter: "تعذر إنشاء ملف الإيصال. حاول مرة أخرى."
            )
        }
    }

    private func shareReceipt() {
        removeTemporaryReceipt()
        do {
            temporaryReceiptURL = try POSReceiptPDFExporter.temporaryPDF(for: receipt)
            isSharing = temporaryReceiptURL != nil
        } catch {
            feedbackMessage = Language.get(
                "POS_Receipt_ExportFailed",
                alter: "تعذر إنشاء ملف الإيصال. حاول مرة أخرى."
            )
        }
    }

    private func removeTemporaryReceipt() {
        if let temporaryReceiptURL {
            try? FileManager.default.removeItem(at: temporaryReceiptURL)
        }
        temporaryReceiptURL = nil
        isSharing = false
    }
}

// MARK: - Localized Formatting

@MainActor
enum POSReceiptFormat {
    static func quantizedQuantity(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return (max(0, value) * 1000).rounded() / 1000
    }

    static func quantity(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 3
        return formatter.string(from: NSNumber(value: value)) ?? "0"
    }
    static func currency(_ value: Double, code: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = code.isEmpty ? "QAR" : code
        formatter.locale = Locale(identifier: Language.isRTL() ? "ar_QA" : "en_QA")
        return formatter.string(from: NSNumber(value: value))
            ?? String(format: "%.2f %@", value, code.isEmpty ? "QAR" : code)
    }

    static func date(_ value: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.locale = Locale(identifier: Language.isRTL() ? "ar_QA" : "en_QA")
        return formatter.string(from: value)
    }

    static func relativeDate(_ value: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        formatter.locale = Locale(identifier: Language.isRTL() ? "ar_QA" : "en_QA")
        return formatter.localizedString(for: value, relativeTo: Date())
    }

    static func relativeDate(_ value: Date?) -> String {
        guard let value else { return "" }
        return relativeDate(value)
    }

    static func paymentMethod(_ value: String) -> String {
        switch value.lowercased() {
        case "cash": return Language.get("POS_Cash", alter: "نقدي")
        case "credit": return Language.get("POS_Credit_Title", alter: nil)
        case "card", "qib": return Language.get("POS_Card", alter: "بطاقة")
        case "cheque": return Language.get("POS_Cheque", alter: "شيك")
        case "fawry": return Language.get("POS_Fawry", alter: "فوري")
        case "bank_transfer": return Language.get("POS_BankTransfer", alter: "تحويل بنكي")
        case "naps": return Language.get("POS_Naps", alter: "NAPS")
        case "apple_pay": return "Apple Pay"
        case "ooredoo_money": return "Ooredoo Money"
        default: return value.isEmpty ? Language.get("POS_Receipt_NotAvailable", alter: "غير متاح") : value
        }
    }

    /// Normalizes raw transaction IDs or command IDs into a clean, professional receipt ID.
    ///
    /// Examples:
    /// - `"pos_fa980a6c9f75c4aa4f9b75090219ef1521af7788"` -> `"PP-POS-FA980A6C9F"`
    /// - `"PPPOS-20260903042712AB34EF"` -> `"PP-POS-0903-AB34EF"`
    /// - `"POS12322"` -> `"PP-POS-12322"`
    /// - `"POS-12322"` -> `"PP-POS-12322"`
    /// - `"PP-POS-AGSHBG1221"` -> `"PP-POS-AGSHBG1221"`
    /// - `"9B1DE264-742F-4A97-BF38-6D61053E5C8D"` -> `"PP-POS-9B1DE26474"`
    nonisolated static func receiptID(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        // 1. Already in PP-POS- format
        if trimmed.uppercased().hasPrefix("PP-POS-") {
            let suffix = trimmed.dropFirst(7).uppercased()
            return "PP-POS-\(suffix)"
        }

        // 2. Starts with PPPOS- (e.g. PPPOS-20260903042712AB34EF)
        if trimmed.uppercased().hasPrefix("PPPOS-") {
            let body = String(trimmed.dropFirst(6)).uppercased()
            if body.count >= 14, body.prefix(14).allSatisfy({ $0.isNumber }) {
                let monthDay = body.dropFirst(4).prefix(4)
                let entropy = body.dropFirst(14)
                if !entropy.isEmpty {
                    return "PP-POS-\(monthDay)-\(entropy.prefix(6))"
                } else {
                    let time = body.dropFirst(8).prefix(4)
                    return "PP-POS-\(monthDay)-\(time)"
                }
            }
            let clean = body.replacingOccurrences(of: "[^A-Z0-9]", with: "", options: .regularExpression)
            return "PP-POS-\(clean.prefix(10))"
        }

        // 3. Starts with pos_ or POS_ (e.g. pos_fa980a6c9f75c4aa4f9b75090219ef1521af7788)
        if trimmed.lowercased().hasPrefix("pos_") {
            let body = String(trimmed.dropFirst(4)).uppercased()
            let clean = body.replacingOccurrences(of: "[^A-Z0-9]", with: "", options: .regularExpression)
            return "PP-POS-\(clean.prefix(10))"
        }

        // 4. Starts with POS (e.g. POS12322 or POS-12322)
        if trimmed.uppercased().hasPrefix("POS") {
            var body = String(trimmed.dropFirst(3))
            while body.hasPrefix("-") || body.hasPrefix("_") {
                body = String(body.dropFirst())
            }
            let clean = body.uppercased().replacingOccurrences(of: "[^A-Z0-9]", with: "", options: .regularExpression)
            return "PP-POS-\(clean.prefix(10))"
        }

        // 5. General fallback: strip non-alphanumeric, uppercase, format with PP-POS- prefix
        let clean = trimmed.uppercased().replacingOccurrences(of: "[^A-Z0-9]", with: "", options: .regularExpression)
        if clean.count >= 6 {
            return "PP-POS-\(clean.prefix(10))"
        }
        return "PP-POS-\(clean)"
    }

    /// Intelligently formats variant strings (e.g. "أزرق", "M", "2 كجم", "اللون: أزرق • المقاس: M")
    /// into professional, crystal-clear labeled attributes for receipt and dossier presentation.
    nonisolated static func smartVariantOptionDisplay(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }

        // If it already contains a colon (e.g. "اللون: ..." or "Color: ..."), it is already smart-formatted.
        if raw.contains(":") {
            return raw
        }

        let isAr = Language.isRTL()

        // If it contains composite delimiters (" • " or " / " or ", "), process each component
        let delimiters = [" • ", " / ", ", "]
        for delim in delimiters {
            if raw.contains(delim) {
                let parts = raw.components(separatedBy: delim)
                let resolved = parts.compactMap { part -> String? in
                    let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return nil }
                    return smartVariantOptionDisplay(trimmed)
                }
                if !resolved.isEmpty {
                    return resolved.joined(separator: " • ")
                }
            }
        }

        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = trimmed.lowercased()
        let upper = trimmed.uppercased()

        // Suppress internal catalog identifiers and hashes
        if lowered.contains("catalog_") || lowered.hasPrefix("catalog") {
            return nil
        }

        // 1. Size detection
        let sizeCodes = ["XXS", "XS", "S", "M", "L", "XL", "2XL", "XXL", "3XL", "XXXL", "4XL", "XXXXL", "FREE", "FREE SIZE"]
        if sizeCodes.contains(upper) || lowered == "صغير جدا" || lowered == "صغير جداً" || lowered == "صغير" || lowered == "وسط" || lowered == "متوسط" || lowered == "كبير" || lowered == "كبير جدا" || lowered == "كبير جداً" {
            let sizePrefix = isAr ? "المقاس" : "Size"
            let formattedVal = PetAccessory.formatStandardSize(trimmed)
            return "\(sizePrefix): \(formattedVal.isEmpty ? trimmed : formattedVal)"
        }

        // 2. Weight detection (e.g. "2 كجم", "500g", "1.5 kg", "2.5kg", "250 جم")
        let weightPattern = #"^([0-9]+(\.[0-9]+)?)\s*(كجم|كغ|جم|غ|kg|g|gm|gram|grams|kgm)?$"#
        if lowered.range(of: weightPattern, options: .regularExpression) != nil {
            let weightPrefix = isAr ? "الوزن" : "Weight"
            return "\(weightPrefix): \(trimmed)"
        }

        // 3. Known color names
        let arabicColors: [String: String] = [
            "أزرق": "أزرق", "ازرق": "أزرق", "أحمر": "أحمر", "احمر": "أحمر",
            "أخضر": "أخضر", "اخضر": "أخضر", "أصفر": "أصفر", "اصفر": "أصفر",
            "أسود": "أسود", "اسود": "أسود", "أبيض": "أبيض", "ابيض": "أبيض",
            "وردي": "وردي", "زهري": "وردي", "بنفسجي": "بنفسجي", "برتقالي": "برتقالي",
            "بني": "بني", "رمادي": "رمادي", "كحلي": "كحلي", "بيج": "بيج",
            "ذهبي": "ذهبي", "فضي": "فضي", "سماوي": "سماوي", "عنابي": "عنابي"
        ]
        let englishColors: [String: String] = [
            "blue": "Blue", "red": "Red", "green": "Green", "yellow": "Yellow",
            "black": "Black", "white": "White", "pink": "Pink", "purple": "Purple",
            "orange": "Orange", "brown": "Brown", "gray": "Gray", "grey": "Grey",
            "navy": "Navy", "beige": "Beige", "gold": "Gold", "silver": "Silver",
            "cyan": "Cyan", "maroon": "Maroon", "teal": "Teal"
        ]

        if let arColor = arabicColors[lowered] {
            let colorPrefix = isAr ? "اللون" : "Color"
            let dispColor = isAr ? arColor : (englishColors[lowered] ?? arColor)
            return "\(colorPrefix): \(dispColor)"
        }
        if let enColor = englishColors[lowered] {
            let colorPrefix = isAr ? "اللون" : "Color"
            return "\(colorPrefix): \(enColor)"
        }

        // 4. Default prefix with localized Option
        let optionPrefix = isAr ? "الخيار" : "Option"
        return "\(optionPrefix): \(trimmed)"
    }
}

extension PPPOSReceipt {
    @MainActor
    var formattedReceiptID: String {
        POSReceiptFormat.receiptID(receiptID)
    }
}

// MARK: - PDF

enum POSReceiptExportError: Error {
    case emptyDocument
}

@MainActor
enum POSReceiptPDFExporter {
    static func pdfData(for receipt: POSCompletedReceipt) throws -> Data {
        let receiptWidth: CGFloat = 340.0
        let margin: CGFloat = 20.0
        let contentWidth = receiptWidth - (margin * 2)
        let rtl = Language.isRTL()

        // Fonts
        let brandFont = UIFont(name: "Beiruti-Bold", size: 20) ?? UIFont.boldSystemFont(ofSize: 20)
        let titleFont = UIFont(name: "Beiruti-Medium", size: 13) ?? UIFont.systemFont(ofSize: 13, weight: .medium)
        let headerFont = UIFont(name: "Beiruti-Bold", size: 13) ?? UIFont.boldSystemFont(ofSize: 13)
        let bodyFont = UIFont(name: "Beiruti-Regular", size: 11.5) ?? UIFont.systemFont(ofSize: 11.5)
        let boldBodyFont = UIFont(name: "Beiruti-Bold", size: 11.5) ?? UIFont.boldSystemFont(ofSize: 11.5)
        let totalTitleFont = UIFont(name: "Beiruti-Bold", size: 16) ?? UIFont.boldSystemFont(ofSize: 16)
        let totalAmountFont = UIFont(name: "Beiruti-Bold", size: 20) ?? UIFont.boldSystemFont(ofSize: 20)
        let footerFont = UIFont(name: "Beiruti-Medium", size: 11) ?? UIFont.systemFont(ofSize: 11, weight: .medium)
        let boldMicroFont = UIFont(name: "Beiruti-Bold", size: 9.5) ?? UIFont.boldSystemFont(ofSize: 9.5)
        let microFont = UIFont(name: "Beiruti-Regular", size: 8.5) ?? UIFont.systemFont(ofSize: 8.5)

        // Colors
        let primaryColor = UIColor(red: 0.49, green: 0.06, blue: 0.20, alpha: 1.0)
        let textColor = UIColor(red: 0.12, green: 0.10, blue: 0.11, alpha: 1.0)
        let secondaryColor = UIColor(red: 0.46, green: 0.42, blue: 0.44, alpha: 1.0)
        let lineColor = UIColor(red: 0.88, green: 0.84, blue: 0.86, alpha: 1.0)

        // Paragraph styles
        let centerStyle = NSMutableParagraphStyle()
        centerStyle.alignment = .center
        centerStyle.baseWritingDirection = rtl ? .rightToLeft : .leftToRight

        let leadingStyle = NSMutableParagraphStyle()
        leadingStyle.alignment = rtl ? .right : .left
        leadingStyle.baseWritingDirection = rtl ? .rightToLeft : .leftToRight

        let trailingStyle = NSMutableParagraphStyle()
        trailingStyle.alignment = rtl ? .left : .right
        trailingStyle.baseWritingDirection = rtl ? .rightToLeft : .leftToRight

        let agreementStyle = NSMutableParagraphStyle()
        agreementStyle.alignment = receipt.creditSummary?.agreement.locale == "ar" ? .right : .left
        agreementStyle.baseWritingDirection = receipt.creditSummary?.agreement.locale == "ar" ? .rightToLeft : .leftToRight
        let agreementAttributes: [NSAttributedString.Key: Any] = [.font: bodyFont, .foregroundColor: textColor, .paragraphStyle: agreementStyle]
        let agreementText = receipt.creditSummary.map { Language.get("POS_Credit_AtSale", alter: nil) + "\n" + $0.wording } ?? ""
        let agreementHeight = agreementText.isEmpty ? 0 : ceil((agreementText as NSString).boundingRect(
            with: CGSize(width: contentWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: agreementAttributes, context: nil).height) + 8

        // Measure dynamic height
        var dynamicHeight: CGFloat = margin

        // Logo
        let logoImage = UIImage(named: "LogoV5") ?? UIImage(named: "AD_LOGO")
        if logoImage != nil {
            dynamicHeight += 50.0 + 8.0
        }

        // Brand + Subtitle + Refund badge
        dynamicHeight += 26.0 + 18.0 + 12.0
        if receipt.isRefunded {
            dynamicHeight += 22.0 + 16.0
        }

        // Metadata rows
        var metadataRowCount = 4
        if receipt.isRefunded {
            if receipt.refundedAt != nil { metadataRowCount += 1 }
            if let reason = receipt.refundReason, !reason.isEmpty { metadataRowCount += 1 }
            if let by = receipt.refundedBy, !by.isEmpty { metadataRowCount += 1 }
        }
        dynamicHeight += (CGFloat(metadataRowCount) * 18.0) + 12.0

        // Items Header
        dynamicHeight += 20.0

        // Items
        for line in receipt.lines {
            var itemTextHeight: CGFloat = 22.0
            if line.variantOptionFormatted != nil {
                itemTextHeight += 14.0
            }
            if !line.subSubKindFormatted.isEmpty {
                itemTextHeight += 14.0
            }
            if !line.ringTags.isEmpty {
                itemTextHeight += 14.0
            }
            if line.refundedQuantity > 0 {
                itemTextHeight += 14.0
            }
            dynamicHeight += itemTextHeight + 4.0
        }
        dynamicHeight += 12.0

        // Totals
        var totalRowCount = 2
        if receipt.discount > 0 { totalRowCount += 1 }
        if receipt.tax > 0 { totalRowCount += 1 }
        if receipt.isRefunded { totalRowCount += 2 }
        if receipt.paymentMethod.lowercased() == "cash" { totalRowCount += 2 }
        if receipt.creditSummary != nil { totalRowCount += 3 }
        dynamicHeight += CGFloat(totalRowCount - 1) * 18.0 + 30.0 + 12.0
        dynamicHeight += agreementHeight

        // Customer details if present
        if !receipt.customerName.isEmpty || !receipt.customerPhone.isEmpty || !receipt.note.isEmpty {
            dynamicHeight += 50.0
        }

        // Footer
        dynamicHeight += 22.0 + 32.0 + 16.0 + margin

        let totalPageHeight = max(dynamicHeight, 350.0)
        let pageBounds = CGRect(x: 0, y: 0, width: receiptWidth, height: totalPageHeight)

        let pdfTitle = receipt.isRefunded
            ? (receipt.isFullyRefunded
                ? "\(Language.get("POS_Receipt_Refund_Title_Full", alter: "إيصال استرداد مالي (كامل)")) #\(receipt.formattedReceiptID)"
                : "\(Language.get("POS_Receipt_Refund_Title_Partial", alter: "إيصال استرداد مالي (جزئي)")) #\(receipt.formattedReceiptID)")
            : "\(Language.get("POS_Receipt_Title", alter: "إيصال بيع")) #\(receipt.formattedReceiptID)"

        let rendererFormat = UIGraphicsPDFRendererFormat()
        rendererFormat.documentInfo = [
            kCGPDFContextCreator as String: "Pure Pets Admin",
            kCGPDFContextTitle as String: pdfTitle
        ]

        let pdfRenderer = UIGraphicsPDFRenderer(bounds: pageBounds, format: rendererFormat)

        let data = pdfRenderer.pdfData { context in
            let w = receiptWidth
            let m = margin
            let cw = contentWidth

            context.beginPage()
            let cgContext = context.cgContext

            // White background
            cgContext.setFillColor(UIColor.white.cgColor)
            cgContext.fill(pageBounds)

            var currentY: CGFloat = m

            // 1. Draw Logo
            if let logo = logoImage {
                let logoSize: CGFloat = 48.0
                let logoRect = CGRect(x: (w - logoSize) / 2.0, y: currentY, width: logoSize, height: logoSize)
                logo.draw(in: logoRect)
                currentY += logoSize + 8.0
            }

            // 2. Brand Name
            let brandString = Language.isRTL() ? "بيور بتس" : "PURE PETS"
            let brandAttr: [NSAttributedString.Key: Any] = [
                .font: brandFont,
                .foregroundColor: textColor,
                .paragraphStyle: centerStyle
            ]
            let brandRect = CGRect(x: m, y: currentY, width: cw, height: 24.0)
            brandString.draw(in: brandRect, withAttributes: brandAttr)
            currentY += 24.0

            // 3. Title & Refund Stamp
            let titleString = receipt.isRefunded
                ? (receipt.isFullyRefunded
                    ? Language.get("POS_Receipt_Refund_Title_Full", alter: "إيصال استرداد مالي (كامل)")
                    : Language.get("POS_Receipt_Refund_Title_Partial", alter: "إيصال استرداد مالي (جزئي)"))
                : Language.get("POS_Receipt_Title", alter: "إيصال بيع")

            let titleColor = receipt.isRefunded ? primaryColor : secondaryColor
            let titleAttr: [NSAttributedString.Key: Any] = [
                .font: titleFont,
                .foregroundColor: titleColor,
                .paragraphStyle: centerStyle
            ]
            let titleRect = CGRect(x: m, y: currentY, width: cw, height: 18.0)
            titleString.draw(in: titleRect, withAttributes: titleAttr)
            currentY += 20.0

            if receipt.isRefunded {
                let badgeText = receipt.isFullyRefunded
                    ? "[ \(Language.get("POS_Receipt_Badge_FullyRefunded", alter: "مسترد بالكامل")) ]"
                    : "[ \(Language.get("POS_Receipt_Badge_PartiallyRefunded", alter: "مسترد جزئياً")) ]"
                let badgeAttr: [NSAttributedString.Key: Any] = [
                    .font: boldBodyFont,
                    .foregroundColor: primaryColor,
                    .paragraphStyle: centerStyle
                ]
                let badgeRect = CGRect(x: m, y: currentY, width: cw, height: 16.0)
                badgeText.draw(in: badgeRect, withAttributes: badgeAttr)
                currentY += 18.0
            } else {
                currentY += 2.0
            }

            // Helper to draw dashed line
            func drawDashedSeparator(y: CGFloat) {
                cgContext.saveGState()
                cgContext.setStrokeColor(lineColor.cgColor)
                cgContext.setLineWidth(0.8)
                let dashes: [CGFloat] = [4.0, 3.0]
                cgContext.setLineDash(phase: 0, lengths: dashes)
                cgContext.move(to: CGPoint(x: m, y: y))
                cgContext.addLine(to: CGPoint(x: w - m, y: y))
                cgContext.strokePath()
                cgContext.restoreGState()
            }

            // Helper to draw solid line
            func drawSolidSeparator(y: CGFloat) {
                cgContext.saveGState()
                cgContext.setStrokeColor(lineColor.cgColor)
                cgContext.setLineWidth(0.5)
                cgContext.move(to: CGPoint(x: m, y: y))
                cgContext.addLine(to: CGPoint(x: w - m, y: y))
                cgContext.strokePath()
                cgContext.restoreGState()
            }

            // Helper to draw key-value row
            func drawRow(
                label: String,
                value: String,
                labelFont: UIFont? = nil,
                valueFont: UIFont? = nil,
                labelColor: UIColor? = nil,
                valueColor: UIColor? = nil,
                y: CGFloat,
                height: CGFloat = 16.0
            ) {
                let actualLabelFont = labelFont ?? bodyFont
                let actualValueFont = valueFont ?? boldBodyFont
                let actualLabelColor = labelColor ?? secondaryColor
                let actualValueColor = valueColor ?? textColor

                let halfWidth = cw * 0.52
                let valWidth = cw * 0.48

                let labelAttr: [NSAttributedString.Key: Any] = [
                    .font: actualLabelFont,
                    .foregroundColor: actualLabelColor,
                    .paragraphStyle: leadingStyle
                ]
                let valAttr: [NSAttributedString.Key: Any] = [
                    .font: actualValueFont,
                    .foregroundColor: actualValueColor,
                    .paragraphStyle: trailingStyle
                ]

                if rtl {
                    let labelRect = CGRect(x: w - m - halfWidth, y: y, width: halfWidth, height: height)
                    let valRect = CGRect(x: m, y: y, width: valWidth, height: height)
                    label.draw(in: labelRect, withAttributes: labelAttr)
                    value.draw(in: valRect, withAttributes: valAttr)
                } else {
                    let labelRect = CGRect(x: m, y: y, width: halfWidth, height: height)
                    let valRect = CGRect(x: m + halfWidth, y: y, width: valWidth, height: height)
                    label.draw(in: labelRect, withAttributes: labelAttr)
                    value.draw(in: valRect, withAttributes: valAttr)
                }
            }

            // 4. Metadata rows
            drawRow(label: Language.get("POS_Receipt_Transaction", alter: "رقم المعاملة"), value: receipt.formattedReceiptID, y: currentY)
            currentY += 16.0
            drawRow(label: Language.get("POS_Receipt_Date", alter: "التاريخ"), value: POSReceiptFormat.date(receipt.createdAt), y: currentY)
            currentY += 16.0
            if receipt.isRefunded, let refDate = receipt.refundedAt {
                drawRow(label: Language.get("POS_Receipt_RefundDate", alter: "تاريخ الاسترداد"), value: POSReceiptFormat.date(refDate), y: currentY)
                currentY += 16.0
            }
            drawRow(label: Language.get("POS_Receipt_Payment", alter: "طريقة الدفع"), value: POSReceiptFormat.paymentMethod(receipt.paymentMethod), y: currentY)
            currentY += 16.0
            let statusText = receipt.isFullyRefunded
                ? Language.get("POS_Status_Refunded", alter: "مستردة بالكامل")
                : (receipt.isPartiallyRefunded ? Language.get("POS_Status_PartiallyRefunded", alter: "مستردة جزئياً") : Language.get("POS_Receipt_Completed", alter: "مكتملة"))
            drawRow(label: Language.get("POS_Receipt_Status", alter: "الحالة"), value: statusText, y: currentY)
            currentY += 16.0
            if receipt.isRefunded, let reason = receipt.refundReason, !reason.isEmpty {
                drawRow(label: Language.get("POS_Receipt_RefundReason", alter: "سبب الاسترداد"), value: reason, y: currentY)
                currentY += 16.0
            }
            if receipt.isRefunded, let by = receipt.refundedBy, !by.isEmpty {
                drawRow(label: Language.get("POS_Receipt_RefundedBy", alter: "المسؤول عن الاسترداد"), value: by, y: currentY)
                currentY += 16.0
            }
            currentY += 4.0

            drawDashedSeparator(y: currentY)
            currentY += 8.0

            // 5. Items Header
            let itemsHeader = Language.get("POS_Receipt_Items", alter: "العناصر")
            let itemsHeaderAttr: [NSAttributedString.Key: Any] = [
                .font: headerFont,
                .foregroundColor: secondaryColor,
                .paragraphStyle: leadingStyle
            ]
            itemsHeader.draw(in: CGRect(x: m, y: currentY, width: cw, height: 16.0), withAttributes: itemsHeaderAttr)
            currentY += 18.0

            // 6. Items list
            for line in receipt.lines {
                let qtyStr = "\(POSReceiptFormat.quantity(line.quantity))×"
                let priceStr = POSReceiptFormat.currency(line.lineTotal, code: receipt.currency)

                let qtyWidth: CGFloat = max(24, ceil((qtyStr as NSString).size(withAttributes: [.font: boldBodyFont]).width) + 2)
                let priceWidth: CGFloat = 75.0
                let nameWidth = cw - qtyWidth - priceWidth - 8.0

                let qtyAttr: [NSAttributedString.Key: Any] = [
                    .font: boldBodyFont,
                    .foregroundColor: primaryColor,
                    .paragraphStyle: leadingStyle
                ]
                let nameAttr: [NSAttributedString.Key: Any] = [
                    .font: boldBodyFont,
                    .foregroundColor: textColor,
                    .paragraphStyle: leadingStyle
                ]
                let priceAttr: [NSAttributedString.Key: Any] = [
                    .font: boldBodyFont,
                    .foregroundColor: textColor,
                    .paragraphStyle: trailingStyle
                ]

                if rtl {
                    qtyStr.draw(in: CGRect(x: w - m - qtyWidth, y: currentY, width: qtyWidth, height: 16.0), withAttributes: qtyAttr)
                    line.name.draw(in: CGRect(x: m + priceWidth + 4.0, y: currentY, width: nameWidth, height: 16.0), withAttributes: nameAttr)
                    priceStr.draw(in: CGRect(x: m, y: currentY, width: priceWidth, height: 16.0), withAttributes: priceAttr)
                } else {
                    qtyStr.draw(in: CGRect(x: m, y: currentY, width: qtyWidth, height: 16.0), withAttributes: qtyAttr)
                    line.name.draw(in: CGRect(x: m + qtyWidth + 4.0, y: currentY, width: nameWidth, height: 16.0), withAttributes: nameAttr)
                    priceStr.draw(in: CGRect(x: w - m - priceWidth, y: currentY, width: priceWidth, height: 16.0), withAttributes: priceAttr)
                }
                currentY += 16.0

                if let variant = line.variantOptionFormatted {
                    let variantAttr: [NSAttributedString.Key: Any] = [
                        .font: boldMicroFont,
                        .foregroundColor: primaryColor,
                        .paragraphStyle: leadingStyle
                    ]
                    let variantX = rtl ? (m + priceWidth + 4.0) : (m + qtyWidth + 4.0)
                    variant.draw(in: CGRect(x: variantX, y: currentY, width: nameWidth, height: 13.0), withAttributes: variantAttr)
                    currentY += 14.0
                }

                let subSubDesc = line.subSubKindFormatted
                if !subSubDesc.isEmpty {
                    let subSubAttr: [NSAttributedString.Key: Any] = [
                        .font: microFont,
                        .foregroundColor: primaryColor,
                        .paragraphStyle: leadingStyle
                    ]
                    let subSubX = rtl ? (m + priceWidth + 4.0) : (m + qtyWidth + 4.0)
                    subSubDesc.draw(in: CGRect(x: subSubX, y: currentY, width: nameWidth, height: 12.0), withAttributes: subSubAttr)
                    currentY += 14.0
                }

                if !line.ringTags.isEmpty {
                    let tagsStr = Language.get("POS_Receipt_Rings", alter: "الوسوم") + ": " + line.ringTags.joined(separator: ", ")
                    let tagAttr: [NSAttributedString.Key: Any] = [
                        .font: microFont,
                        .foregroundColor: secondaryColor,
                        .paragraphStyle: leadingStyle
                    ]
                    let tagX = rtl ? (m + priceWidth + 4.0) : (m + qtyWidth + 4.0)
                    tagsStr.draw(in: CGRect(x: tagX, y: currentY, width: nameWidth, height: 12.0), withAttributes: tagAttr)
                    currentY += 14.0
                }

                if line.refundedQuantity > 0 {
                    let refStr = "• " + String(format: Language.get("Proforma_ReceiptRefundedQuantity", alter: nil), POSReceiptFormat.quantity(line.refundedQuantity))
                    let refAttr: [NSAttributedString.Key: Any] = [
                        .font: microFont,
                        .foregroundColor: primaryColor,
                        .paragraphStyle: leadingStyle
                    ]
                    let refX = rtl ? (m + priceWidth + 4.0) : (m + qtyWidth + 4.0)
                    refStr.draw(in: CGRect(x: refX, y: currentY, width: nameWidth, height: 12.0), withAttributes: refAttr)
                    currentY += 14.0
                }
                currentY += 2.0
            }

            currentY += 4.0
            drawDashedSeparator(y: currentY)
            currentY += 8.0

            // 7. Totals
            drawRow(label: Language.get("POS_Receipt_Subtotal", alter: "المجموع الفرعي"), value: POSReceiptFormat.currency(receipt.subtotal, code: receipt.currency), y: currentY)
            currentY += 16.0

            if receipt.discount > 0 {
                drawRow(label: Language.get("POS_Receipt_Discount", alter: "الخصم"), value: "−" + POSReceiptFormat.currency(receipt.discount, code: receipt.currency), valueColor: primaryColor, y: currentY)
                currentY += 16.0
            }
            if receipt.deliveryFee > 0 {
                drawRow(label: Language.get("POS_Receipt_DeliveryFee", alter: "رسوم التوصيل"), value: "+" + POSReceiptFormat.currency(receipt.deliveryFee, code: receipt.currency), y: currentY)
                currentY += 16.0
            }
            if receipt.tax > 0 {
                drawRow(label: Language.get("Proforma_ReceiptTax", alter: nil), value: POSReceiptFormat.currency(receipt.tax, code: receipt.currency), y: currentY)
                currentY += 16.0
            }

            if receipt.isRefunded {
                drawRow(label: Language.get("POS_Receipt_OriginalTotal", alter: "إجمالي المعاملة الأصلية"), value: POSReceiptFormat.currency(receipt.total, code: receipt.currency), y: currentY)
                currentY += 16.0

                drawRow(label: Language.get("POS_Receipt_RefundedAmount", alter: "المبلغ المسترد"), value: "−" + POSReceiptFormat.currency(receipt.refundedAmount, code: receipt.currency), valueColor: primaryColor, y: currentY)
                currentY += 16.0

                // Net After Refund (Large & Maroon)
                let netLabel = Language.get("POS_Receipt_NetAfterRefund", alter: "الصافي بعد الاسترداد")
                let netVal = POSReceiptFormat.currency(receipt.netAfterRefund, code: receipt.currency)

                let netLabelAttr: [NSAttributedString.Key: Any] = [
                    .font: totalTitleFont,
                    .foregroundColor: textColor,
                    .paragraphStyle: leadingStyle
                ]
                let netValAttr: [NSAttributedString.Key: Any] = [
                    .font: totalAmountFont,
                    .foregroundColor: primaryColor,
                    .paragraphStyle: trailingStyle
                ]

                let grandHalf = cw * 0.45
                let grandValW = cw * 0.55
                if rtl {
                    netLabel.draw(in: CGRect(x: w - m - grandHalf, y: currentY, width: grandHalf, height: 26.0), withAttributes: netLabelAttr)
                    netVal.draw(in: CGRect(x: m, y: currentY, width: grandValW, height: 26.0), withAttributes: netValAttr)
                } else {
                    netLabel.draw(in: CGRect(x: m, y: currentY, width: grandHalf, height: 26.0), withAttributes: netLabelAttr)
                    netVal.draw(in: CGRect(x: m + grandHalf, y: currentY, width: grandValW, height: 26.0), withAttributes: netValAttr)
                }
                currentY += 26.0
            } else {
                // Grand Total (Large & Maroon)
                let grandLabel = Language.get("POS_Receipt_Total", alter: "الإجمالي")
                let grandVal = POSReceiptFormat.currency(receipt.total, code: receipt.currency)

                let grandLabelAttr: [NSAttributedString.Key: Any] = [
                    .font: totalTitleFont,
                    .foregroundColor: textColor,
                    .paragraphStyle: leadingStyle
                ]
                let grandValAttr: [NSAttributedString.Key: Any] = [
                    .font: totalAmountFont,
                    .foregroundColor: primaryColor,
                    .paragraphStyle: trailingStyle
                ]

                let grandHalf = cw * 0.4
                let grandValW = cw * 0.6
                if rtl {
                    grandLabel.draw(in: CGRect(x: w - m - grandHalf, y: currentY, width: grandHalf, height: 26.0), withAttributes: grandLabelAttr)
                    grandVal.draw(in: CGRect(x: m, y: currentY, width: grandValW, height: 26.0), withAttributes: grandValAttr)
                } else {
                    grandLabel.draw(in: CGRect(x: m, y: currentY, width: grandHalf, height: 26.0), withAttributes: grandLabelAttr)
                    grandVal.draw(in: CGRect(x: m + grandHalf, y: currentY, width: grandValW, height: 26.0), withAttributes: grandValAttr)
                }
                currentY += 26.0
            }

            if receipt.paymentMethod.lowercased() == "cash" {
                drawRow(label: Language.get("POS_Receipt_CashReceived", alter: "المبلغ المستلم"), value: POSReceiptFormat.currency(receipt.cashReceived, code: receipt.currency), y: currentY)
                currentY += 16.0
                drawRow(label: Language.get("POS_Receipt_ChangeDue", alter: "الباقي"), value: POSReceiptFormat.currency(receipt.changeDue, code: receipt.currency), y: currentY)
                currentY += 16.0
            }

            if let credit = receipt.creditSummary {
                for (key, amount) in [("POS_Credit_CollectedNow", credit.amountPaidMinor), ("POS_Credit_Pending", credit.pendingAmountMinor), ("POS_Credit_Remaining", credit.amountDueMinor)] {
                    drawRow(label: Language.get(key, alter: nil), value: POSReceiptFormat.currency(Double(amount) / 100, code: receipt.currency), y: currentY)
                    currentY += 18
                }
                (agreementText as NSString).draw(with: CGRect(x: m, y: currentY, width: cw, height: agreementHeight), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: agreementAttributes, context: nil)
                currentY += agreementHeight
            }

            // 8. Customer Details if present
            if !receipt.customerName.isEmpty || !receipt.customerPhone.isEmpty || !receipt.note.isEmpty {
                currentY += 4.0
                drawSolidSeparator(y: currentY)
                currentY += 8.0
                if !receipt.customerName.isEmpty {
                    drawRow(label: Language.get("POS_Receipt_Customer", alter: "العميل"), value: receipt.customerName, y: currentY)
                    currentY += 16.0
                }
                if !receipt.customerPhone.isEmpty {
                    drawRow(label: Language.get("POS_Receipt_Phone", alter: "الهاتف"), value: receipt.customerPhone, y: currentY)
                    currentY += 16.0
                }
                if !receipt.note.isEmpty {
                    let noteTitle = Language.get("POS_Receipt_Notes", alter: "ملاحظات") + ": " + receipt.note
                    let noteAttr: [NSAttributedString.Key: Any] = [
                        .font: microFont,
                        .foregroundColor: secondaryColor,
                        .paragraphStyle: leadingStyle
                    ]
                    noteTitle.draw(in: CGRect(x: m, y: currentY, width: cw, height: 24.0), withAttributes: noteAttr)
                    currentY += 20.0
                }
            }

            currentY += 10.0

            // 9. Thank You Note
            let thanksStr = Language.get("POS_Receipt_ThankYou", alter: "شكرًا لاختياركم بيوربيتس")
            let thanksAttr: [NSAttributedString.Key: Any] = [
                .font: footerFont,
                .foregroundColor: primaryColor,
                .paragraphStyle: centerStyle
            ]
            thanksStr.draw(in: CGRect(x: m, y: currentY, width: cw, height: 18.0), withAttributes: thanksAttr)
            currentY += 20.0

            // 10. Contact & Support Info
            let urlStr = "https://pure-pets.net"
            let contactAttr: [NSAttributedString.Key: Any] = [
                .font: microFont,
                .foregroundColor: secondaryColor,
                .paragraphStyle: centerStyle
            ]
            urlStr.draw(in: CGRect(x: m, y: currentY, width: cw, height: 12.0), withAttributes: contactAttr)
            currentY += 13.0

            let supportStr = "support@pure-pets.net  •  +974 5999 7720"
            supportStr.draw(in: CGRect(x: m, y: currentY, width: cw, height: 12.0), withAttributes: contactAttr)
            currentY += 16.0

            // 11. Footer Tx ID
            let txFooter = "#" + receipt.formattedReceiptID
            txFooter.draw(in: CGRect(x: m, y: currentY, width: cw, height: 14.0), withAttributes: contactAttr)
        }

        guard data.count > 0 else { throw POSReceiptExportError.emptyDocument }
        return data
    }

    static func temporaryPDF(for receipt: POSCompletedReceipt) throws -> URL {
        let safeID = receipt.formattedReceiptID.replacingOccurrences(
            of: "[^A-Za-z0-9_-]",
            with: "-",
            options: .regularExpression
        )
        let fileName = "PurePets-Receipt-\(safeID)-\(UUID().uuidString.prefix(6)).pdf"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        let data = try pdfData(for: receipt)
        try data.write(to: url, options: .atomic)
        return url
    }

    static func temporaryPDF(for rawReceipt: PPPOSReceipt) throws -> URL {
        let completed = POSCompletedReceipt(receipt: rawReceipt)
        return try temporaryPDF(for: completed)
    }

    static func pdfData(for rawReceipt: PPPOSReceipt) throws -> Data {
        let completed = POSCompletedReceipt(receipt: rawReceipt)
        return try pdfData(for: completed)
    }

    static func renderPDFPageToImage(pdfData: Data) -> UIImage? {
        guard let provider = CGDataProvider(data: pdfData as CFData),
              let document = CGPDFDocument(provider),
              let page = document.page(at: 1) else { return nil }
        let pageRect = page.getBoxRect(.mediaBox)
        let scale: CGFloat = 2.0
        let targetSize = CGSize(width: pageRect.width * scale, height: pageRect.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { ctx in
            UIColor.white.set()
            ctx.fill(CGRect(origin: .zero, size: targetSize))
            ctx.cgContext.scaleBy(x: scale, y: scale)
            ctx.cgContext.translateBy(x: 0.0, y: pageRect.height)
            ctx.cgContext.scaleBy(x: 1.0, y: -1.0)
            ctx.cgContext.drawPDFPage(page)
        }
    }
}

// MARK: - Native Print / Share

@MainActor
private enum POSReceiptPrintCoordinator {
    static func present(
        data: Data,
        receipt: POSCompletedReceipt,
        completion: @escaping (Error?) -> Void
    ) {
        guard UIPrintInteractionController.isPrintingAvailable else {
            completion(POSReceiptExportError.emptyDocument)
            return
        }

        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .general
        info.jobName = "\(Language.get("POS_Receipt_Title", alter: "إيصال بيع")) #\(receipt.formattedReceiptID)"
        controller.printInfo = info
        controller.printingItem = data

        guard let presenter = topViewController() else {
            completion(POSReceiptExportError.emptyDocument)
            return
        }
        if UIDevice.current.userInterfaceIdiom == .pad {
            controller.present(from: presenter.view.bounds, in: presenter.view, animated: true) { _, _, error in
                completion(error)
            }
        } else {
            controller.present(animated: true) { _, _, error in
                completion(error)
            }
        }
    }

    private static func topViewController(from root: UIViewController? = keyWindow?.rootViewController) -> UIViewController? {
        if let presented = root?.presentedViewController {
            return topViewController(from: presented)
        }
        if let navigation = root as? UINavigationController {
            return topViewController(from: navigation.visibleViewController)
        }
        if let tabs = root as? UITabBarController {
            return topViewController(from: tabs.selectedViewController)
        }
        return root
    }

    private static var keyWindow: UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
    }
}

private struct POSReceiptShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
