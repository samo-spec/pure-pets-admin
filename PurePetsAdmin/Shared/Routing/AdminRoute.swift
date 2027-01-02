import SwiftUI
import UIKit

enum StaffAdoptionDestination: Hashable, Identifiable {
    case organization(String)
    case handoverIssue(String)

    var id: String {
        switch self {
        case .organization(let id): return "organization:" + id
        case .handoverIssue(let id): return "handover:" + id
        }
    }
}

enum AdminRoute: Hashable, Identifiable {
    case paymentOrder(String)
    case orderSupportRequest(PPAdminNotificationContext)
    case payments
    case paymentSettings
    case fulfillment
    case delivery
    case driverWorkspace
    case driverTask(String)
    case providerApplications
    case providerApplication(String)
    case providerSubscription(String)
    case deliveryAccessRequest(String)
    case providerPlans
    case providerFeatures
    case providerAccounting
    case pointOfSale
    case pointOfSaleHistory
    case proformaInvoices
    case customerManagement
    case users
    case staff
    case account
    case chats
    case supportThread(String)
    case notifications
    case notificationComposer
    case notificationSettings
    case settings
    case accessories
    case food
    case livePets
    case pharmacy
    case wantedPets
    case branches
    case agents
    case accounting
    case audit
    case moderation
    case moderationReport(PPAdminNotificationContext)
    case community
    case adoptionCase(StaffAdoptionDestination)
    case adoptionManager
    case homeControl
    case services
    case serviceRequest(PPAdminNotificationContext)
    case veterinarians
    case categories
    case banners
    case listings
    case hotel
    case pury

    // Provider workspaces and their deep links own native window/keyboard insets.
    // Keep this list shared by the app root and the pushed destination.
    var preservesProviderSafeArea: Bool {
        switch self {
        case .providerApplications, .providerApplication, .providerSubscription,
             .deliveryAccessRequest, .providerPlans, .providerFeatures, .providerAccounting:
            return true
        default:
            return false
        }
    }

    var id: String { payload.map { "\(identifier):\($0)" } ?? identifier }

    var identifier: String {
        switch self {
        case .paymentOrder: return "paymentOrder"
        case .orderSupportRequest: return "orderSupportRequest"
        case .payments: return "payments"
        case .paymentSettings: return "paymentSettings"
        case .fulfillment: return "fulfillment"
        case .driverWorkspace: return "driverWorkspace"
        case .driverTask: return "driverTask"
        case .delivery: return "delivery"
        case .providerApplications: return "providerApplications"
        case .providerApplication: return "providerApplication"
        case .providerSubscription: return "providerSubscription"
        case .deliveryAccessRequest: return "deliveryAccessRequest"
        case .providerPlans: return "providerPlans"
        case .providerFeatures: return "providerFeatures"
        case .providerAccounting: return "providerAccounting"
        case .pointOfSale: return "pos"
        case .pointOfSaleHistory: return "posHistory"
        case .proformaInvoices: return "proformaInvoices"
        case .customerManagement: return "customerManagement"
        case .users: return "users"
        case .staff: return "staff"
        case .account: return "account"
        case .chats: return "chats"
        case .supportThread: return "supportThread"
        case .notifications: return "notifications"
        case .notificationComposer: return "notificationComposer"
        case .notificationSettings: return "notificationSettings"
        case .settings: return "settings"
        case .accessories: return "accessories"
        case .food: return "food"
        case .livePets: return "livePets"
        case .pharmacy: return "pharmacy"
        case .wantedPets: return "wantedPets"
        case .branches: return "branches"
        case .agents: return "agents"
        case .accounting: return "accounting"
        case .audit: return "audit"
        case .moderation: return "moderation"
        case .moderationReport: return "moderationReport"
        case .community: return "community"
        case .adoptionCase: return "adoptionCase"
        case .adoptionManager: return "adoptionManager"
        case .homeControl: return "homeControl"
        case .services: return "services"
        case .serviceRequest: return "serviceRequest"
        case .veterinarians: return "vets"
        case .categories: return "categories"
        case .banners: return "banners"
        case .listings: return "listings"
        case .hotel: return "hotel"
        case .pury: return "pury"
        }
    }

