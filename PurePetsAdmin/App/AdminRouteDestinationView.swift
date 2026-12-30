import SwiftUI
@preconcurrency import FirebaseFirestore

@MainActor
struct AdminRouteDestinationView: View {
    let route: AdminRoute
    let session: AdminSession
    @ObservedObject var router: AdminRouter
    let notificationSessionStore: AdminSessionStore

    var body: some View {
        switch route {
        case .chats:
            AdminChatsView {
                router.presentedRoute = nil
            }
        case .supportThread(let threadID):
            AdminChatsView(initialThreadID: threadID) {
                router.presentedRoute = nil
            }
        case .staff:
            AdminStaffManagementView {
                router.presentedRoute = nil
            }
        case .users:
            AdminUsersListView {
                router.presentedRoute = nil
            }
        case .customerManagement:
            POSCustomerPickerSheet(
                canCreateCustomer: session.hasPermission("pos.sell"),
                onDismiss: { router.presentedRoute = nil }
            )
            .id(session.uid)
        case .branches:
            AdminBranchesView {
                router.presentedRoute = nil
            }
        case .accounting:
            AdminAccountingView(session: session) {
                router.presentedRoute = nil
            }
        case .pointOfSale:
            AdminPOSFastSellView(session: session) {
                router.presentedRoute = nil
            }
        case .pointOfSaleHistory:
            AdminPOSHistoryView(session: session) {
                router.presentedRoute = nil
            }
        case .proformaInvoices:
            AdminProformaInvoicesView(session: session) {
                router.presentedRoute = nil
            }
            .id(session.uid)
        case .fulfillment:
            AdminFulfillmentListView(session: session) {
                router.presentedRoute = nil
            }
        case .driverWorkspace:
            AdminDriverWorkspaceView(session: session, router: router)
                .id(session.uid)
                .ignoresSafeArea()
        case .driverTask(let payload):
            AdminDriverWorkspaceView(session: session, router: router, taskPayload: payload)
                .id(session.uid + payload)
                .ignoresSafeArea()
        case .delivery:
            AdminDeliveryListView {
                router.presentedRoute = nil
            }
        case .payments:
            AdminPaymentListView(session: session) {
                router.presentedRoute = nil
            }
        case .paymentOrder(let orderID):
            AdminPaymentDetailView(orderID: orderID, session: session, notificationContext: router.activeNotification,
                                   notificationSessionStore: notificationSessionStore) {
                router.presentedRoute = nil
            }
            .id([session.uid, orderID, router.activeNotification?.notificationID ?? ""].joined(separator: "|"))
        case .orderSupportRequest(let context):
            AdminOrderSupportNotice(context: context, session: session, router: router)
                .id(context)
        case .paymentSettings:
            AdminPaymentSettingsView(session: session) {
                router.presentedRoute = nil
            }
        case .categories:
            AdminCategoriesView {
                router.presentedRoute = nil
            }
        case .hotel:
            AdminPetsHotelHubView {
                router.presentedRoute = nil
            }
        case .pury:
            PuryAssistantSheetView(
                session: session,
                router: router,
                screenContext: nil
            )
        case .homeControl:
            AdminHomeControlView {
                router.presentedRoute = nil
            }
        case .moderation:
            AdminModerationView {
                router.presentedRoute = nil
            }
        case .moderationReport(let context):
            AdminModerationView(notification: context) {
                router.presentedRoute = nil
            }
            .id(context.notificationID)
        case .adoptionCase(let destination):
            StaffAdoptionReviewSheet(destination: destination, notification: router.activeNotification) {
                router.presentedRoute = nil
            }
            .id(destination.id + "|" + (router.activeNotification?.notificationID ?? ""))
        case .community:
            AdminCommunityControlCenterView(session: session) {
                router.presentedRoute = nil
            }
        case .adoptionManager:
            AdminCommunityControlCenterView(session: session, initialLane: .adoptionListings) {
                router.presentedRoute = nil
            }
        case .notificationComposer:
            AdminNotificationComposerView {
                router.presentedRoute = nil
            }
        case .notificationSettings:
            AdminNotificationSettingsView {
                router.presentedRoute = nil
            }
        case .accessories:
            PPInventoryListView(kind: .typeAccessory, session: session, onDismiss: {
                router.presentedRoute = nil
            })
        case .food:
            PPInventoryListView(kind: .typeFood, session: session, onDismiss: {
                router.presentedRoute = nil
            })
        case .livePets:
            PPInventoryListView(kind: .typeLivePets, session: session, onDismiss: {
                router.presentedRoute = nil
            })
        case .pharmacy:
            PPInventoryListView(kind: .typePetMedicine, session: session, showsCatalogSwitcher: false, onDismiss: {
                router.presentedRoute = nil
            })
            .id(session.uid)
        case .wantedPets:
            WantedPetsHomeView(onDismiss: {
                router.presentedRoute = nil
            })
        case .serviceRequest(let context):
            PPAdminServiceRequestsView(
                canManage: PPServiceManager.shared().currentAdminCanManageServices(),
                notification: context,
                onBack: { router.presentedRoute = nil }
            )
            .id(context)
        case .providerApplications:
            AdminProvidersView(initialTab: .applications) {
                router.presentedRoute = nil
            }
        case .providerSubscription(let profile):
            PPSSubscriptionDetailWrapper(profileId: profile, actorUid: session.uid) {
                router.presentedRoute = nil
            }
            .id(session.uid + "|" + profile)
        case .providerApplication(let applicationID):
            AdminProvidersView(initialTab: .applications, initialApplicationID: applicationID) {
                router.presentedRoute = nil
            }
        case .deliveryAccessRequest(let requestUID):
            AdminProvidersView(initialTab: .applications, initialDeliveryAccessRequestUID: requestUID) {
                router.presentedRoute = nil
            }
        case .providerPlans:
            AdminProvidersView(initialTab: .plans) {
                router.presentedRoute = nil
            }
        case .providerFeatures:
            AdminProvidersView(initialTab: .features) {
                router.presentedRoute = nil
            }
        case .providerAccounting:
            AdminProvidersView(initialTab: .accounting) {
                router.presentedRoute = nil
            }
        case .banners:
            AdminBannersView { router.presentedRoute = nil }
                .id(session.uid)
        case .veterinarians:
            PPVetsListView(onDismiss: {
                router.presentedRoute = nil
            })
        default:
            AdminLegacyRouteView(
                route: route,
                languageCode: Language.currentLanguageCode(),
                onDismiss: { router.presentedRoute = nil }
            )
        }
    }
}

