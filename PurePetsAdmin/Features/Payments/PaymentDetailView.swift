import SwiftUI

// MARK: - Admin Payment Detail View (NextGen V6 Reimagined)

/// Flagship native dossier for order management, payment settlement, customer profile,
/// and live operational commands in PurePets Admin.
struct AdminPaymentDetailView: View {
    let orderID: String
    let session: AdminSession?
    var onDismiss: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var viewModel: PaymentDetailViewModel
    @State private var copiedToastMessage: String? = nil
    @State private var toastTask: Task<Void, Never>? = nil
    @State private var selectingPickupStore = false
    @State private var selectedPickupBranchID: String? = nil
    @State private var adminActionNote = ""
    @State private var deliveryHandoff: AdminDeliveryOrderFocus?
    @State private var isShowingAllOrderItems = false

    init(orderID: String, session: AdminSession? = nil, onDismiss: (() -> Void)? = nil) {
        self.orderID = orderID
        self.session = session
        self.onDismiss = onDismiss
        _viewModel = StateObject(wrappedValue: PaymentDetailViewModel(orderID: orderID))
    }

    var body: some View {
        ZStack(alignment: .top) {
            // Ambient Atmospheric Background
            LinearGradient(
                colors: [
                    AdminSurface.background,
                    AdminSurface.primarySoft.opacity(0.14),
                    AdminSurface.background,
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                dossierHeader

                // Pin the slide button view itself directly at the bottom safe area,
                // keeping transient feedback above it and allowing scrolled content
                // to glide cleanly underneath with automatic bottom scroll clearance.
                ZStack(alignment: .bottom) {
                    detailContent

                    if let message = copiedToastMessage {
                        VStack {
                            Spacer()
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundColor(Color(UIColor.ppSuccess))
                                Text(message)
                                    .font(AdminType.subheadlineBold)
                                    .foregroundColor(.white)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .background(Color.black.opacity(0.85), in: Capsule(style: .continuous))
                            .shadow(color: Color.black.opacity(0.18), radius: 12, y: 4)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                            .padding(.bottom, AdminSpacing.base)
                        }
                        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: copiedToastMessage)
                        .zIndex(100)
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if let record = viewModel.record {
                        pinnedSlideAction(record)
                    }
                }
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .navigationBarHidden(true)
        .fullScreenCover(item: $deliveryHandoff, onDismiss: {
            viewModel.loadData()
        }) { focus in
            AdminDeliveryListView(initialOrderFocus: focus)
        }
        .onAppear {
            if viewModel.record == nil, !viewModel.isLoading {
                viewModel.loadData()
            }
        }
    }

    // MARK: - Screen States

    @ViewBuilder
    private var detailContent: some View {
        if let record = viewModel.record {
            orderContent(record)
        } else if viewModel.isLoading {
            loadingState
        } else {
            errorState(
                message: viewModel.errorMessage
                    ?? Language.get("PaymentMgmt_Error_UpdateOrder", alter: "")
            )
        }
    }

    private var loadingState: some View {
        VStack(spacing: AdminSpacing.base) {
            ZStack {
                Circle()
                    .fill(AdminSurface.primary.opacity(0.10))
                    .frame(width: 64, height: 64)
                ProgressView()
                    .scaleEffect(1.3)
                    .tint(AdminSurface.primary)
            }
            Text(Language.get("PaymentMgmt_Loading_PaymentDetails", alter: "جارٍ تحميل تفاصيل الطلب..."))
                .font(AdminType.headline)
                .foregroundColor(AdminSurface.primaryText)
            Text(Language.get("PaymentDetail_Loading_Source", alter: "مزامنة السجلات المباشرة مع الخادم"))
                .font(AdminType.subheadline)
                .foregroundColor(AdminSurface.secondaryText)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(AdminSpacing.xl)
        .accessibilityElement(children: .combine)
    }

    private func errorState(message: String) -> some View {
        VStack(spacing: AdminSpacing.base) {
            ZStack {
                Circle()
                    .fill(Color(UIColor.ppError).opacity(0.12))
                    .frame(width: 68, height: 68)
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 32, weight: .bold))
                    .foregroundColor(Color(UIColor.ppError))
                    .accessibilityHidden(true)
            }
            Text(Language.get("Error", alter: "حدث خطأ"))
                .font(AdminType.title3)
                .foregroundColor(AdminSurface.primaryText)
            Text(message)
                .font(AdminType.body)
                .foregroundColor(AdminSurface.secondaryText)
                .multilineTextAlignment(.center)
            Button {
                viewModel.loadData()
            } label: {
                Label(Language.get("Retry", alter: "إعادة المحاولة"), systemImage: "arrow.clockwise")
                    .font(AdminType.calloutBold)
                    .frame(minWidth: 140, minHeight: AdminTouchTarget.comfortable)
            }
            .buttonStyle(.borderedProminent)
            .tint(AdminSurface.primary)
            .clipShape(Capsule())
            .padding(.top, AdminSpacing.xs)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(AdminSpacing.xl)
    }

    // MARK: - Sovereign Navigation Bar

    private var dossierHeader: some View {
        AdminSovereignNavigationBar(
            title: Language.get("OrderDetails_Title", alter: "Order Details"),
            subtitle: Language.get("OrderDetails_Subtitle", alter: "Order and payment record"),
            statusDotColor: nil,
            onBack: closeScreen
        ) {
            Button {
                triggerHaptic()
                viewModel.loadData()
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(AdminSurface.surface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.8), lineWidth: 0.8)
                        )
                        .shadow(color: Color.black.opacity(0.04), radius: 6, x: 0, y: 2)
                    if viewModel.isBusy {
                        ProgressView().tint(AdminSurface.primary)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(AdminSurface.primaryText)
                    }
                }
                .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isBusy)
            .accessibilityLabel(Language.get("PaymentDetail_Refresh", alter: "تحديث"))
        }
    }

    private func closeScreen() {
        triggerHaptic()
        if let onDismiss {
            onDismiss()
        } else {
            dismiss()
            PPAdminNavigationFallback.popOrDismiss()
        }
    }

    // MARK: - Live Order Content