    var payload: String? {
        if case let .paymentOrder(orderID) = self { return orderID }
        if case let .orderSupportRequest(context) = self { return context.notificationID }
        if case let .serviceRequest(context) = self { return context.notificationID }
        if case let .moderationReport(context) = self { return context.notificationID }
        if case let .driverTask(task) = self { return task }
        if case let .adoptionCase(destination) = self { return destination.id }
        if case let .providerApplication(applicationID) = self { return applicationID }
        if case let .providerSubscription(profile) = self { return profile }
        if case let .deliveryAccessRequest(requestUID) = self { return requestUID }
        if case let .supportThread(threadID) = self { return threadID }
        return nil
    }

    var titleKey: String {
        switch self {
        case .paymentOrder, .payments: return "PaymentMgmt_Dashboard_Title"
        case .paymentSettings: return "PaymentMgmt_Dashboard_Settings_Title"
        case .fulfillment: return "Fulfillment_Title"
        case .driverWorkspace, .driverTask: return "Driver_Title"
        case .delivery: return "Delivery_Title"
        case .providerSubscription: return "PartnerSub_DetailTitle"
        case .providerApplications, .providerApplication, .deliveryAccessRequest: return "Providers_Applications_Title"
        case .providerPlans: return "Providers_Plans_Title"
        case .providerFeatures: return "Providers_Features_Title"
        case .providerAccounting: return "Providers_Accounting_Title"
        case .pointOfSale: return "POS_Title"
        case .pointOfSaleHistory: return "POS_History_Title"
        case .proformaInvoices: return "Proforma_Title"
        case .customerManagement: return "POS_Customer_Management_Title"
        case .users: return "UsersSection"
        case .staff: return "Staff_Management"
        case .account: return "EditMyAccount_Title"
        case .chats, .supportThread: return "Chats"
        case .orderSupportRequest: return "OrderSupport_Title"
        case .notifications: return "Notifications"
        case .notificationComposer: return "SendPushNotification"
        case .notificationSettings: return "Notification Settings"
        case .settings: return "Settings"
        case .accessories: return "Manage Accessories"
        case .food: return "manageFood"
        case .livePets: return "Manage Live Pets"
        case .pharmacy: return "PharmacyAdmin_Title"
        case .wantedPets: return "WantedPets_Title"
        case .branches: return "Branches_Title"
        case .agents: return "Agents_Title"
        case .accounting: return "Accounting_Title"
        case .audit: return "Audit_Title"
        case .moderation, .moderationReport: return "Moderation_Title"
        case .community, .adoptionCase: return "Community_Admin_Title"
        case .adoptionManager: return "Operations_AdoptionManager_Title"
        case .homeControl: return "HomeControl_Title"
        case .services: return "Service_Manage_Title"
        case .serviceRequest: return "svc_detail"
        case .veterinarians: return "Vet_Section_Title"
        case .categories: return "Categories_Title"
        case .banners: return "Staff_Module_Banners"
        case .listings: return "Staff_Module_Listings"
        case .hotel: return "Hotel_Title"
        case .pury: return "Pury_Name"
        }
    }