/// Staff support can read its own notice. Payment data and order commands
/// remain behind the separate payments permission and resource checks.
@MainActor
private struct AdminOrderSupportNotice: View {
    let context: PPAdminNotificationContext
    let session: AdminSession
    @ObservedObject var router: AdminRouter

    private struct Notice {
        let orderNumber: String
        let type: String
        let status: String
    }

    @State private var notice: Notice?
    @State private var unavailable = false
    @State private var attempt = 0

    var body: some View {
        VStack(spacing: 0) {
            AdminSovereignNavigationBar(
                title: Language.get("OrderSupport_Title", alter: "Order support request"),
                statusDotColor: nil,
                onBack: { router.presentedRoute = nil }
            ) { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: AdminSpacing.md) {
                    if let notice, isCurrent {
                        Text(verbatim: notice.type)
                            .font(AdminType.title3Bold)
                            .accessibilityAddTraits(.isHeader)
                        field(Language.get("PaymentMgmt_Field_OrderReference", alter: "Order number"), notice.orderNumber)
                        field(Language.get("OrderSupport_RequestID", alter: "Request ID"), context.requestID)
                        field(Language.get("OrderSupport_Status", alter: "Status when submitted"), notice.status)
                        Text(Language.get("OrderSupport_Scope", alter: "Ask the payments team for the current status."))
                            .font(AdminType.footnote)
                            .foregroundStyle(AdminSurface.secondaryText)
                    } else if unavailable || !isCurrent {
                        Text(Language.get("OrderSupport_Unavailable", alter: "This request is unavailable."))
                            .font(AdminType.headline)
                        if isCurrent {
                            Button(Language.get("Retry", alter: "Retry")) { attempt += 1 }
                                .frame(minHeight: 44)
                        }
                    } else {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    }
                    if AdminRoute.notifications.isAuthorized(for: session) {
                        Button(Language.get("OrderSupport_Inbox", alter: "Open notifications")) {
                            router.present(.notifications, session: session)
                        }
                        .frame(minHeight: 44)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(AdminSpacing.screenMargin)
            }
        }
        .background(AdminSurface.background)
        .task(id: attempt) { await load() }
    }

    private func field(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(AdminType.caption).foregroundStyle(AdminSurface.secondaryText)
            Text(verbatim: value).font(AdminType.subheadlineBold).textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }

    private var isCurrent: Bool {
        context.isCurrent && context.targetUID == session.uid &&
            context === router.activeNotification &&
            AdminRoute.orderSupportRequest(context).isAuthorized(for: session)
    }

    private func load() async {
        notice = nil
        unavailable = false
        guard isCurrent else { unavailable = true; return }
        let staff = Firestore.firestore().collection("staff_users").document(session.uid)
        do {
            let authority = try await staff.getDocument(source: .server)
            guard !Task.isCancelled, isCurrent, let data = authority.data() else { unavailable = true; return }
            let currentStaff = PPStaffDoc(dictionary: data, uid: session.uid)
            guard currentStaff.isActive(),
                  currentStaff.isAdmin() || currentStaff.hasAnyPermission(["support.view", "support.manage"]) else {
                unavailable = true
                return
            }
            let document = try await staff.collection("inbox").document(context.notificationID).getDocument(source: .server)
            guard !Task.isCancelled, isCurrent, let row = document.data(),
                  row["targetUserID"] as? String == session.uid,
                  row["notificationId"] as? String == context.notificationID,
                  let meta = row["meta"] as? [String: Any],
                  meta["eventType"] as? String == "staff.support.order_request_created",
                  meta["contextType"] as? String == "order_support_request",
                  meta["orderId"] as? String == context.orderID,
                  meta["requestId"] as? String == context.requestID,
                  let type = meta["requestType"] as? String, !type.isEmpty,
                  let status = meta["requestStatus"] as? String, !status.isEmpty else {
                unavailable = true
                return
            }
            notice = Notice(orderNumber: meta["orderNumber"] as? String ?? context.orderID,
                            type: PPPaymentAdminDisplayTitleForRequestType(type),
                            status: PPPaymentAdminDisplayTitleForRequestStatus(status))
            if row["isRead"] as? Bool != true { context.acknowledgeIfCurrent() }
        } catch {
            if !Task.isCancelled { unavailable = true }
        }
    }
}