    private func orderContent(_ record: PPPaymentAdminRecord) -> some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(spacing: AdminSpacing.base) {
                briefingSection(record)

                if viewModel.isPerformingAction || viewModel.officialActionInFlight {
                    PaymentDetailFeedbackBanner(
                        message: Language.get("PaymentMgmt_Loading_OrderUpdate", alter: "جارٍ تنفيذ العملية وتحديث السجل..."),
                        tint: AdminSurface.primary,
                        symbol: "arrow.triangle.2.circlepath",
                        showsProgress: true
                    )
                } else if viewModel.isLoading {
                    PaymentDetailFeedbackBanner(
                        message: Language.get("PaymentMgmt_Loading_PaymentDetails", alter: "جارٍ مزامنة تفاصيل الطلب..."),
                        tint: AdminSurface.primary,
                        symbol: "arrow.clockwise",
                        showsProgress: true
                    )
                } else if let error = viewModel.errorMessage {
                    PaymentDetailFeedbackBanner(
                        message: error,
                        tint: Color(UIColor.ppError),
                        symbol: "exclamationmark.triangle.fill",
                        actionTitle: Language.get("Retry", alter: "إعادة المحاولة"),
                        action: { viewModel.loadData() }
                    )
                } else if let success = viewModel.lastSuccessMessage {
                    PaymentDetailFeedbackBanner(
                        message: success,
                        tint: Color(UIColor.ppSuccess),
                        symbol: "checkmark.circle.fill"
                    )
                }

                actionsSection(record)
                overviewSection(record)
                customerSection(record)
                paymentSection(record)
            }
            .padding(.horizontal, AdminSpacing.screenMargin)
            .padding(.top, AdminSpacing.xs)
            .padding(.bottom, AdminSpacing.xxl + 20)
        }
        .refreshable { viewModel.loadData() }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: - 1. Executive Decision Apex (Crown Briefing Chamber)

    private func briefingSection(_ record: PPPaymentAdminRecord) -> some View {
        let status = statusPresentation(for: record)
        let reference = record.displayOrderReference() as String? ?? orderID
        let items = record.items as? [[String: Any]] ?? []
        let visibleItems = isShowingAllOrderItems ? items : Array(items.prefix(2))
        let itemCount = String.localizedStringWithFormat(
            Language.get("OrderDetails_Items_Count", alter: "%d items"),
            items.count
        )
        let orderReferenceView = orderReferenceControl(reference)
        let orderStatusView = receiptStatus(status)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Language.get("PaymentMgmt_Field_OrderStatus", alter: "Order status"))
            .accessibilityValue(status.title)
        let totalView = VStack(alignment: .leading, spacing: 2) {
            Text(Language.get("PaymentMgmt_Field_Total", alter: "Total"))
                .font(AdminType.caption)
                .foregroundStyle(AdminSurface.secondaryText)

            Text(formatCurrency(record.totalAmount, currency: record.currency as String?))
                .font(.custom("Beiruti-Bold", size: 22, relativeTo: .title2))
                .monospacedDigit()
                .foregroundStyle(AdminSurface.primaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        let methodView = receiptMethod(record)

        return VStack(alignment: .leading, spacing: 10) {
            // Identity leads. Stack only when the available width or text size requires it.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 10) {
                    orderReferenceView
                    Spacer(minLength: 6)
                    orderStatusView
                }

                VStack(alignment: .leading, spacing: 6) {
                    orderReferenceView
                    orderStatusView
                }
            }

            Divider().overlay(AdminSurface.hairline.opacity(0.55))

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Language.get("OrderDetails_Items_Title", alter: "Items"))
                    .font(AdminType.subheadlineBold)
                    .foregroundStyle(AdminSurface.primaryText)

                Spacer(minLength: 4)

                Text(itemCount)
                    .font(AdminType.caption)
                    .foregroundStyle(AdminSurface.secondaryText)
                    .monospacedDigit()
            }

            if items.isEmpty {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: "bag.badge.minus")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(AdminSurface.secondaryText)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(Language.get("OrderDetails_Items_EmptyTitle", alter: "No items recorded"))
                            .font(AdminType.subheadlineBold)
                            .foregroundStyle(AdminSurface.primaryText)
                        Text(Language.get(
                            "OrderDetails_Items_EmptySubtitle",
                            alter: "This order has no saved line-item details."
                        ))
                        .font(AdminType.caption)
                        .foregroundStyle(AdminSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AdminSurface.control.opacity(0.55), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            } else {
                VStack(spacing: 6) {
                    ForEach(Array(visibleItems.enumerated()), id: \.offset) { index, item in
                        PaymentDetailItemRow(
                            name: orderItemDisplayName(item),
                            quantity: quantityText(item["quantity"] ?? item["qty"]),
                            imageURL: orderItemImageURL(item),
                            index: index + 1
                        )
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }

                if items.count > 2 {
                    let toggleTitle = isShowingAllOrderItems
                        ? Language.get("OrderDetails_Items_ShowFewer", alter: "Show fewer")
                        : String.localizedStringWithFormat(
                            Language.get("OrderDetails_Items_ShowAll", alter: "Show all items (%d)"),
                            items.count
                        )

                    Button {
                        withAnimation(AdminAnimation.motion(
                            AdminAnimation.disclosure,
                            reduceMotion: reduceMotion
                        )) {
                            isShowingAllOrderItems.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(toggleTitle)
                                .font(AdminType.captionBold)
                            Image(systemName: isShowingAllOrderItems ? "chevron.up" : "chevron.down")
                                .font(.system(size: 11, weight: .bold))
                                .accessibilityHidden(true)
                        }
                        .foregroundStyle(AdminSurface.primary)
                        .frame(maxWidth: .infinity, minHeight: AdminTouchTarget.minimum, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(Language.get(
                        "OrderDetails_Items_ToggleHint",
                        alter: "Expands or collapses the order item list."
                    ))
                    .accessibilityIdentifier("orderDetails.items.toggle")
                }
            }

            Divider().overlay(AdminSurface.hairline.opacity(0.55))

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 12) {
                    totalView
                    Spacer(minLength: 4)
                    methodView
                }

                VStack(alignment: .leading, spacing: 8) {
                    totalView
                    methodView
                }
            }

            // Keep this existing company-delivery handoff and its route untouched.
            if let focus = companyDeliveryFocus(for: record) {
                Divider().overlay(AdminSurface.hairline.opacity(0.55))

                VStack(alignment: .leading, spacing: AdminSpacing.xs) {
                    Text(Language.get("PaymentDetail_NextAction", alter: nil))
                        .font(AdminType.captionBold)
                        .foregroundStyle(AdminSurface.secondaryText)

                    PaymentDetailActionButton(
                        title: Language.get("PaymentDetail_ContinueCompanyDeliveries", alter: nil),
                        subtitle: Language.get("PaymentDetail_ContinueCompanyDeliveries_Subtitle", alter: nil),
                        symbol: "truck.box.fill",
                        tint: AdminSurface.primary,
                        isPrimary: true,
                        isBusy: viewModel.isBusy
                    ) {
                        guard !viewModel.isBusy,
                              companyDeliveryFocus(for: record) == focus else { return }
                        triggerHaptic()
                        deliveryHandoff = focus
                    }
                    .accessibilityIdentifier("paymentDetail.continueCompanyDeliveries")
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityIdentifier("orderDetails.hero")
    }

    private func orderItemDisplayName(_ item: [String: Any]) -> String {
        for key in ["name", "nameEn", "title", "productName"] {
            if let value = item[key] as? String {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        return valueOrUnavailable(item["id"] as? String ?? item["itemID"] as? String)
    }

    /// Checkout snapshots use imageURL. Legacy snapshots may still carry the
    /// original catalog image arrays; read them without fetching catalog records.
    private func orderItemImageURL(_ item: [String: Any]) -> String? {
        let directKeys = [
            "imageURL", "imageUrl", "image_url",
            "productImageURL", "productImageUrl",
            "thumbnailURL", "thumbnailUrl", "photoURL", "photoUrl"
        ]

        for key in directKeys {
            if let url = normalizedOrderImageURL(item[key]) { return url }
        }

        let collectionKeys = ["imageURLsArray", "imageURLs", "imagesURLs", "imageItems", "images"]
        let nestedKeys = ["url", "imageURL", "imageUrl", "src", "downloadURL"]

        for key in collectionKeys {
            guard let values = item[key] as? [Any] else { continue }
            for value in values {
                if let url = normalizedOrderImageURL(value) { return url }
                guard let image = value as? [String: Any] else { continue }
                for nestedKey in nestedKeys {
                    if let url = normalizedOrderImageURL(image[nestedKey]) { return url }
                }
            }
        }

        return nil
    }

    private func normalizedOrderImageURL(_ candidate: Any?) -> String? {
        let raw: String
        if let value = candidate as? String {
            raw = value
        } else if let value = candidate as? URL {
            raw = value.absoluteString
        } else {
            return nil
        }

        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let direct = URL(string: trimmed),
           let scheme = direct.scheme?.lowercased(),
           ["http", "https"].contains(scheme),
           direct.host != nil {
            return trimmed
        }

        let allowed = CharacterSet.urlQueryAllowed.union(.urlPathAllowed)
        guard let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: allowed),
              let url = URL(string: encoded),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              url.host != nil else {
            return nil
        }
        return encoded
    }

    private func orderReferenceControl(_ reference: String) -> some View {
        Button {
            copyToClipboard(
                text: reference,
                label: Language.get("PaymentMgmt_Field_OrderReference", alter: "Order number")
            )
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(Language.get("PaymentMgmt_Field_OrderReference", alter: "Order number"))
                    .font(AdminType.caption)
                    .foregroundStyle(AdminSurface.secondaryText)

                HStack(spacing: 7) {
                    Text(verbatim: "#\(reference)")
                        .font(AdminType.headline)
                        .monospacedDigit()
                        .foregroundStyle(AdminSurface.primaryText)
                        .environment(\.layoutDirection, .leftToRight)
                        .fixedSize(horizontal: false, vertical: true)

                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AdminSurface.primary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: AdminTouchTarget.minimum, alignment: .leading)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "\(Language.get("PaymentMgmt_Field_OrderReference", alter: "Order number")), \(reference)"
        )
        .accessibilityHint(Language.get("Copy", alter: "Copy"))
        .accessibilityIdentifier("orderDetails.copyOrderNumber")
    }

    private func receiptStatus(_ status: PaymentDetailStatusPresentation) -> some View {
        HStack(spacing: 6) {
            Circle().fill(status.tint).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(status.title).font(AdminType.captionBold).foregroundStyle(AdminSurface.primaryText)
        }.padding(8).background(status.tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
    }

    private func receiptMethod(_ record: PPPaymentAdminRecord) -> some View {
        Label(paymentMethodTitle(record), systemImage: paymentMethodIcon(record))
            .font(AdminType.captionBold).foregroundStyle(AdminSurface.primaryText)
            .padding(8).background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 9))
    }

    // MARK: - 2. Overview Section (Reimagined Bento Chrono Grid)

    private func overviewSection(_ record: PPPaymentAdminRecord) -> some View {
        return PaymentDetailSection(
            title: Language.get("PaymentMgmt_Section_Overview", alter: "Overview"),
            symbol: "doc.text.fill"
        ) {
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                spacing: 12
            ) {
                BentoInfoCard(
                    title: Language.get("PaymentMgmt_Field_Created", alter: "Created"),
                    value: formatDate(record.createdAt as Date?),
                    symbol: "calendar.badge.clock",
                    tint: Color(UIColor.ppInfo)
                )

                BentoInfoCard(
                    title: Language.get("PaymentMgmt_Field_Updated", alter: "Last updated"),
                    value: formatDate(record.updatedAt as Date?),
                    symbol: "arrow.triangle.2.circlepath.circle.fill",
                    tint: Color(UIColor.ppQuickActionCommunity)
                )
            }
        }
    }

    // MARK: - 3. Customer Section (VIP Passport Chamber)

    private func customerSection(_ record: PPPaymentAdminRecord) -> some View {
        let name = valueOrUnavailable(record.userDisplayName as String?)
        let email = valueOrUnavailable(record.userEmail as String?)
        let initials = userInitials(from: name)

        return PaymentDetailSection(
            title: Language.get("PaymentMgmt_Field_Customer", alter: "ملف العميل والاتصال"),
            symbol: "person.crop.circle.fill"
        ) {
            VStack(spacing: AdminSpacing.md) {
                HStack(alignment: .center, spacing: AdminSpacing.md) {
                    // Customer Initials Monogram Avatar
                    ZStack(alignment: .bottomTrailing) {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [AdminSurface.primary, AdminSurface.primary.opacity(0.8)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 54, height: 54)
                            .overlay(Circle().stroke(Color.white, lineWidth: 2))
                            .shadow(color: AdminSurface.primary.opacity(0.22), radius: 6, y: 2)

                        Text(initials)
                            .font(.custom("Beiruti-Bold", size: 20, relativeTo: .headline))
                            .foregroundColor(.white)

                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(Color(UIColor.ppSuccess))
                            .background(Color.white, in: Circle())
                            .offset(x: 2, y: 2)
                    }

                    // Customer Details
                    VStack(alignment: .leading, spacing: 3) {
                        Text(name)
                            .font(AdminType.headline)
                            .foregroundColor(AdminSurface.primaryText)
                            .lineLimit(1)

                        Text(email)
                            .font(AdminType.caption1)
                            .foregroundColor(AdminSurface.secondaryText)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 0)
                }

                // Customer Actions Bar
                HStack(spacing: AdminSpacing.sm) {
                    Button {
                        copyToClipboard(text: email, label: Language.get("PaymentMgmt_Field_Email", alter: "البريد الإلكتروني"))
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "doc.on.doc.fill")
                                .font(.system(size: 12, weight: .bold))
                            Text(Language.get("Copy", alter: "نسخ البريد"))
                                .font(AdminType.captionBold)
                        }
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .foregroundColor(AdminSurface.primary)
                        .background(AdminSurface.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(NextGenScaleButtonStyle())
                }
            }
        }
    }

    // MARK: - 4. Payments Section (Luxury Settlement Ledger)

    private func paymentSection(_ record: PPPaymentAdminRecord) -> some View {
        let payStatus = record.paymentStatus as String? ?? ""
        let verification = record.verificationStatus as String? ?? ""
        let txId = record.transactionId as String? ?? ""

        return PaymentDetailSection(
            title: Language.get("PaymentMgmt_Section_Payments", alter: "المدفوعات والتسوية المالية"),
            symbol: "creditcard.fill"
        ) {
            VStack(spacing: AdminSpacing.md) {
                // An old order without a saved fee is unknown, not free.
                DetailAttributeRow(
                    label: Language.get("PaymentMgmt_Field_RecordedDeliveryFee", alter: "رسوم التوصيل وقت الطلب"),
                    value: record.recordedDeliveryFee.map { formatCurrency($0.doubleValue, currency: record.currency as String?) }
                        ?? Language.get("PaymentMgmt_Field_RecordedDeliveryFeeUnavailable", alter: "رسوم التوصيل غير مسجلة لهذا الطلب"),
                    icon: "shippingbox.fill"
                )

                // Verification & Transaction Details (if available)
                if !payStatus.isEmpty || !verification.isEmpty || !txId.isEmpty {
                    VStack(spacing: 8) {
                        if !payStatus.isEmpty {
                            DetailAttributeRow(
                                label: Language.get("PaymentMgmt_Field_PaymentStatus", alter: "حالة الدفع"),
                                value: PPPaymentAdminDisplayTitleForOrderStatus(payStatus),
                                icon: "checkmark.seal"
                            )
                        }
                        if !verification.isEmpty {
                            DetailAttributeRow(
                                label: Language.get("PaymentMgmt_Field_Verification", alter: "التحقق والاعتماد"),
                                value: PPPaymentAdminDisplayTitleForVerificationStatus(verification),
                                icon: "shield.lefthalf.filled.badge.checkmark"
                            )
                        }
                        if !txId.isEmpty {
                            DetailAttributeRow(
                                label: Language.get("PaymentMgmt_Field_Transaction", alter: "رقم المعاملة"),
                                value: txId,
                                icon: "barcode.viewfinder",
                                onCopy: {
                                    copyToClipboard(text: txId, label: Language.get("PaymentMgmt_Field_Transaction", alter: "رقم المعاملة"))
                                }
                            )
                        }
                    }
                }
            }
        }
    }

    // MARK: - 5. Actions Section (Command Dock)

    private func actionsSection(_ record: PPPaymentAdminRecord) -> some View {
        PaymentDetailSection(
            title: record.fulfillmentVersion == 1
                ? Language.get("PaymentMgmt_OfficialFulfillment_Title", alter: "أوامر التنفيذ والشحن")
                : Language.get("PaymentMgmt_Section_AdminActions", alter: "إجراءات الإدارة والتنفيذ"),
            symbol: record.fulfillmentVersion == 1
                ? "shippingbox.and.arrow.backward"
                : "bolt.shield.fill"
        ) {
            if !canManagePayments {
                PaymentDetailInlineState(
                    title: Language.get("PaymentDetail_ReadOnly_Title", alter: "وضع العرض فقط"),
                    subtitle: Language.get("PaymentDetail_ReadOnly_Subtitle", alter: "لا يملك حساب الموظف صلاحية payments.manage لتنفيذ عمليات التغيير."),
                    symbol: "lock.shield.fill",
                    tint: Color(UIColor.ppWarning)
                )
            } else if record.fulfillmentVersion == 1 {
                officialActionsContent
            } else {
                legacyActionsContent(record)
            }
        }
    }

    @ViewBuilder
    private var officialActionsContent: some View {
        if viewModel.officialFulfillmentLoading {
            HStack(spacing: AdminSpacing.sm) {
                ProgressView().tint(AdminSurface.primary)
                Text(Language.get("PaymentMgmt_OfficialFulfillment_Loading", alter: "جارٍ تحميل إشارات التنفيذ..."))
                    .font(AdminType.subheadline)
                    .foregroundColor(AdminSurface.secondaryText)
            }
            .frame(maxWidth: .infinity, minHeight: AdminTouchTarget.comfortable, alignment: .center)
        } else if let error = viewModel.officialFulfillmentError {
            PaymentDetailInlineState(
                title: viewModel.officialFulfillmentErrorTitle ?? Language.get("PaymentMgmt_OfficialFulfillment_LoadFailed_Title", alter: "تعذر التحقق من سجل التنفيذ الرسمي"),
                subtitle: error,
                symbol: "exclamationmark.triangle.fill",
                tint: Color(UIColor.ppError),
                actionTitle: Language.get("Retry", alter: "إعادة المحاولة"),
                action: { viewModel.reloadOfficialFulfillment() }
            )
        } else if let fulfillment = viewModel.officialFulfillment {
            PaymentDetailFieldRow(
                label: Language.get("PaymentMgmt_Field_OrderStatus", alter: "حالة التنفيذ الحالية"),
                value: PPPaymentAdminDisplayTitleForOrderStatus(fulfillment.status)
            )
            if viewModel.officialActions.contains(where: { isForwardStatusAction($0) }) {
                actionNoteEditor
                Divider().background(AdminSurface.hairline)
            }
            ForEach(Array(viewModel.officialActions.enumerated()), id: \.element) { index, action in
                if isForwardStatusAction(action) {
                    if action == "request_delivery", selectedPickupBranchID != nil {
                        Button {
                            guard let currentFulfillment = viewModel.officialFulfillment else { return }
                            selectPickupStore(for: currentFulfillment)
                        } label: {
                            Label(
                                Language.get("PaymentMgmt_OfficialFulfillment_ChangePickupStore", alter: "Change pickup store"),
                                systemImage: "mappin.and.ellipse"
                            )
                            .font(AdminType.captionBold)
                            .foregroundStyle(AdminSurface.primary)
                            .frame(minHeight: AdminTouchTarget.minimum, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(viewModel.isBusy || selectingPickupStore)
                    }
                } else {
                    PaymentDetailActionButton(
                        title: officialActionTitle(action),
                        subtitle: Language.get(
                            "PaymentMgmt_OfficialFulfillment_Action_Subtitle",
                            alter: "تحديث الحالة المعتمدة لهذا الطلب"
                        ),
                        symbol: officialActionSymbol(action),
                        tint: officialActionColor(action),
                        isPrimary: index == 0 && action != "reject" && action != "cancel_request",
                        isBusy: viewModel.isBusy
                    ) {
                        requestOfficialButtonAction(action)
                    }
                }
            }
        } else {
            PaymentDetailInlineState(
                title: Language.get("PaymentMgmt_OfficialFulfillment_Missing_Title", alter: "يحتاج التنفيذ الرسمي إلى تهيئة"),
                subtitle: Language.get("PaymentMgmt_OfficialFulfillment_Missing_Subtitle", alter: "لا يوجد سجل تنفيذ رسمي مرتبط بهذا الطلب بعد. اختر الإجراء المعتمد التالي لإنشاء السجل الرسمي وتحديث الطلب بأمان."),
                symbol: "shippingbox.and.arrow.backward.fill",
                tint: Color(UIColor.ppWarning)
            )
            if viewModel.missingOfficialFulfillmentActions.contains(where: { isForwardStatusAction($0) }) {
                actionNoteEditor
                Divider().background(AdminSurface.hairline)
            }
            ForEach(Array(viewModel.missingOfficialFulfillmentActions.enumerated()), id: \.element) { index, action in
                if !isForwardStatusAction(action) {
                    PaymentDetailActionButton(
                        title: officialActionTitle(action),
                        subtitle: Language.get("PaymentMgmt_OfficialFulfillment_Initialize_Action_Subtitle", alter: "ينشئ سجل التنفيذ الرسمي ثم يطبق هذا الإجراء المعتمد."),
                        symbol: officialActionSymbol(action),
                        tint: officialActionColor(action),
                        isPrimary: index == 0 && action != "reject" && action != "cancel_request",
                        isBusy: viewModel.isBusy
                    ) {
                        requestOfficialInitializationButtonAction(action)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func legacyActionsContent(_ record: PPPaymentAdminRecord) -> some View {
        let actions = legacyActions(for: record)
        if actions.isEmpty {
            PaymentDetailInlineState(
                title: Language.get("PaymentDetail_NoAction_Title", alter: "لا توجد إجراءات متاحة"),
                subtitle: Language.get("PaymentDetail_NoAction_Subtitle", alter: "هذا الطلب وصل إلى حالته النهائية."),
                symbol: "checkmark.seal.fill",
                tint: Color(UIColor.ppSuccess)
            )
        } else {
            if actions.contains(where: { isForwardStatusAction($0) }) {
                actionNoteEditor
            }
            ForEach(Array(actions.enumerated()), id: \.element.id) { index, action in
                if !isForwardStatusAction(action) {
                    PaymentDetailActionButton(
                        title: action.title,
                        subtitle: action.subtitle,
                        symbol: action.symbol,
                        tint: action.tint,
                        isPrimary: index == 0 && !action.isDestructive,
                        isBusy: viewModel.isBusy
                    ) {
                        requestLegacyButtonAction(action)
                    }
                }
            }
        }
    }

    private func officialForwardStatusActions(for record: PPPaymentAdminRecord) -> [String] {
        guard record.fulfillmentVersion == 1,
              !viewModel.officialFulfillmentLoading,
              viewModel.officialFulfillmentError == nil
        else { return [] }

        let availableActions = viewModel.officialFulfillment == nil
            ? viewModel.missingOfficialFulfillmentActions
            : viewModel.officialActions
        return availableActions.filter { isForwardStatusAction($0) }
    }

    private func legacyForwardStatusActions(for record: PPPaymentAdminRecord) -> [PaymentDetailLegacyAction] {
        guard record.fulfillmentVersion != 1 else { return [] }
        return legacyActions(for: record).filter { isForwardStatusAction($0) }
    }

    /// Direct-pinned full-width slide action without a parent deck card or boxed footer.
    @ViewBuilder
    private func pinnedSlideAction(_ record: PPPaymentAdminRecord) -> some View {
        let officialActions = officialForwardStatusActions(for: record)
        let legacyActions = legacyForwardStatusActions(for: record)

        if canManagePayments && (!officialActions.isEmpty || !legacyActions.isEmpty) {
            VStack(spacing: AdminSpacing.sm) {
                if record.fulfillmentVersion == 1 {
                    ForEach(officialActions, id: \.self) { action in
                        AdminSlideActionButton(
                            actionID: "official-\(action)",
                            title: officialActionTitle(action),
                            subtitle: officialActionSubtitle(action),
                            symbol: officialActionSymbol(action),
                            tint: officialActionColor(action),
                            promptTextOverride: officialDeliveryPrompt(action, release: false),
                            releaseTextOverride: officialDeliveryPrompt(action, release: true),
                            accessibilityHintOverride: officialDeliveryAccessibilityHint(action),
                            isBusy: viewModel.isBusy || selectingPickupStore,
                            onSlideComplete: {
                                viewModel.officialFulfillment == nil
                                    ? requestOfficialInitializationAction(action)
                                    : requestOfficialAction(action)
                            }
                        )
                    }
                } else {
                    ForEach(legacyActions, id: \.id) { action in
                        AdminSlideActionButton(
                            actionID: "legacy-\(action.id)",
                            title: action.title,
                            subtitle: action.subtitle,
                            symbol: action.symbol,
                            tint: action.tint,
                            isBusy: viewModel.isBusy,
                            onSlideComplete: { requestLegacyAction(action) }
                        )
                    }
                }
            }
            .padding(.horizontal, AdminSpacing.md)
            .padding(.top, AdminSpacing.sm)
            .padding(.bottom, AdminSpacing.sm)
            .frame(maxWidth: .infinity)
            .background {
                LinearGradient(
                    stops: [
                        .init(color: AdminSurface.background.opacity(0), location: 0.0),
                        .init(color: AdminSurface.background.opacity(0.92), location: 0.38),
                        .init(color: AdminSurface.background, location: 1.0),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .accessibilityIdentifier("orderDetails.statusActionDock")
        }
    }

    private func legacyActions(for record: PPPaymentAdminRecord) -> [PaymentDetailLegacyAction] {
        var actions: [PaymentDetailLegacyAction] = []
        let rawStatus = record.rawStatus as String? ?? ""
        let paymentMethod = PPPaymentAdminRecord.normalizedStatusString(record.paymentMethodId as String?)
        if PPPaymentAdminRecord.canApproveOrderStatus(rawStatus), paymentMethod != "cash" {
            actions.append(.approve)
        }
        if PPPaymentAdminRecord.canMarkOrderProcessing(forOrder: record) {
            actions.append(.processing)
        }
        if PPPaymentAdminRecord.canMarkOrderShippedStatus(rawStatus) {
            actions.append(.shipped)
        }
        if PPPaymentAdminRecord.canMarkOrderDeliveredStatus(rawStatus) {
            actions.append(.delivered)
        }
        if PPPaymentAdminRecord.canCollectCashPayment(forOrder: record) {
            actions.append(.collectPayment)
        }
        if PPPaymentAdminRecord.canCancelOrderStatus(rawStatus) {
            actions.append(.cancel)
        }
        return actions
    }

    // Use the canonical fulfillment child, not the payment badge or display reference.
    private func companyDeliveryFocus(for record: PPPaymentAdminRecord) -> AdminDeliveryOrderFocus? {
        guard record.fulfillmentVersion == 1,
              !viewModel.officialFulfillmentLoading,
              viewModel.errorMessage == nil,
              viewModel.officialFulfillmentError == nil,
              let fulfillment = viewModel.officialFulfillment,
              fulfillment.status.lowercased() == "delivery_requested",
              fulfillment.parentOrderID == record.orderId,
              !fulfillment.fulfillmentID.isEmpty,
              canOpenCompanyDeliveries
        else { return nil }
        return AdminDeliveryOrderFocus(requestID: fulfillment.fulfillmentID, orderID: record.orderId)
    }

    // A freshly allocated PPAdminSessionSnapshot has no staff permissions.
    // Use the authenticated staff cache (also used by the payment service),
    // and the existing delivery route's permission set. Server scope checks
    // still apply when fetching the delivery dossier.
    private var canOpenCompanyDeliveries: Bool {
        guard let staff = PPStaffAuth.shared().cachedCurrentStaff,
              staff.isActive() else { return false }
        return staff.hasAnyPermission(AdminRoute.delivery.requiredPermissions)
    }

    private var canManagePayments: Bool {
        PPPaymentManagementService.shared().currentAdminCanManagePayments()
    }

    private var actionNoteEditor: some View {
        VStack(alignment: .leading, spacing: AdminSpacing.xs) {
            Text(Language.get("PaymentMgmt_ActionAuditNote_Title", alter: "Audit note (optional)"))
                .font(AdminType.captionBold)
                .foregroundStyle(AdminSurface.primaryText)

            TextField(
                Language.get("PaymentMgmt_ActionAuditNote_Placeholder", alter: "Add a note (optional)"),
                text: $adminActionNote,
                axis: .vertical
            )
            .lineLimit(1...3)
            .font(AdminType.subheadline)
            .foregroundStyle(AdminSurface.primaryText)
            .padding(.horizontal, AdminSpacing.md)
            .padding(.vertical, AdminSpacing.sm)
            .frame(minHeight: AdminTouchTarget.inputField, alignment: .topLeading)
            .background(
                AdminSurface.control,
                in: RoundedRectangle(cornerRadius: AdminRadius.medium, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: AdminRadius.medium, style: .continuous)
                    .stroke(AdminSurface.hairline.opacity(0.55), lineWidth: AdminStroke.thin)
            }
            .accessibilityLabel(Language.get("PaymentMgmt_ActionAuditNote_Title", alter: "Audit note (optional)"))
            .accessibilityHint(Language.get("PaymentMgmt_ActionAuditNote_Hint", alter: "Leave blank to use the generated audit note. Notes must be at least 3 characters."))
            .accessibilityIdentifier("orderDetails.actionAuditNote")

            Text(Language.get("PaymentMgmt_ActionAuditNote_Hint", alter: "Leave blank to use the generated audit note. Notes must be at least 3 characters."))
                .font(AdminType.caption)
                .foregroundStyle(AdminSurface.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, AdminSpacing.xs)
    }

    private func resolvedAdminActionNote(defaultNote: String) -> String? {
        let trimmed = adminActionNote.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed.count < 3 {
            viewModel.showValidationError(
                Language.get("PaymentMgmt_Prompt_NoteRequired_Subtitle", alter: "يجب ألا تقل الملاحظة عن 3 أحرف.")
            )
            return nil
        }

        let resolvedNote = trimmed.isEmpty ? defaultNote : trimmed
        guard resolvedNote.count >= 3 else {
            viewModel.showValidationError(
                Language.get("PaymentMgmt_Error_AdminNoteRequired", alter: "الملاحظة الإدارية مطلوبة لتوثيق الإجراء.")
            )
            return nil
        }
        return resolvedNote
    }

    private func requestLegacyAction(_ action: PaymentDetailLegacyAction) -> Bool {
        guard canManagePayments, !viewModel.isBusy,
              let note = resolvedAdminActionNote(defaultNote: viewModel.defaultNote(for: action.callableAction))
        else { return false }

        viewModel.perform(action, note: note)
        adminActionNote = ""
        return true
    }

    private func requestLegacyButtonAction(_ action: PaymentDetailLegacyAction) {
        guard canManagePayments, !viewModel.isBusy, !isForwardStatusAction(action) else { return }
        presentActionPrompt(
            title: action.title,
            confirmation: action.confirmation,
            prompt: action.prompt,
            defaultNote: viewModel.defaultNote(for: action.callableAction)
        ) { note in
            viewModel.perform(action, note: note)
        }
    }

    private func isForwardStatusAction(_ action: String) -> Bool {
        switch action {
        case "accept", "start_preparing", "mark_ready", "request_delivery", "confirm_handover":
            return true
        default:
            // Unknown or alternate actions stay ordinary buttons by default.
            return false
        }
    }

    private func isForwardStatusAction(_ action: PaymentDetailLegacyAction) -> Bool {
        switch action {
        case .approve, .processing, .shipped, .delivered:
            return true
        case .collectPayment, .cancel:
            return false
        }
    }

    private func requestOfficialButtonAction(_ action: String) {
        guard canManagePayments, !viewModel.isBusy, !selectingPickupStore,
              !isForwardStatusAction(action),
              viewModel.officialActions.contains(action)
        else { return }

        let title = officialActionTitle(action)
        let defaultNote = String(
            format: Language.get("PaymentMgmt_OfficialFulfillment_DefaultNote", alter: "إجراء إداري: %@"),
            title
        )
        presentActionPrompt(
            title: title,
            confirmation: Language.get("PaymentMgmt_OfficialFulfillment_Confirm", alter: "تأكيد تنفيذ الإجراء"),
            prompt: Language.get("PaymentMgmt_OfficialFulfillment_Prompt", alter: "يرجى كتابة الملاحظة الإدارية لتسجيلها في مسار التدقيق."),
            defaultNote: defaultNote
        ) { note in
            viewModel.transitionOfficialFulfillment(action: action, note: note)
        }
    }

    private func requestOfficialInitializationButtonAction(_ action: String) {
        guard canManagePayments, !viewModel.isBusy,
              !isForwardStatusAction(action),
              viewModel.missingOfficialFulfillmentActions.contains(action)
        else { return }

        let title = officialActionTitle(action)
        let defaultNote = String(
            format: Language.get("PaymentMgmt_OfficialFulfillment_DefaultNote", alter: "إجراء موظف المدفوعات: %@"),
            title
        )
        presentActionPrompt(
            title: title,
            confirmation: Language.get(
                "PaymentMgmt_OfficialFulfillment_Initialize_Confirm",
                alter: "سيُنشئ النظام سجل التنفيذ الرسمي المفقود، ثم يطبق الإجراء المعتمد ويسجله في سجل التدقيق."
            ),
            prompt: Language.get(
                "PaymentMgmt_OfficialFulfillment_Prompt",
                alter: "أضف ملاحظة تشغيلية قصيرة. سيُسجّل الإجراء في سجل تدقيق التنفيذ."
            ),
            defaultNote: defaultNote
        ) { note in
            viewModel.initializeOfficialFulfillment(action: action, note: note)
        }
    }

    private func presentActionPrompt(
        title: String,
        confirmation: String,
        prompt: String,
        defaultNote: String,
        action: @escaping (String) -> Void
    ) {
        let subtitle = String(
            format: Language.get("PaymentDetail_ActionPrompt_Format", alter: "%@\n%@"),
            confirmation,
            prompt
        )
        PPAlertHelper.showTextPrompt(
            in: nil,
            title: title,
            subtitle: subtitle,
            placeholder: Language.get("PaymentMgmt_Value_AdminNote", alter: "الملاحظة الإدارية (مطلوبة)"),
            initialText: nil,
            confirmText: Language.get("Confirm", alter: "تأكيد"),
            cancelText: Language.get("Cancel", alter: "إلغاء"),
            secureEntry: false,
            keyboardType: .default
        ) { text in
            guard let text else { return }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, trimmed.count < 3 {
                viewModel.showValidationError(
                    Language.get("PaymentMgmt_Prompt_NoteRequired_Subtitle", alter: "يجب ألا تقل الملاحظة عن 3 أحرف.")
                )
                return
            }
            let resolvedNote = trimmed.isEmpty ? defaultNote : trimmed
            guard resolvedNote.count >= 3 else {
                viewModel.showValidationError(
                    Language.get("PaymentMgmt_Error_AdminNoteRequired", alter: "الملاحظة الإدارية مطلوبة لتوثيق الإجراء.")
                )
                return
            }
            action(resolvedNote)
        }
    }

    private func requestOfficialAction(_ action: String) -> Bool {
        guard canManagePayments, !viewModel.isBusy, !selectingPickupStore else { return false }

        if action == "request_delivery" {
            guard let fulfillment = viewModel.officialFulfillment else { return false }
            guard let branchID = selectedPickupBranchID,
                  !branchID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                selectPickupStore(for: fulfillment)
                return false
            }

            let title = officialActionTitle(action)
            let defaultNote = String(
                format: Language.get("PaymentMgmt_OfficialFulfillment_DefaultNote", alter: "إجراء إداري: %@"),
                title
            )
            guard let note = resolvedAdminActionNote(defaultNote: defaultNote) else { return false }

            viewModel.transitionOfficialFulfillment(
                action: action,
                note: note,
                pickupBranchID: branchID
            )
            selectedPickupBranchID = nil
            adminActionNote = ""
            return true
        }

        let title = officialActionTitle(action)
        let defaultNote = String(
            format: Language.get("PaymentMgmt_OfficialFulfillment_DefaultNote", alter: "إجراء إداري: %@"),
            title
        )
        guard let note = resolvedAdminActionNote(defaultNote: defaultNote) else { return false }

        viewModel.transitionOfficialFulfillment(action: action, note: note)
        adminActionNote = ""
        return true
    }

    private func selectPickupStore(for fulfillment: PPFulfillmentRecord) {
        guard !selectingPickupStore, !viewModel.isBusy else { return }
        selectingPickupStore = true
        PPDeliveryPickupStoreViewController.present(for: fulfillment, from: nil) { branchID, confirmed in
            selectingPickupStore = false
            guard confirmed else { return }
            guard let branchID,
                  !branchID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                viewModel.showValidationError(
                    Language.get("PaymentMgmt_OfficialFulfillment_PickupStoreMissing", alter: "Choose a pickup store before requesting delivery.")
                )
                return
            }
            selectedPickupBranchID = branchID
        }
    }

    private func requestOfficialInitializationAction(_ action: String) -> Bool {
        guard canManagePayments, !viewModel.isBusy,
              viewModel.missingOfficialFulfillmentActions.contains(action)
        else { return false }

        let title = officialActionTitle(action)
        let defaultNote = String(
            format: Language.get("PaymentMgmt_OfficialFulfillment_DefaultNote", alter: "إجراء موظف المدفوعات: %@"),
            title
        )
        guard let note = resolvedAdminActionNote(defaultNote: defaultNote) else { return false }

        viewModel.initializeOfficialFulfillment(action: action, note: note)
        adminActionNote = ""
        return true
    }

    private func officialActionSubtitle(_ action: String) -> String {
        let subtitle = Language.get(
            "PaymentMgmt_OfficialFulfillment_Action_Subtitle",
            alter: "تحديث الحالة المعتمدة لهذا الطلب"
        )
        guard action == "request_delivery" else { return subtitle }
        if selectedPickupBranchID != nil {
            return subtitle + " · " + Language.get(
                "PaymentMgmt_OfficialFulfillment_PickupStoreSelected",
                alter: "Pickup store selected. Slide again to request delivery."
            )
        }
        return subtitle + " · " + Language.get(
            "PaymentMgmt_OfficialFulfillment_PickupStoreRequired",
            alter: "Choose a pickup store first. Slide again to request delivery."
        )
    }

    private func officialDeliveryPrompt(_ action: String, release: Bool) -> String? {
        guard action == "request_delivery" else { return nil }
        if selectedPickupBranchID == nil {
            return Language.get(
                release ? "PaymentMgmt_SlideAction_ReleaseChoosePickupStore" : "PaymentMgmt_SlideAction_ChoosePickupStore",
                alter: release ? "Release to choose pickup store" : "Slide to choose pickup store"
            )
        }
        return Language.get(
            release ? "PaymentMgmt_SlideAction_ReleaseRequestDelivery" : "PaymentMgmt_SlideAction_RequestDelivery",
            alter: release ? "Release to request delivery" : "Slide to request delivery"
        )
    }

    private func officialDeliveryAccessibilityHint(_ action: String) -> String? {
        guard action == "request_delivery" else { return nil }
        if selectedPickupBranchID == nil {
            return Language.get(
                "PaymentMgmt_SlideAction_A11yHint_ChoosePickupStore",
                alter: "Double-tap to choose a pickup store before requesting delivery."
            )
        }
        return Language.get(
            "PaymentMgmt_SlideAction_A11yHint_RequestDelivery",
            alter: "Double-tap to request delivery with the selected pickup store."
        )
    }

    private func officialActionTitle(_ action: String?) -> String {
        let keys: [String: String] = [
            "accept": "PaymentMgmt_OfficialFulfillment_Action_Accept",
            "reject": "PaymentMgmt_OfficialFulfillment_Action_Reject",
            "start_preparing": "PaymentMgmt_OfficialFulfillment_Action_StartPreparing",
            "mark_ready": "PaymentMgmt_OfficialFulfillment_Action_MarkReady",
            "request_delivery": "PaymentMgmt_OfficialFulfillment_Action_RequestDelivery",
            "confirm_handover": "PaymentMgmt_OfficialFulfillment_Action_ConfirmHandover",
            "cancel_request": "PaymentMgmt_OfficialFulfillment_Action_Cancel",
        ]
        guard let action, let key = keys[action] else {
            return Language.get("PaymentMgmt_OfficialFulfillment_Title", alter: "إجراء رسمي")
        }
        return Language.get(key, alter: action)
    }

    private func officialActionColor(_ action: String) -> Color {
        switch action {
        case "reject", "cancel_request": return Color(UIColor.ppError)
        case "accept", "mark_ready": return Color(UIColor.ppSuccess)
        case "request_delivery": return Color(UIColor.ppQuickActionCommunity)
        default: return Color(UIColor.ppInfo)
        }
    }

    private func officialActionSymbol(_ action: String) -> String {
        switch action {
        case "accept": return "checkmark.circle.fill"
        case "reject": return "xmark.circle.fill"
        case "start_preparing": return "shippingbox.fill"
        case "mark_ready": return "checkmark.seal.fill"
        case "request_delivery": return "truck.box.fill"
        case "confirm_handover": return "person.crop.circle.badge.checkmark"
        case "cancel_request": return "xmark.octagon.fill"
        default: return "arrow.right.circle.fill"
        }
    }

    private func statusPresentation(for record: PPPaymentAdminRecord) -> PaymentDetailStatusPresentation {
        let rawStatus = record.rawStatus as String? ?? ""
        let title = PPPaymentAdminDisplayTitleForOrderStatus(rawStatus)
        if PPPaymentAdminRecord.isFailureLikeStatus(rawStatus)
            || PPPaymentAdminRecord.isCancelledLikeStatus(rawStatus) {
            return .init(title: title, tint: Color(UIColor.ppError))
        }
        if PPPaymentAdminRecord.isDeliveredLikeStatus(rawStatus)
            || PPPaymentAdminRecord.isPaidLikeStatus(rawStatus) {
            return .init(title: title, tint: Color(UIColor.ppSuccess))
        }
        if PPPaymentAdminRecord.isShippedLikeStatus(rawStatus) {
            return .init(title: title, tint: Color(UIColor.ppQuickActionCommunity))
        }
        if PPPaymentAdminRecord.isProcessingLikeStatus(rawStatus) {
            return .init(title: title, tint: Color(UIColor.ppInfo))
        }
        if PPPaymentAdminRecord.canApproveOrderStatus(rawStatus) {
            return .init(title: title, tint: Color(UIColor.ppWarning))
        }
        return .init(title: title, tint: AdminSurface.primary)
    }

    private func nextDecision(for record: PPPaymentAdminRecord) -> PaymentDetailDecision {
        guard canManagePayments else {
            return .init(
                title: Language.get("PaymentDetail_ReadOnly_Title", alter: "وضع العرض فقط"),
                subtitle: Language.get("PaymentDetail_ReadOnly_Subtitle", alter: "الصلاحية مقيدة لحسابك"),
                symbol: "lock.shield.fill",
                tint: Color(UIColor.ppWarning)
            )
        }
        if record.fulfillmentVersion == 1 {
            if viewModel.officialFulfillmentLoading {
                return .init(
                    title: Language.get("PaymentMgmt_OfficialFulfillment_Loading", alter: "مزامنة التنفيذ..."),
                    subtitle: Language.get("PaymentDetail_Loading_Source", alter: "جلب إشارات الخادم"),
                    symbol: "arrow.triangle.2.circlepath",
                    tint: AdminSurface.primary
                )
            }
            if let error = viewModel.officialFulfillmentError {
                return .init(
                    title: viewModel.officialFulfillmentErrorTitle ?? Language.get("PaymentMgmt_OfficialFulfillment_LoadFailed_Title", alter: "تعذر التحقق من سجل التنفيذ الرسمي"),
                    subtitle: error,
                    symbol: "exclamationmark.triangle.fill",
                    tint: Color(UIColor.ppError)
                )
            }
            if viewModel.officialFulfillment == nil {
                return .init(title: Language.get("PaymentMgmt_OfficialFulfillment_Missing_Title", alter: "يحتاج التنفيذ الرسمي إلى تهيئة"),
                             subtitle: Language.get("PaymentMgmt_OfficialFulfillment_Missing_Subtitle", alter: "لا يوجد سجل تنفيذ رسمي مرتبط بهذا الطلب بعد."),
                             symbol: "shippingbox.and.arrow.backward.fill", tint: Color(UIColor.ppWarning))
            }
            if let first = viewModel.officialActions.first(where: { $0 != "reject" && $0 != "cancel_request" }) ?? viewModel.officialActions.first {
                return .init(
                    title: officialActionTitle(first),
                    subtitle: Language.get("PaymentMgmt_OfficialFulfillment_Action_Subtitle", alter: "الخطوة التالية المعتمدة"),
                    symbol: officialActionSymbol(first),
                    tint: officialActionColor(first)
                )
            }
        } else {
            let actions = legacyActions(for: record)
            if let first = actions.first(where: { !$0.isDestructive }) ?? actions.first {
                return .init(
                    title: first.title,
                    subtitle: first.subtitle,
                    symbol: first.symbol,
                    tint: first.tint
                )
            }
        }
        return .init(
            title: Language.get("PaymentDetail_NoAction_Title", alter: "الطلب مستقر"),
            subtitle: Language.get("PaymentDetail_NoAction_Subtitle", alter: "لا توجد إجراءات إضافية مطلوبة"),
            symbol: "checkmark.seal.fill",
            tint: Color(UIColor.ppSuccess)
        )
    }

    // MARK: - Helpers & Formatters

    private func copyToClipboard(text: String, label: String) {
        UIPasteboard.general.string = text
        triggerHaptic()
        toastTask?.cancel()
        copiedToastMessage = String(format: Language.get("CopiedFormat", alter: "تم نسخ %@ بنجاح"), label)
        toastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            copiedToastMessage = nil
        }
    }

    private func triggerHaptic() {
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.prepare()
        generator.impactOccurred()
    }

    private func userInitials(from name: String) -> String {
        let parts = name.split(separator: " ")
        if let first = parts.first?.prefix(1), let second = parts.dropFirst().first?.prefix(1) {
            return "\(first)\(second)".uppercased()
        } else if !name.isEmpty {
            return String(name.prefix(2)).uppercased()
        }
        return "PP"
    }

    private func valueOrUnavailable(_ value: String?) -> String {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty
            ? Language.get("PaymentMgmt_Value_NotAvailable", alter: "غير متوفر")
            : trimmed
    }

    private func paymentMethodTitle(_ record: PPPaymentAdminRecord) -> String {
        let candidates = [
            record.paymentProvider as String?,
            record.paymentMethodId as String?,
            record.paymentTypeKey as String?,
        ]
        for candidate in candidates {
            let method = candidate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !method.isEmpty {
                return PPPaymentAdminDisplayTitleForPaymentMethod(method)
            }
        }
        return Language.get("PaymentMgmt_Value_NotAvailable", alter: "نقدًا")
    }

    private func paymentMethodIcon(_ record: PPPaymentAdminRecord) -> String {
        let raw = (record.paymentMethodId as String? ?? record.paymentProvider as String? ?? "").lowercased()
        if raw.contains("cash") || raw.contains("cod") {
            return "banknote.fill"
        }
        if raw.contains("apple") {
            return "applelogo"
        }
        if raw.contains("qib") || raw.contains("card") || raw.contains("credit") {
            return "creditcard.fill"
        }
        return "creditcard.fill"
    }

    private func quantityText(_ value: Any?) -> String {
        if let number = value as? NSNumber {
            return NumberFormatter.localizedString(from: number, number: .decimal)
        }
        if let string = value as? String,
           !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return string
        }
        return "1"
    }

    private func formatCurrency(_ value: Double, currency: String?) -> String {
        let currencyCode = currency?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedCode = currencyCode.isEmpty ? "QAR" : currencyCode
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: Language.isRTL() ? "ar_QA" : "en_QA")
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        formatter.numberStyle = .currency
        formatter.currencyCode = resolvedCode
        return formatter.string(from: NSNumber(value: value))
            ?? String(format: "%.2f %@", value, resolvedCode == "QAR" ? Language.get("QAR", alter: "ر.ق") : resolvedCode)
    }

    private func formatDate(_ date: Date?) -> String {
        guard let date else {
            return Language.get("PaymentMgmt_Value_NotAvailable", alter: "غير مسجل")
        }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.locale = Locale(
            identifier: Language.currentLanguageCode() == "ar" ? "ar" : "en"
        )
        return formatter.string(from: date)
    }
}

// MARK: - Bento Info Card

private struct BentoInfoCard: View {
    let title: String
    let value: String
    let symbol: String
    let tint: Color
    var onTap: (() -> Void)? = nil

    var body: some View {
        Button(action: { onTap?() }) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: symbol)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(tint)
                    Text(title)
                        .font(AdminType.caption2)
                        .foregroundColor(AdminSurface.secondaryText)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if onTap != nil {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(AdminSurface.secondaryText.opacity(0.7))
                    }
                }

                Text(value)
                    .font(.custom("Beiruti-Bold", size: 15, relativeTo: .body))
                    .foregroundColor(AdminSurface.primaryText)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
            .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(AdminSurface.hairline.opacity(0.18), lineWidth: 0.5)
            )
        }
        .buttonStyle(NextGenScaleButtonStyle())
        .disabled(onTap == nil)
    }
}

// MARK: - Detail Attribute Row

private struct DetailAttributeRow: View {
    let label: String
    let value: String
    let icon: String
    var onCopy: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center, spacing: AdminSpacing.sm) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(AdminSurface.primary)
                .frame(width: 28, height: 28)
                .background(AdminSurface.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            Text(label)
                .font(AdminType.captionBold)
                .foregroundColor(AdminSurface.secondaryText)

            Spacer(minLength: AdminSpacing.sm)

            Text(value)
                .font(AdminType.body)
                .foregroundColor(AdminSurface.primaryText)
                .lineLimit(1)

            if let onCopy {
                Button(action: onCopy) {
                    Image(systemName: "doc.on.doc.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(AdminSurface.secondaryText)
                }
                .buttonStyle(NextGenScaleButtonStyle())
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Detail Components

private struct PaymentDetailSection<Content: View>: View {
    let title: String
    let symbol: String
    let content: Content

    init(title: String, symbol: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.symbol = symbol
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AdminSpacing.md) {
            // Section Header
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(AdminSurface.primary)
                    .frame(width: 32, height: 32)
                    .background(
                        AdminSurface.primary.opacity(0.09),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .accessibilityHidden(true)

                Text(title)
                    .font(AdminType.title3)
                    .foregroundColor(AdminSurface.primaryText)
                    .accessibilityAddTraits(.isHeader)

                Spacer(minLength: 0)
            }

            content
        }
        .padding(AdminSpacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            AdminSurface.surface,
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(AdminSurface.hairline.opacity(0.18), lineWidth: 0.5)
        }

    }
}

private struct PaymentDetailFieldRow: View {
    let label: String
    let value: String
    var technical = false
    var emphasized = false

    var body: some View {
        VStack(alignment: .leading, spacing: AdminSpacing.xs) {
            Text(label)
                .font(AdminType.captionBold)
                .foregroundColor(AdminSurface.secondaryText)
            Text(value)
                .font(emphasized ? AdminType.title3 : AdminType.body)
                .foregroundColor(AdminSurface.primaryText)
                .multilineTextAlignment(.leading)
                .environment(
                    \.layoutDirection,
                    technical ? .leftToRight : (Language.isRTL() ? .rightToLeft : .leftToRight)
                )
                .frame(
                    maxWidth: .infinity,
                    alignment: technical && Language.isRTL() ? .trailing : .leading
                )
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, minHeight: AdminTouchTarget.minimum, alignment: .leading)
    }
}

private struct PaymentDetailItemRow: View {
    let name: String
    let quantity: String
    let imageURL: String?
    var index: Int = 1

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var productThumbnail: some View {
        AdminRemoteImage(
            urlString: imageURL,
            contentMode: .fit,
            targetSize: CGSize(width: 64, height: 64)
        ) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(AdminSurface.primary.opacity(0.08))
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(AdminSurface.primary.opacity(0.78))
                    .accessibilityHidden(true)
            }
        }
        .frame(width: 52, height: 52)
        .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(AdminSurface.hairline.opacity(0.22), lineWidth: 0.5)
        }
        .accessibilityHidden(true)
    }

    private var quantityLabel: String {
        String.localizedStringWithFormat(
            Language.get("PaymentDetail_Quantity_Format", alter: "Quantity: %@"),
            quantity
        )
    }

    private var quantityCapsule: some View {
        HStack(spacing: 4) {
            Text("×")
                .font(AdminType.captionBold)
                .foregroundColor(AdminSurface.primary)
            Text(quantity)
                .font(AdminType.headline)
                .monospacedDigit()
                .foregroundColor(AdminSurface.primaryText)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(AdminSurface.surface, in: Capsule(style: .continuous))
        .overlay(Capsule(style: .continuous).stroke(AdminSurface.hairline.opacity(0.22), lineWidth: 0.5))
        .fixedSize()
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: AdminSpacing.md) {
                        productThumbnail
                        Text(name)
                            .font(AdminType.body)
                            .foregroundColor(AdminSurface.primaryText)
                            .lineLimit(5)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    quantityCapsule
                }
            } else {
                HStack(alignment: .center, spacing: AdminSpacing.md) {
                    productThumbnail
                    Text(name)
                        .font(AdminType.body)
                        .foregroundColor(AdminSurface.primaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    quantityCapsule
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, minHeight: AdminTouchTarget.minimum, alignment: .leading)
        .background(AdminSurface.control.opacity(0.58), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(quantityLabel)")
        .accessibilityIdentifier("orderDetails.item.\(index)")
    }
}

private struct PaymentDetailActionButton: View {
    let title: String
    let subtitle: String
    let symbol: String
    let tint: Color
    let isPrimary: Bool
    let isBusy: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: AdminSpacing.md) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(isPrimary ? .white : tint)
                    .frame(width: 40, height: 40)
                    .background(
                        isPrimary ? Color.white.opacity(0.18) : tint.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(AdminType.calloutBold)
                        .foregroundColor(isPrimary ? .white : AdminSurface.primaryText)
                    Text(subtitle)
                        .font(AdminType.caption1)
                        .foregroundColor(isPrimary ? Color.white.opacity(0.85) : AdminSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: AdminSpacing.sm)

                Image(systemName: Language.isRTL() ? "chevron.left" : "chevron.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(isPrimary ? Color.white.opacity(0.85) : tint)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, AdminSpacing.md)
            .padding(.vertical, AdminSpacing.sm)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .background(
                isPrimary ? AdminSurface.primary : AdminSurface.control,
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(isPrimary ? Color.clear : AdminSurface.hairline.opacity(0.18), lineWidth: 0.5)
            }
        }
        .buttonStyle(NextGenScaleButtonStyle())
        .disabled(isBusy)
        .opacity(isBusy ? AdminOpacity.disabled : 1)
    }
}

private struct PaymentDetailFeedbackBanner: View {
    let message: String
    let tint: Color
    let symbol: String
    var showsProgress = false
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center, spacing: AdminSpacing.sm) {
            if showsProgress {
                ProgressView().tint(tint)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(tint)
                    .accessibilityHidden(true)
            }
            Text(message)
                .font(AdminType.subheadline)
                .foregroundColor(AdminSurface.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: AdminSpacing.sm)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(AdminType.captionBold)
                    .foregroundColor(tint)
                    .frame(minHeight: AdminTouchTarget.minimum)
            }
        }
        .padding(.horizontal, AdminSpacing.md)
        .padding(.vertical, AdminSpacing.sm)
        .frame(maxWidth: .infinity, minHeight: AdminTouchTarget.comfortable, alignment: .leading)
        .background(
            tint.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(tint.opacity(0.22), lineWidth: 1.0)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct PaymentDetailInlineState: View {
    let title: String
    let subtitle: String
    let symbol: String
    let tint: Color
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: AdminSpacing.sm) {
            Image(systemName: symbol)
                .font(.system(size: 28, weight: .bold))
                .foregroundColor(tint)
                .accessibilityHidden(true)
            Text(title)
                .font(AdminType.calloutBold)
                .foregroundColor(AdminSurface.primaryText)
                .multilineTextAlignment(.center)
            Text(subtitle)
                .font(AdminType.subheadline)
                .foregroundColor(AdminSurface.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(AdminType.calloutBold)
                    .foregroundColor(tint)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(tint.opacity(0.12), in: Capsule(style: .continuous))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, AdminSpacing.md)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - NextGen Scale Button Style

private struct NextGenScaleButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

// MARK: - Presentation Models & Enums

private struct PaymentDetailStatusPresentation {
    let title: String
    let tint: Color
}

private struct PaymentDetailDecision {
    let title: String
    let subtitle: String
    let symbol: String
    let tint: Color
}

fileprivate enum PaymentDetailLegacyAction: String, Identifiable {
    case approve
    case processing
    case shipped
    case delivered
    case collectPayment
    case cancel

    var id: String { rawValue }

    var callableAction: String {
        switch self {
        case .approve: return "order_approve"
        case .processing: return "order_mark_processing"
        case .shipped: return "order_mark_shipped"
        case .delivered: return "order_mark_delivered"
        case .collectPayment: return "order_collect_payment"
        case .cancel: return "order_cancel"
        }
    }

    var title: String { Language.get(titleKey, alter: "") }
    var subtitle: String { Language.get(subtitleKey, alter: "") }
    var prompt: String { Language.get(promptKey, alter: "") }
    var confirmation: String { Language.get(confirmationKey, alter: "") }
    var successMessage: String { Language.get(successKey, alter: "") }

    var symbol: String {
        switch self {
        case .approve: return "checkmark.seal.fill"
        case .processing: return "arrow.triangle.2.circlepath"
        case .shipped: return "shippingbox.fill"
        case .delivered: return "checkmark.circle.fill"
        case .collectPayment: return "banknote.fill"
        case .cancel: return "xmark.octagon.fill"
        }
    }

    var tint: Color {
        switch self {
        case .approve, .delivered, .collectPayment: return Color(UIColor.ppSuccess)
        case .processing: return Color(UIColor.ppInfo)
        case .shipped: return Color(UIColor.ppQuickActionCommunity)
        case .cancel: return Color(UIColor.ppError)
        }
    }

    var isDestructive: Bool { self == .cancel }

    private var titleKey: String {
        switch self {
        case .approve: return "PaymentMgmt_Action_ApprovePayment_Title"
        case .processing: return "PaymentMgmt_Action_MarkProcessing_Title"
        case .shipped: return "PaymentMgmt_Action_MarkShipped_Title"
        case .delivered: return "PaymentMgmt_Action_MarkDelivered_Title"
        case .collectPayment: return "PaymentMgmt_Action_CollectPayment_Title"
        case .cancel: return "PaymentMgmt_Action_CancelOrder_Title"
        }
    }

    private var subtitleKey: String {
        switch self {
        case .approve: return "PaymentMgmt_Action_ApprovePayment_Subtitle"
        case .processing: return "PaymentMgmt_Action_MarkProcessing_Subtitle"
        case .shipped: return "PaymentMgmt_Action_MarkShipped_Subtitle"
        case .delivered: return "PaymentMgmt_Action_MarkDelivered_Subtitle"
        case .collectPayment: return "PaymentMgmt_Action_CollectPayment_Subtitle"
        case .cancel: return "PaymentMgmt_Action_CancelOrder_Subtitle"
        }
    }

    private var promptKey: String {
        switch self {
        case .approve: return "PaymentMgmt_Prompt_OrderApproveNote"
        case .processing: return "PaymentMgmt_Prompt_OrderProcessingNote"
        case .shipped: return "PaymentMgmt_Prompt_OrderShippedNote"
        case .delivered: return "PaymentMgmt_Prompt_OrderDeliveredNote"
        case .collectPayment: return "PaymentMgmt_Prompt_OrderCollectPaymentNote"
        case .cancel: return "PaymentMgmt_Prompt_OrderCancelNote"
        }
    }

    private var confirmationKey: String {
        switch self {
        case .approve: return "PaymentMgmt_Confirm_OrderApprove"
        case .processing: return "PaymentMgmt_Confirm_OrderProcessing"
        case .shipped: return "PaymentMgmt_Confirm_OrderShipped"
        case .delivered: return "PaymentMgmt_Confirm_OrderDelivered"
        case .collectPayment: return "PaymentMgmt_Confirm_OrderCollectPayment"
        case .cancel: return "PaymentMgmt_Confirm_OrderCancel"
        }
    }

    private var successKey: String {
        switch self {
        case .approve: return "PaymentMgmt_Success_OrderApprove"
        case .processing: return "PaymentMgmt_Success_OrderProcessing"
        case .shipped: return "PaymentMgmt_Success_OrderShipped"
        case .delivered: return "PaymentMgmt_Success_OrderDelivered"
        case .collectPayment: return "PaymentMgmt_Success_OrderCollectPayment"
        case .cancel: return "PaymentMgmt_Success_OrderCancel"
        }
    }
}

// MARK: - View Model

@MainActor
final class PaymentDetailViewModel: ObservableObject {
    let orderID: String

    @Published var record: PPPaymentAdminRecord?
    @Published var isLoading = false
    @Published var isPerformingAction = false
    @Published var errorMessage: String?
    @Published var lastSuccessMessage: String?
    @Published var officialFulfillment: PPFulfillmentRecord?
    @Published var officialFulfillmentLoading = false
    @Published var officialFulfillmentErrorTitle: String?
    @Published var officialFulfillmentError: String?
    @Published var officialActionInFlight = false

    private var pendingSuccessMessage: String?
    private var pendingOfficialInitializationSuccessMessage: String?

    var officialActions: [String] {
        guard let officialFulfillment else { return [] }
        return PPFulfillmentService.availableOfficialActions(forStatus: officialFulfillment.status)
    }

    var missingOfficialFulfillmentActions: [String] {
        guard let record,
              record.fulfillmentVersion == 1,
              officialFulfillment == nil,
              officialFulfillmentError == nil else { return [] }
        return PPFulfillmentService.availableOfficialActions(forStatus: "new_request")
    }

    var isBusy: Bool {
        isLoading || isPerformingAction || officialActionInFlight || officialFulfillmentLoading
    }

    private func showOfficialFulfillmentFeedback(
        titleKey: String,
        titleFallback: String,
        subtitleKey: String,
        subtitleFallback: String
    ) {
        officialFulfillmentErrorTitle = Language.get(titleKey, alter: titleFallback)
        officialFulfillmentError = Language.get(subtitleKey, alter: subtitleFallback)
    }

    private func showOfficialFulfillmentError(_ error: Error, duringAction: Bool) {
        let nsError = error as NSError
        guard nsError.domain == "PPFulfillmentService" else {
            showOfficialFulfillmentFeedback(
                titleKey: duringAction
                    ? "PaymentMgmt_OfficialFulfillment_ActionFailed_Title"
                    : "PaymentMgmt_OfficialFulfillment_LoadFailed_Title",
                titleFallback: duringAction
                    ? "لم يُحدّث سجل التنفيذ الرسمي"
                    : "تعذر التحقق من سجل التنفيذ الرسمي",
                subtitleKey: duringAction
                    ? "PaymentMgmt_OfficialFulfillment_ActionFailed_Subtitle"
                    : "PaymentMgmt_OfficialFulfillment_LoadFailed_Subtitle",
                subtitleFallback: duringAction
                    ? "لم يُطبّق الإجراء. حدّث الطلب قبل إعادة المحاولة."
                    : "تعذر التحقق من سجل التنفيذ الرسمي. حدّث الطلب، وإذا استمرت المشكلة فتأكد من صلاحيات الموظف أو تواصل مع المسؤول."
            )
            return
        }

        switch nsError.code {
        case 410, 411:
            showOfficialFulfillmentFeedback(
                titleKey: "PaymentMgmt_OfficialFulfillment_AccessRestricted_Title",
                titleFallback: "وصول سجل التنفيذ الرسمي مقيّد",
                subtitleKey: "PaymentMgmt_OfficialFulfillment_AccessRestricted_Subtitle",
                subtitleFallback: "لا يملك حساب الموظف صلاحية الوصول إلى سجل التنفيذ هذا ضمن النطاق الحالي."
            )
        case 412:
            showOfficialFulfillmentFeedback(
                titleKey: "PaymentMgmt_OfficialFulfillment_SessionChanged_Title",
                titleFallback: "تغيّرت جلسة الموظف",
                subtitleKey: "PaymentMgmt_OfficialFulfillment_SessionChanged_Subtitle",
                subtitleFallback: "حدّث الطلب بعد استعادة جلسة الموظف."
            )
        case 414:
            showOfficialFulfillmentFeedback(
                titleKey: "PaymentMgmt_OfficialFulfillment_NeedsReview_Title",
                titleFallback: "يحتاج سجل التنفيذ الرسمي إلى مراجعة",
                subtitleKey: "PaymentMgmt_OfficialFulfillment_NeedsReview_Subtitle",
                subtitleFallback: "يوجد أكثر من سجل تنفيذ رسمي مرتبط بالطلب؛ لم يُجرَ أي تغيير."
            )
        case 415:
            showOfficialFulfillmentFeedback(
                titleKey: "PaymentMgmt_OfficialFulfillment_NotManageable_Title",
                titleFallback: "تعذر إدارة سجل التنفيذ الرسمي",
                subtitleKey: "PaymentMgmt_OfficialFulfillment_NotManageable",
                subtitleFallback: "سجل التنفيذ ليس طلبًا رسميًا لبيور بتس أو يقع خارج نطاق صلاحيات الموظف."
            )
        case 416:
            showOfficialFulfillmentFeedback(
                titleKey: "PaymentMgmt_OfficialFulfillment_ActionFailed_Title",
                titleFallback: "لم يُحدّث سجل التنفيذ الرسمي",
                subtitleKey: "PaymentMgmt_OfficialFulfillment_InvalidCommand",
                subtitleFallback: "حدّث الطلب وأدخل ملاحظة موظف صحيحة قبل المتابعة."
            )
        case 417:
            showOfficialFulfillmentFeedback(
                titleKey: "PaymentMgmt_OfficialFulfillment_ActionFailed_Title",
                titleFallback: "",
                subtitleKey: "Fulfillment_OverridePermissionDenied",
                subtitleFallback: ""
            )
        case 419:
            officialFulfillmentErrorTitle = Language.get("PaymentMgmt_OfficialFulfillment_VerificationTitle", alter: "تعذر التحقق من أمان الجلسة")
            officialFulfillmentError = nsError.localizedDescription
        case 418:
            officialFulfillmentErrorTitle = Language.get("PaymentMgmt_OfficialFulfillment_ActionFailed_Title", alter: "")
            officialFulfillmentError = nsError.localizedDescription
        default:
            showOfficialFulfillmentFeedback(
                titleKey: duringAction
                    ? "PaymentMgmt_OfficialFulfillment_ActionFailed_Title"
                    : "PaymentMgmt_OfficialFulfillment_LoadFailed_Title",
                titleFallback: duringAction
                    ? "لم يُحدّث سجل التنفيذ الرسمي"
                    : "تعذر التحقق من سجل التنفيذ الرسمي",
                subtitleKey: duringAction
                    ? "PaymentMgmt_OfficialFulfillment_ActionFailed_Subtitle"
                    : "PaymentMgmt_OfficialFulfillment_LoadFailed_Subtitle",
                subtitleFallback: duringAction
                    ? "لم يُطبّق الإجراء. حدّث الطلب قبل إعادة المحاولة."
                    : "تعذر التحقق من سجل التنفيذ الرسمي. حدّث الطلب، وإذا استمرت المشكلة فتأكد من صلاحيات الموظف أو تواصل مع المسؤول."
            )
        }
    }

    init(orderID: String) {
        self.orderID = orderID
    }

    fileprivate func defaultNote(for action: String) -> String {
        PPPaymentManagementService.shared().defaultAdminNote(
            forOrderID: orderID,
            action: action
        )
    }

    fileprivate func perform(_ action: PaymentDetailLegacyAction, note: String) {
        performAction(successMessage: action.successMessage) { service, record, completion in
            switch action {
            case .approve: service.approveOrder(record, note: note, completion: completion)
            case .processing: service.markOrderProcessing(record, note: note, completion: completion)
            case .shipped: service.markOrderShipped(record, note: note, completion: completion)
            case .delivered: service.markOrderDelivered(record, note: note, completion: completion)
            case .collectPayment: service.collectOrderPayment(record, note: note, completion: completion)
            case .cancel: service.cancelOrder(record, note: note, completion: completion)
            }
        }
    }

    func showValidationError(_ message: String) {
        errorMessage = message
        lastSuccessMessage = nil
    }

    func loadData() {
        guard !isBusy else { return }
        isLoading = true
        errorMessage = nil
        PPPaymentManagementService.shared().loadFullRecord(forOrderID: orderID) { [weak self] record, error in
            Task { @MainActor in
                guard let self else { return }
                self.isLoading = false
                if let error {
                    self.errorMessage = error.localizedDescription
                    return
                }
                guard let record else {
                    self.errorMessage = Language.get("PaymentMgmt_Error_UpdateOrder", alter: "")
                    return
                }
                self.record = record
                if let pendingSuccessMessage = self.pendingSuccessMessage {
                    self.lastSuccessMessage = pendingSuccessMessage
                    self.pendingSuccessMessage = nil
                }
                self.loadOfficialFulfillment(for: record)
            }
        }
    }

    func reloadOfficialFulfillment() {
        loadData()
    }

    private func performAction(
        successMessage: String,
        action: @escaping (
            PPPaymentManagementService,
            PPPaymentAdminRecord,
            @escaping (PPPaymentAdminRecord?, Error?) -> Void
        ) -> Void
    ) {
        guard let record, !isBusy else { return }
        isPerformingAction = true
        errorMessage = nil
        lastSuccessMessage = nil
        action(PPPaymentManagementService.shared(), record) { [weak self] updatedRecord, error in
            Task { @MainActor in
                guard let self else { return }
                self.isPerformingAction = false
                if let error {
                    self.errorMessage = error.localizedDescription
                    return
                }
                guard let updatedRecord else {
                    self.errorMessage = Language.get("PaymentMgmt_Error_UpdateOrder", alter: "")
                    return
                }
                self.record = updatedRecord
                self.lastSuccessMessage = successMessage
                self.loadOfficialFulfillment(for: updatedRecord)
            }
        }
    }

    private func loadOfficialFulfillment(for record: PPPaymentAdminRecord) {
        officialFulfillmentErrorTitle = nil
        officialFulfillmentError = nil
        guard record.fulfillmentVersion == 1 else {
            officialFulfillment = nil
            officialFulfillmentLoading = false
            return
        }
        officialFulfillmentLoading = true
        let ids = record.fulfillmentOrderIDs as? [String] ?? []
        PPFulfillmentService.shared().fetchOfficialFulfillment(
            parentOrderID: record.orderId,
            fulfillmentIDs: ids
        ) { [weak self] fulfillment, error in
            Task { @MainActor in
                guard let self, self.record?.orderId == record.orderId else { return }
                self.officialFulfillmentLoading = false
                if let error {
                    self.pendingOfficialInitializationSuccessMessage = nil
                    self.showOfficialFulfillmentError(error, duringAction: false)
                    return
                }
                self.officialFulfillment = fulfillment
                if fulfillment != nil, let pendingSuccess = self.pendingOfficialInitializationSuccessMessage {
                    self.lastSuccessMessage = pendingSuccess
                    self.pendingOfficialInitializationSuccessMessage = nil
                } else if fulfillment == nil, self.pendingOfficialInitializationSuccessMessage != nil {
                    self.pendingOfficialInitializationSuccessMessage = nil
                    self.showOfficialFulfillmentFeedback(
                        titleKey: "PaymentMgmt_OfficialFulfillment_Initialize_Unconfirmed_Title",
                        titleFallback: "لا يزال التنفيذ الرسمي قيد المزامنة",
                        subtitleKey: "PaymentMgmt_OfficialFulfillment_Initialize_Unconfirmed",
                        subtitleFallback: "تم قبول الأمر، لكن لم يظهر سجل التنفيذ الرسمي بعد. حدّث الطلب وراجعه قبل إعادة المحاولة."
                    )
                }
            }
        }
    }

    func transitionOfficialFulfillment(action: String, note: String, pickupBranchID: String? = nil) {
        guard let fulfillment = officialFulfillment, !isBusy else { return }
        let safeNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard safeNote.count >= 3 else {
            showOfficialFulfillmentFeedback(
                titleKey: "PaymentMgmt_OfficialFulfillment_ActionFailed_Title",
                titleFallback: "لم يُحدّث سجل التنفيذ الرسمي",
                subtitleKey: "PaymentMgmt_Prompt_NoteRequired_Subtitle",
                subtitleFallback: "أضف ملاحظة تشغيلية قبل المتابعة."
            )
            return
        }
        officialActionInFlight = true
        officialFulfillmentErrorTitle = nil
        officialFulfillmentError = nil
        errorMessage = nil
        lastSuccessMessage = nil
        PPFulfillmentService.shared().transitionOfficialFulfillment(
            fulfillment,
            expectedStatus: fulfillment.status,
            action: action,
            note: safeNote,
            pickupBranchID: pickupBranchID,
            commandID: UUID().uuidString
        ) { [weak self] _, error in
            Task { @MainActor in
                guard let self else { return }
                self.officialActionInFlight = false
                if let error {
                    self.officialFulfillment = nil
                    self.showOfficialFulfillmentError(error, duringAction: true)
                    return
                }
                self.pendingSuccessMessage = Language.get(
                    "PaymentMgmt_OfficialFulfillment_Success",
                    alter: ""
                )
                self.loadData()
            }
        }
    }

    func initializeOfficialFulfillment(action: String, note: String) {
        guard let record,
              record.fulfillmentVersion == 1,
              officialFulfillment == nil,
              !isBusy else { return }
        let safeNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let expectedParentStatus = PPPaymentAdminRecord
            .normalizedStatusString(record.rawStatus as String?)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let allowedActions = PPFulfillmentService.availableOfficialActions(forStatus: "new_request")
        guard !expectedParentStatus.isEmpty,
              allowedActions.contains(action),
              safeNote.count >= 3 else {
            showOfficialFulfillmentFeedback(
                titleKey: "PaymentMgmt_OfficialFulfillment_ActionFailed_Title",
                titleFallback: "لم يُحدّث سجل التنفيذ الرسمي",
                subtitleKey: "PaymentMgmt_OfficialFulfillment_InvalidCommand",
                subtitleFallback: "حدّث الطلب وأدخل ملاحظة موظف صحيحة قبل المتابعة."
            )
            return
        }
        officialActionInFlight = true
        officialFulfillmentErrorTitle = nil
        officialFulfillmentError = nil
        errorMessage = nil
        lastSuccessMessage = nil
        PPFulfillmentService.shared().initializeAndTransitionOfficialFulfillment(
            orderID: record.orderId,
            expectedParentStatus: expectedParentStatus,
            action: action,
            note: safeNote,
            commandID: UUID().uuidString
        ) { [weak self] _, error in
            Task { @MainActor in
                guard let self else { return }
                self.officialActionInFlight = false
                if let error {
                    self.showOfficialFulfillmentError(error, duringAction: true)
                    return
                }
                self.pendingOfficialInitializationSuccessMessage = Language.get(
                    "PaymentMgmt_OfficialFulfillment_Initialize_Success",
                    alter: "تم إنشاء سجل التنفيذ الرسمي وتحديث الطلب."
                )
                self.loadData()
            }
        }
    }
}