    /// The lane label keeps every destination visibly attached to the
    /// Operations Center taxonomy without changing the destination's production
    /// title or backend responsibility.
    var contextTitleKey: String {
        switch self {
        case .paymentOrder, .payments, .paymentSettings, .fulfillment, .pointOfSale, .pointOfSaleHistory, .proformaInvoices,
             .accessories, .food, .livePets, .pharmacy, .wantedPets:
            return "CommandCenter_Work_Title"
        case .driverWorkspace, .driverTask:
            return "Driver_Title"
        case .delivery, .providerApplications, .providerApplication, .providerSubscription, .deliveryAccessRequest, .providerPlans, .providerFeatures, .providerAccounting,
             .branches, .agents, .homeControl, .services, .serviceRequest, .veterinarians, .moderation, .moderationReport, .community, .adoptionCase, .adoptionManager, .hotel, .pury:
            return "CommandCenter_Operations_Title"
        case .customerManagement, .users:
            return "CommandCenter_People_Title"
        case .staff:
            return "CommandCenter_TeamAccess_Title"
        case .chats, .supportThread, .orderSupportRequest:
            return "CommandCenter_Conversations_Title"
        case .account, .notifications, .notificationComposer, .notificationSettings, .settings,
             .accounting, .audit, .categories, .banners, .listings:
            return "CommandCenter_Tab_More"
        }
    }

    var symbol: String {
        switch self {
        case .paymentOrder, .payments: return "creditcard"
        case .paymentSettings: return "slider.horizontal.3"
        case .fulfillment: return "shippingbox"
        case .driverWorkspace, .driverTask: return "location.north.line"
        case .delivery: return "truck.box"
        case .providerSubscription: return "calendar"
        case .providerApplications, .providerApplication, .deliveryAccessRequest: return "person.badge.plus"
        case .providerPlans: return "list.clipboard"
        case .providerFeatures: return "gearshape.2"
        case .providerAccounting: return "chart.pie"
        case .pointOfSale: return "cart"
        case .pointOfSaleHistory: return "clock.arrow.circlepath"
        case .proformaInvoices: return "doc.text"
        case .customerManagement: return "person.crop.rectangle.stack"
        case .users: return "person.2"
        case .staff: return "person.3.sequence"
        case .account: return "person.crop.circle"
        case .chats, .supportThread, .orderSupportRequest: return "bubble.left.and.bubble.right"
        case .notifications: return "bell"
        case .notificationComposer: return "paperplane"
        case .notificationSettings: return "bell.circle"
        case .settings: return "gearshape"
        case .accessories: return "shippingbox"
        case .food: return "bag"
        case .livePets: return "pawprint"
        case .pharmacy: return "pills"
        case .wantedPets: return "list.clipboard"
        case .branches: return "building.2"
        case .agents: return "person.text.rectangle"
        case .accounting: return "dollarsign.circle"
        case .audit: return "doc.text.magnifyingglass"
        case .moderation, .moderationReport: return "shield.lefthalf.filled"
        case .community, .adoptionCase: return "pawprint.fill"
        case .adoptionManager: return "heart.fill"
        case .homeControl: return "switch.2"
        case .services, .serviceRequest: return "cross.case"
        case .veterinarians: return "stethoscope"
        case .categories: return "square.grid.2x2"
        case .banners: return "square.3.layers.3d.middle.filled"
        case .listings: return "list.bullet.clipboard"
        case .hotel: return "bed.double.fill"
        case .pury: return "sparkles"
        }
    }

    var requiredPermissions: [String] {
        switch self {
        case .paymentOrder, .payments: return ["payments.view", "payments.manage"]
        case .paymentSettings: return ["payments.manage"]
        case .fulfillment: return ["payments.view", "payments.manage", "providers.view"]
        // `payments.manage` is an isolated official-fleet compatibility bridge.
        // New staff grants must use the dedicated delivery permission.
        case .driverWorkspace, .driverTask: return ["delivery.tasks.manage"]
        case .delivery: return ["delivery.view", "delivery.dispatch", "delivery.override", "delivery.cod.reconcile", "payments.manage"]
        case .providerApplications, .providerApplication, .providerSubscription, .providerPlans, .providerFeatures: return ["providers.view", "providers.manage"]
        case .deliveryAccessRequest: return ["iam.staff.create", "delivery.driver.manage"]
        case .providerAccounting: return ["payments.view", "payments.manage"]
        case .pointOfSale: return ["pos.view", "pos.sell"]
        case .pointOfSaleHistory: return ["pos.view", "pos.sell", "pos.history"]
        case .proformaInvoices: return ["pos.view", "pos.sell"]
        case .customerManagement: return ["pos.view", "pos.sell"]
        case .users: return ["users.view", "users.manage", "users.block", "users.features.view", "users.features.manage", "users.subscriptions.view", "users.subscriptions.manage", "users.restrictions.view", "users.restrictions.manage"]
        case .staff: return ["staff.view", "staff.manage"]
        case .account, .settings: return []
        case .chats, .supportThread, .orderSupportRequest: return ["support.view", "support.manage"]
        case .notifications: return ["notifications.view", "support.view", "support.manage", "moderation.view", "moderation.manage"]
        case .notificationComposer: return ["notifications.send"]
        case .notificationSettings: return ["notifications.view", "notifications.send", "support.manage", "moderation.manage", "users.block"]
        case .accessories, .food, .livePets, .pharmacy, .wantedPets: return ["stock.view", "stock.manage"]
        case .branches: return ["branches.view", "branches.manage"]
        case .agents: return ["agents.view", "agents.manage"]
        case .homeControl: return ["settings.view", "settings.manage"]
        case .accounting: return ["accounting.view", "accounting.manage"]
        case .audit: return ["audit.view"]
        case .moderation: return ["moderation.view", "moderation.manage", "listings.moderate"]
        case .moderationReport(let context):
            return context.moderationReportType == "chat_report" ? ["moderation.manage"] : ["moderation.view", "moderation.manage"]
        case .adoptionManager:
            return [
                "community.dashboard.view",
                "community.adoption.moderate",
                "community.application.view",
                "moderation.view",
                "moderation.manage",
                "listings.moderate",
                "listings.view",
                "listings.manage",
                "Adoption"
            ]
        case .adoptionCase(.organization):
            return ["providers.manage", "community.dashboard.view", "community.organization.verify", "community.organization.suspend"]
        case .adoptionCase(.handoverIssue):
            return ["community.moderation.resolve"]
        case .community:
            return [
                "providers.manage",
                "community.dashboard.view",
                "community.adoption.moderate",
                "community.application.view",
                "community.missing.moderate",
                "community.sighting.review",
                "community.match.review",
                "community.organization.verify",
                "community.organization.suspend",
                "community.moderation.resolve",
                "community.moderation.review",
                "community.configuration.manage",
                "community.analytics.view",
                "community.audit.view",
                "moderation.view",
                "moderation.manage",
                "listings.moderate",
                "Adoption"
            ]
        case .services: return ["services.view", "services.manage", "providers.manage", "veterinarians.manage"]
        case .serviceRequest: return ["services.manage"]
        case .veterinarians: return ["veterinarians.view", "veterinarians.manage", "providers.manage", "services.manage"]
        case .categories: return ["categories.view", "categories.manage"]
        case .banners: return ["campaigns.view", "banners.manage"]
        case .listings: return ["listings.view", "listings.manage", "listings.moderate"]
        case .hotel: return ["hotel.view", "hotel.reservations.manage", "hotel.checkin"]
        case .pury: return ["nova.view"]
        }
    }

    var requiredAllPermissions: [String] {
        switch self {
        case .adoptionCase, .moderationReport, .providerSubscription: return ["notifications.view"]
        case .serviceRequest: return ["services.manage", "notifications.view"]
        default:
            return []
        }
    }

    func isAuthorized(for session: AdminSession) -> Bool {
        if self == .banners { return session.source.canOpenBannerWorkspace }
        if case let .moderationReport(context) = self {
            return context.isCurrent && context.targetUID == session.uid && session.hasGlobalScope &&
                ["content_report", "chat_report"].contains(context.moderationReportType) &&
                session.hasAnyPermission(requiredPermissions) && requiredAllPermissions.allSatisfy(session.hasPermission)
        }
        if case .providerSubscription = self {
            return session.hasGlobalScope && session.hasAnyPermission(requiredPermissions)
                && requiredAllPermissions.allSatisfy(session.hasPermission)
        }
        if case .adoptionCase = self {
            return session.hasGlobalScope && session.hasAnyPermission(requiredPermissions)
                && requiredAllPermissions.allSatisfy(session.hasPermission)
        }
        if case let .serviceRequest(context) = self {
            return context.isServiceRequest && context.isCurrent && context.targetUID == session.uid &&
                requiredAllPermissions.allSatisfy(session.permissions.contains) &&
                PPServiceManager.shared().currentAdminCanReceiveServiceNotifications()
        }
        if session.isAdmin || session.grantsAllPermissions {
            return true
        }
        if (session.roleIdentifier == "driver" || session.roleIdentifier == "delivery_driver") &&
           (self == .driverWorkspace || { if case .driverTask = self { return true }; return false }()) {
            return true
        }
        guard session.hasAnyPermission(requiredPermissions),
              requiredAllPermissions.allSatisfy(session.hasPermission) else {
            return false
        }
        return ![.audit, .providerAccounting].contains(self) || session.hasGlobalScope
    }
}

@MainActor
final class AdminRouter: ObservableObject {
    @Published var presentedRoute: AdminRoute? {
        didSet { if presentedRoute == nil { activeNotification = nil } }
    }
    @Published var permissionDenied = false
    private var pending: (route: AdminRoute, context: PPAdminNotificationContext)?
    private(set) var activeNotification: PPAdminNotificationContext?

    func resetProtectedRoutes(preservingLaunchIntent: Bool = false) {
        presentedRoute = nil
        if !preservingLaunchIntent { pending = nil }
        permissionDenied = false
    }

    func canDisplayNotification(for session: AdminSession) -> Bool {
        guard let context = activeNotification else { return true }
        return context.isCurrent && context.targetUID == session.uid
    }

    func present(_ route: AdminRoute, session: AdminSession) {
        guard route.isAuthorized(for: session) else {
            permissionDenied = true
            return
        }
        activeNotification = nil
        presentedRoute = route
    }

    func push(_ route: AdminRoute, session: AdminSession) {
        present(route, session: session)
    }

    func enqueueNotification(_ route: AdminRoute, context: PPAdminNotificationContext) {
        // Keep one complete intent across authentication restoration. Never
        // combine an identifier from one push with a different recipient.
        pending = (route, context)
    }

    func consumePendingRoute(session: AdminSession) {
        guard let intent = pending else { return }
        pending = nil
        let context = intent.context
        guard context.isCurrent, context.targetUID == session.uid else { return }
        if !context.fromInbox, !context.notificationID.isEmpty, let activeNotification,
           activeNotification.isCurrent, activeNotification.targetUID == session.uid,
           activeNotification.notificationID == context.notificationID,
           activeNotification.sessionEpoch == context.sessionEpoch { return }

        var route = intent.route
        if case .orderSupportRequest = route {
            // Older support pushes also used the payment route. Only a current
            // payments reader may open that destination.
            if !context.prefersSupport, AdminRoute.payments.isAuthorized(for: session),
               Self.validDocumentID(context.orderID) {
                route = .paymentOrder(context.orderID)
            } else if !Self.validDocumentID(context.notificationID, maximum: 500) ||
                      !Self.validDocumentID(context.orderID) || !Self.validDocumentID(context.requestID) ||
                      !route.isAuthorized(for: session) {
                route = .notifications
            }
        }
        guard route.isAuthorized(for: session), context.isCurrent else {
            permissionDenied = true
            return
        }
        activeNotification = context
        presentedRoute = route
    }

    static func validDocumentID(_ value: String, maximum: Int = 256) -> Bool {
        !value.isEmpty && value.count <= maximum && value != "." && value != ".." &&
            !value.contains("/") && value == value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct AdminLegacyRouteView: UIViewControllerRepresentable {
    let route: AdminRoute
    let languageCode: String
    let onDismiss: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onDismiss: onDismiss) }

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = PPAdminRouteFactory.viewController(
            routeIdentifier: route.identifier,
            payload: route.payload
        ) ?? unavailableController
        return AdminLegacyRouteContainerController(
            rootViewController: controller,
            route: route,
            dismissTarget: context.coordinator,
            dismissAction: #selector(Coordinator.dismissRoute)
        )
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        (uiViewController as? AdminLegacyRouteContainerController)?
            .refreshLanguageIfNeeded(languageCode)
    }

    private var unavailableController: UIViewController {
        let controller = UIViewController()
        controller.view.backgroundColor = .ppBackground
        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = Language.get("CommandCenter_Route_Unavailable", alter: nil)
        label.textColor = .ppTextSecondary
        label.font = UIFont.preferredFont(forTextStyle: .body)
        label.numberOfLines = 0
        label.textAlignment = .center
        controller.view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerYAnchor.constraint(equalTo: controller.view.centerYAnchor),
            label.leadingAnchor.constraint(equalTo: controller.view.layoutMarginsGuide.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: controller.view.layoutMarginsGuide.trailingAnchor),
        ])
        return controller
    }

    final class Coordinator: NSObject {
        let onDismiss: () -> Void
        init(onDismiss: @escaping () -> Void) { self.onDismiss = onDismiss }
        @objc func dismissRoute() { onDismiss() }
    }
}

internal final class AdminLegacyRouteContainerController: UIViewController, UINavigationControllerDelegate {
    private let rootViewController: UIViewController
    private let route: AdminRoute
    private let dismissTarget: AnyObject
    private let dismissAction: Selector
    private var workflowNavigationController: AdminGlobalNavigationStackController?
    private var appliedLanguageCode: String?

    init(rootViewController: UIViewController,
         route: AdminRoute,
         dismissTarget: AnyObject,
         dismissAction: Selector) {
        self.rootViewController = rootViewController
        self.route = route
        self.dismissTarget = dismissTarget
        self.dismissAction = dismissAction
        super.init(nibName: nil, bundle: nil)
    }

    @objc func dismissWorkflowRoute() {
        _ = (dismissTarget as? NSObject)?.perform(dismissAction)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    /// Routes are pushed by the SwiftUI shell, which owns an outer UIKit
    /// navigation controller. The legacy route container owns the visible
    /// command-center header through its embedded stack, so the outer bar must
    /// stay hidden or its back/add controls are rendered in addition to the
    /// destination's own controls.
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
        navigationController?.pp_enableSwipeToPop()
        workflowNavigationController?.pp_enableSwipeToPop()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Reassert after the SwiftUI push transition. UIKit can otherwise
        // restore the outer bar while attaching the representable controller.
        navigationController?.setNavigationBarHidden(true, animated: false)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let usesClearCanvas = route == .homeControl
        view.backgroundColor = usesClearCanvas ? .clear : .ppBackground
        view.isOpaque = !usesClearCanvas
        view.semanticContentAttribute = Language.isRTL() ? .forceRightToLeft : .forceLeftToRight

        let navigationController = AdminGlobalNavigationStackController(rootViewController: rootViewController)
        workflowNavigationController = navigationController
        PPSetCommandCenterNavigationManaged(navigationController, true)
        navigationController.delegate = self

        AdminConnectedRouteChrome.apply(to: rootViewController, in: navigationController, route: route)

        addChild(navigationController)
        view.addSubview(navigationController.view)
        navigationController.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            navigationController.view.topAnchor.constraint(equalTo: view.topAnchor),
            navigationController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            navigationController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            navigationController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        navigationController.didMove(toParent: self)
    }

    func refreshLanguageIfNeeded(_ languageCode: String) {
        guard appliedLanguageCode != languageCode else { return }
        appliedLanguageCode = languageCode
        guard isViewLoaded else { return }

        let direction = Language.semanticAttributeForCurrentLanguage()
        view.semanticContentAttribute = direction
        workflowNavigationController?.view.semanticContentAttribute = direction

        guard let navigationController = workflowNavigationController,
              let visibleController = navigationController.topViewController else {
            return
        }
        if navigationController.viewControllers.first === visibleController {
            let title = Language.get(route.titleKey, alter: nil)
            visibleController.title = title
            visibleController.navigationItem.title = title
        }
        AdminConnectedRouteChrome.apply(to: visibleController, in: navigationController, route: route)
    }

    func navigationController(_ navigationController: UINavigationController,
                              willShow viewController: UIViewController,
                              animated: Bool) {
        AdminConnectedRouteChrome.apply(to: viewController, in: navigationController, route: route)
    }

    func navigationController(_ navigationController: UINavigationController,
                              didShow viewController: UIViewController,
                              animated: Bool) {
    }
}

private final class AdminGlobalNavigationStackController: UINavigationController {
    override func viewDidLoad() {
        super.viewDidLoad()
        super.setNavigationBarHidden(true, animated: false)
        pp_enableSwipeToPop()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        pp_enableSwipeToPop()
    }

    override func setNavigationBarHidden(_ hidden: Bool, animated: Bool) {
        super.setNavigationBarHidden(true, animated: false)
    }
}

/// Presentation-only chrome for destinations reached from the Command Center.
///
/// The destination controllers remain the owners of data, actions, and nested
/// navigation. This adapter only gives the legacy UIKit stack the same surface,
/// navigation, typography, and direction treatment as the SwiftUI reference
/// shell. Keeping it at the route container boundary prevents unrelated Admin
/// entry points from inheriting the connected-workflow treatment.
@MainActor
private enum AdminConnectedRouteChrome {
    static func apply(to viewController: UIViewController,
                      in navigationController: UINavigationController,
                      route: AdminRoute) {
        let direction: UISemanticContentAttribute = Language.isRTL()
            ? .forceRightToLeft
            : .forceLeftToRight

        viewController.view.semanticContentAttribute = direction
        let usesClearCanvas = route == .homeControl
        let canvasColor: UIColor = usesClearCanvas ? .clear : .ppBackground
        viewController.view.backgroundColor = canvasColor
        viewController.view.isOpaque = !usesClearCanvas
        if viewController.navigationItem.title?.isEmpty != false {
            viewController.navigationItem.title = Language.get(route.titleKey, alter: nil)
        }
        viewController.navigationItem.largeTitleDisplayMode = .never
        navigationController.view.semanticContentAttribute = direction
        navigationController.view.backgroundColor = canvasColor
        navigationController.view.isOpaque = !usesClearCanvas
        navigationController.setNavigationBarHidden(true, animated: false)
        applyPresentation(to: viewController.view,
                          canvasColor: canvasColor,
                          usesClearCanvas: usesClearCanvas)
    }

    private static func applyPresentation(to view: UIView,
                                          canvasColor: UIColor,
                                          usesClearCanvas: Bool) {
        if let tableView = view as? UITableView {
            tableView.backgroundColor = canvasColor
            tableView.isOpaque = !usesClearCanvas
            tableView.separatorColor = .clear
            tableView.separatorStyle = .none
        } else if let collectionView = view as? UICollectionView {
            collectionView.backgroundColor = canvasColor
            collectionView.isOpaque = !usesClearCanvas
        } else if let textField = view as? UITextField {
            textField.tintColor = .ppPrimary
            textField.textColor = .ppTextPrimary
            textField.backgroundColor = textField.backgroundColor ?? .ppSurface
        } else if let textView = view as? UITextView {
            textView.tintColor = .ppPrimary
            textView.textColor = .ppTextPrimary
            textView.backgroundColor = textView.backgroundColor ?? .ppSurface
        } else if let searchBar = view as? UISearchBar {
            searchBar.tintColor = .ppPrimary
        } else if let switchControl = view as? UISwitch {
            switchControl.onTintColor = .ppPrimary
            switchControl.tintColor = .ppSurfaceBorder
        } else if let activityIndicator = view as? UIActivityIndicatorView {
            activityIndicator.color = .ppPrimary
        }

        for child in view.subviews {
            applyPresentation(to: child,
                              canvasColor: canvasColor,
                              usesClearCanvas: usesClearCanvas)
        }
    }
}

// MARK: - Workflow Route Dismissal & Fallback Navigation

extension UIViewController {
    @objc public func pp_dismissWorkflowRouteIfPossible() -> Bool {
        if let container = self as? AdminLegacyRouteContainerController {
            container.dismissWorkflowRoute()
            return true
        }
        var current: UIViewController? = self
        while let parent = current?.parent ?? current?.presentingViewController {
            if let container = parent as? AdminLegacyRouteContainerController {
                container.dismissWorkflowRoute()
                return true
            }
            current = parent
        }
        return false
    }
}

@objc(PPAdminNavigationFallback)
@MainActor
public final class PPAdminNavigationFallback: NSObject {
    @objc(popOrDismissFrom:)
    public static func popOrDismiss(from viewController: UIViewController?) {
        if let vc = viewController {
            if vc.pp_dismissWorkflowRouteIfPossible() {
                return
            }
            if let nav = vc.navigationController, nav.viewControllers.count > 1 {
                nav.popViewController(animated: true)
                return
            }
            if let presenting = vc.presentingViewController {
                vc.dismiss(animated: true)
                return
            }
            if let nav = vc.navigationController, let presenting = nav.presentingViewController {
                nav.dismiss(animated: true)
                return
            }
        }

        // Global fallback via key window's top view controller
        guard let topVC = keyWindowTopViewController() else {
            return
        }

        if topVC.pp_dismissWorkflowRouteIfPossible() {
            return
        } else if let nav = topVC.navigationController, nav.viewControllers.count > 1 {
            nav.popViewController(animated: true)
        } else if let nav = topVC as? UINavigationController, nav.viewControllers.count > 1 {
            nav.popViewController(animated: true)
        } else if let presenting = topVC.presentingViewController {
            topVC.dismiss(animated: true)
        } else if let nav = topVC.navigationController, let presenting = nav.presentingViewController {
            nav.dismiss(animated: true)
        }
    }

    @objc
    public static func popOrDismiss() {
        popOrDismiss(from: nil)
    }

    @objc
    public static func keyWindowTopViewController() -> UIViewController? {
        guard let windowScene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })
            ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
              let window = windowScene.windows.first(where: { $0.isKeyWindow }) ?? windowScene.windows.first else {
            return nil
        }
        return topViewController(from: window.rootViewController)
    }

    @objc(topViewControllerFrom:)
    public static func topViewController(from root: UIViewController?) -> UIViewController? {
        if let presented = root?.presentedViewController {
            return topViewController(from: presented)
        }
        if let navigation = root as? UINavigationController {
            return topViewController(from: navigation.visibleViewController ?? navigation.topViewController)
        }
        if let tabs = root as? UITabBarController {
            return topViewController(from: tabs.selectedViewController)
        }
        if let children = root?.children, let lastChild = children.last {
            return topViewController(from: lastChild)
        }
        return root
    }

    @objc(presentOrPush:from:)
    public static func presentOrPush(_ targetVC: UIViewController, from sourceVC: UIViewController? = nil) {
        let fromVC = sourceVC ?? keyWindowTopViewController()
        guard let fromVC = fromVC else { return }

        if let nav = fromVC as? UINavigationController {
            nav.pushViewController(targetVC, animated: true)
        } else if let nav = fromVC.navigationController {
            nav.pushViewController(targetVC, animated: true)
        } else {
            targetVC.modalPresentationStyle = .fullScreen
            fromVC.present(targetVC, animated: true)
        }
    }
}
