import FirebaseAuth
import SwiftUI
import UIKit

struct AdminSession: Equatable {
    let source: PPAdminSessionSnapshot
    let uid: String
    let displayName: String
    let email: String
    let roleIdentifier: String
    let permissions: Set<String>
    let scope: [String: Any]
    let grantsAllPermissions: Bool

    init(source: PPAdminSessionSnapshot) {
        self.source = source
        uid = source.uid
        displayName = source.displayName
        email = source.email
        roleIdentifier = source.roleIdentifier
        permissions = Set(source.permissions)
        scope = source.scope
        grantsAllPermissions = source.grantsAllPermissions
    }

    func hasPermission(_ permission: String) -> Bool {
        source.hasPermission(permission)
    }

    func hasAnyPermission(_ required: [String]) -> Bool {
        required.isEmpty || source.hasAnyPermission(required)
    }

    var isAdmin: Bool {
        source.isAdmin()
    }

    var hasGlobalScope: Bool {
        grantsAllPermissions || source.hasGlobalScope() || (scope["global"] as? Bool == true) || isAdmin
    }

    var localizedRoleName: String {
        PPAdminSessionBridge.localizedRoleName(for: roleIdentifier)
    }

    var branchId: String? {
        (scope["branchId"] as? String) ?? (scope["branchIds"] as? [String])?.first
    }

    static func == (lhs: AdminSession, rhs: AdminSession) -> Bool {
        lhs.uid == rhs.uid &&
            lhs.roleIdentifier == rhs.roleIdentifier &&
            lhs.permissions == rhs.permissions &&
            lhs.source.canOpenBannerWorkspace == rhs.source.canOpenBannerWorkspace &&
            (lhs.scope as NSDictionary).isEqual(rhs.scope as NSDictionary) &&
            lhs.grantsAllPermissions == rhs.grantsAllPermissions
    }
}

enum AdminSessionState: Equatable {
    case restoring
    case unauthenticated
    case authenticated(AdminSession)
}

@MainActor
final class AdminSessionStore: ObservableObject {
    @Published private(set) var state: AdminSessionState = .restoring
    @Published private(set) var restoreError: String?
    @Published private(set) var accessMessage: String?
    @Published private(set) var languageCode = Language.currentLanguageCode()
    @Published private(set) var isSigningOut = false

    private nonisolated(unsafe) var authHandle: AuthStateDidChangeListenerHandle?
    private nonisolated(unsafe) var observers: [NSObjectProtocol] = []
    private nonisolated(unsafe) var staffObservation: PPAdminSessionObservation?
    private var restoreGeneration = UUID()
    @Published private(set) var restoreInFlight = false {
        didSet {
            guard !restoreInFlight else { return }
            let waiters = notificationOrderSessionWaiters
            notificationOrderSessionWaiters.removeAll()
            for waiter in waiters { waiter.resume() }
        }
    }
    private var notificationOrderSessionWaiters: [CheckedContinuation<Void, Never>] = []
    @Published private(set) var restoreDiagnostic: String?
    private var restoringUID: String?

    init() {
        startObserving()
    }

    deinit {
        if let authHandle { Auth.auth().removeStateDidChangeListener(authHandle) }
        staffObservation?.invalidate()
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    func restoreCurrentSession() {
        guard !isSigningOut else { return }
        guard let authUserUID = Auth.auth().currentUser?.uid else {
            restoreGeneration = UUID()
            restoringUID = nil
            restoreInFlight = false
            restoreError = nil
            restoreDiagnostic = nil
            state = .unauthenticated
            return
        }
        guard !PPAdminLoginInProgress() else { return }
        guard !restoreInFlight || restoringUID != authUserUID else { return }

        let generation = UUID()
        restoreGeneration = generation
        restoringUID = authUserUID
        restoreInFlight = true
        restoreError = nil
        restoreDiagnostic = nil
        accessMessage = nil
        state = .restoring

        PPAdminSessionBridge.restoreCurrentSession { [weak self] snapshot, error in
            Task { @MainActor in
                guard let self, self.restoreGeneration == generation,
                      Auth.auth().currentUser?.uid == authUserUID, !self.isSigningOut else { return }
                self.restoreInFlight = false
                self.restoringUID = nil
                if let error {
                    let nsError = error as NSError
                    if nsError.domain == PPAdminSessionBridgeErrorDomain,
                       nsError.code == PPAdminSessionBridgeErrorCode.unauthorized.rawValue ||
                       nsError.code == PPAdminSessionBridgeErrorCode.disabled.rawValue {
                        self.accessMessage = error.localizedDescription
                        self.signOutAndMarkUnauthenticated()
                    } else {
                        self.restoreError = self.localizedRestoreError(error)
                    }
                    return
                }
                guard let snapshot, snapshot.uid == authUserUID else {
                    self.restoreError = Language.get("StatusUserDocError", alter: nil)
                    return
                }
                let session = AdminSession(source: snapshot)
                NSLog("🛡️  [PPADMIN COMMAND CENTER] Root State: Authenticated -> User: %@ | Role: %@ | Perms: %ld",
                      session.displayName, session.roleIdentifier, session.permissions.count)
                self.state = .authenticated(session)
                self.startStaffObservation(for: session.uid)
                PPStaffAuth.shared().fetchStaffDoc(session.uid) { staffDoc, _ in
                    guard Auth.auth().currentUser?.uid == session.uid else { return }
                    PPBranchContextManager.shared().configure(withStaff: staffDoc) {
                        DispatchQueue.main.async {
                            NotificationCenter.default.post(
                                name: Notification.Name("PPAdminCommandAuthorizationDidChangeNotification"),
                                object: nil
                            )
                            NotificationCenter.default.post(
                                name: Notification.Name.PPActiveBranchDidChange,
                                object: nil
                            )
                        }
                    }
                }
            }
        }
    }

    func refreshAuthorizedSession() {
        guard case .authenticated = state, Auth.auth().currentUser != nil else {
            restoreCurrentSession()
            return
        }
        restoreCurrentSessionPreservingShell()
    }

    /// A push may arrive before or during the foreground App Check/Auth/staff
    /// refresh. Wait for that existing verification instead of reading with
    /// its temporarily cleared staff cache or initiating another refresh.
    func waitForNotificationOrderSession(_ context: PPAdminNotificationContext) async -> Bool {
        while restoreInFlight, context.isCurrent, !isSigningOut {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                notificationOrderSessionWaiters.append(continuation)
            }
        }
        guard !Task.isCancelled, !restoreInFlight, !isSigningOut, restoreError == nil,
              context.isCurrent, case let .authenticated(session) = state,
              session.uid == context.targetUID,
              AdminRoute.paymentOrder(context.orderID).isAuthorized(for: session) else { return false }
        return true
    }

    func signOut() {
        guard !isSigningOut else { return }
        isSigningOut = true
        restoreInFlight = false
        restoreGeneration = UUID()
        restoringUID = nil
        restoreError = nil
        restoreDiagnostic = nil
        staffObservation?.invalidate()
        staffObservation = nil
        Task { @MainActor [weak self] in
            let signOutError: Error?
            do {
                try await PPAdminSessionBridge.signOut()
                signOutError = nil
            } catch {
                signOutError = error
            }
            guard let self else { return }
            self.isSigningOut = false
            if let signOutError {
                self.restoreError = self.localizedRestoreError(signOutError)
                if case let .authenticated(session) = self.state {
                    self.startStaffObservation(for: session.uid)
                }
            } else {
                self.state = .unauthenticated
                BranchContextStore.shared.clear()
            }
        }
    }

    func clearAccessMessage() { accessMessage = nil }

    func updateLanguageCode(_ code: String) {
        let normalized = code.lowercased().hasPrefix("ar") ? "ar" : "en"
        if languageCode != normalized {
            languageCode = normalized
        }
        objectWillChange.send()
    }

    private func localizedRestoreError(_ error: Error) -> String {
        let nsError = error as NSError
        let domain = nsError.domain
        let safeDomain = domain.count <= 80 && domain.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-")).contains($0)
        }
        restoreDiagnostic = (safeDomain ? domain : "Session") + " / " + String(nsError.code)
        NSLog("[AdminSession] verification failed: %@", restoreDiagnostic ?? "Session")
        if domain == "FIRAuthErrorDomain" {
            if [17017, 17021].contains(nsError.code) {
                return Language.get("AdminSession_Reauthenticate", alter: nil)
            }
            if nsError.code == 17005 { return Language.get("StatusAccountDisabled", alter: nil) }
            if nsError.code == 17020 { return Language.get("StatusNetworkError", alter: nil) }
            if nsError.code == 17010 { return Language.get("AdminSession_RateLimited", alter: nil) }
        }
        if domain == "FIRFirestoreErrorDomain", nsError.code == 7 {
            return Language.get("AdminSession_ServerDenied", alter: nil)
        }
        if nsError.domain == "PPStaffSessionVerificationError", nsError.code == 1 {
            return Language.get("StatusAppCheckInvalid", alter: nil)
        }
        let message = error.localizedDescription.lowercased()
        if message.contains("app check") || message.contains("appcheck") || message.contains("attest") {
            return Language.get("StatusAppCheckInvalid", alter: nil)
        }
        if message.contains("network") || message.contains("offline") || message.contains("unavailable") {
            return Language.get("StatusNetworkError", alter: nil)
        }
        return Language.get("StatusFetchClaims", alter: nil)
    }

    private func restoreCurrentSessionPreservingShell() {
        guard !isSigningOut, !PPAdminLoginInProgress(), !restoreInFlight else { return }
        guard let authUserUID = Auth.auth().currentUser?.uid, !authUserUID.isEmpty else {
            state = .unauthenticated
            return
        }

        let generation = UUID()
        restoreGeneration = generation
        restoringUID = authUserUID
        restoreInFlight = true
        PPAdminSessionBridge.restoreCurrentSession { [weak self] snapshot, error in
            Task { @MainActor in
                guard let self, self.restoreGeneration == generation,
                      Auth.auth().currentUser?.uid == authUserUID, !self.isSigningOut else { return }
                self.restoreInFlight = false
                self.restoringUID = nil
                if let error {
                    let nsError = error as NSError
                    if nsError.domain == PPAdminSessionBridgeErrorDomain,
                       nsError.code == PPAdminSessionBridgeErrorCode.unauthorized.rawValue ||
                       nsError.code == PPAdminSessionBridgeErrorCode.disabled.rawValue {
                        self.accessMessage = error.localizedDescription
                        self.signOutAndMarkUnauthenticated()
                    } else {
                        self.restoreError = self.localizedRestoreError(error)
                    }
                    return
                }
                guard let snapshot, snapshot.uid == authUserUID else {
                    self.restoreError = Language.get("StatusUserDocError", alter: nil)
                    return
                }
                self.restoreError = nil
                self.restoreDiagnostic = nil
                self.state = .authenticated(AdminSession(source: snapshot))
            }
        }
    }

    private func startStaffObservation(for uid: String) {
        staffObservation?.invalidate()
        staffObservation = PPAdminSessionBridge.observeCurrentSession { [weak self] snapshot, error in
            Task { @MainActor in
                guard let self else { return }
                guard case let .authenticated(currentSession) = self.state,
                      currentSession.uid == uid else { return }
                if let error {
                    let nsError = error as NSError
                    if nsError.domain == PPAdminSessionBridgeErrorDomain,
                       nsError.code == PPAdminSessionBridgeErrorCode.unauthorized.rawValue ||
                       nsError.code == PPAdminSessionBridgeErrorCode.disabled.rawValue {
                        self.accessMessage = error.localizedDescription
                        self.staffObservation?.invalidate()
                        self.staffObservation = nil
                        self.state = .restoring
                        self.signOutAndMarkUnauthenticated()
                    } else {
                        self.restoreError = self.localizedRestoreError(error)
                        self.staffObservation?.invalidate()
                        self.staffObservation = nil
                        self.state = .restoring
                    }
                    return
                }
                if let snapshot {
                    PPStaffAuth.shared().fetchStaffDoc(uid) { [weak self] staffDoc, staffError in
                        DispatchQueue.main.async {
                            guard let self,
                                  case let .authenticated(activeSession) = self.state,
                                  activeSession.uid == uid else { return }
                            if let staffError {
                                self.restoreError = self.localizedRestoreError(staffError)
                                return
                            }
                            guard let staffDoc, staffDoc.isActive() else {
                                self.accessMessage = Language.get("StatusUserDocError", alter: nil)
                                self.signOutAndMarkUnauthenticated()
                                return
                            }
                            PPBranchContextManager.shared().configure(withStaff: staffDoc) {
                                DispatchQueue.main.async {
                                    guard case let .authenticated(latestSession) = self.state,
                                          latestSession.uid == uid else { return }
                                    self.restoreError = nil
                                    self.state = .authenticated(AdminSession(source: snapshot))
                                    NotificationCenter.default.post(
                                        name: Notification.Name("PPAdminCommandAuthorizationDidChangeNotification"),
                                        object: nil
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func signOutAndMarkUnauthenticated() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performRevokedSignOut()
        }
    }

    private func performRevokedSignOut() async {
        guard !isSigningOut else { return }
        isSigningOut = true
        restoreGeneration = UUID()
        restoringUID = nil
        restoreInFlight = false
        staffObservation?.invalidate()
        staffObservation = nil
        state = .restoring
        do {
            try await PPAdminSessionBridge.signOut()
            state = .unauthenticated
            BranchContextStore.shared.clear()
        } catch {
            restoreError = localizedRestoreError(error)
        }
        isSigningOut = false
    }

    private func startObserving() {
        authHandle = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            Task { @MainActor in
                guard let self else { return }
                if user == nil {
                    self.restoreGeneration = UUID()
                    self.restoringUID = nil
                    self.restoreInFlight = false
                    self.staffObservation?.invalidate()
                    self.staffObservation = nil
                    self.restoreError = nil
                    self.restoreDiagnostic = nil
                    self.state = .unauthenticated
                } else if !PPAdminLoginInProgress() {
                    if case let .authenticated(session) = self.state, session.uid == user?.uid { return }
                    self.restoreCurrentSession()
                }
            }
        }

        let authObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name("UserManagerAuthStateDidChangeNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.restoreCurrentSession() }
        }
        let languageObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name("LanguageDidChangeNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.updateLanguageCode(Language.currentLanguageCode())
        }
        let ppLanguageObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name("PPLanguageDidChangeNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.updateLanguageCode(Language.currentLanguageCode())
        }
        observers = [authObserver, languageObserver, ppLanguageObserver]
    }
}

@MainActor
struct AdminAppRoot: View {
    @ObservedObject var sessionStore: AdminSessionStore
    @ObservedObject var authenticationState: AuthenticationState
    @ObservedObject var router: AdminRouter
    @ObservedObject private var branchStore = BranchContextStore.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var hadAuthenticatedSession = false

    // Notification details can open before their parent list is mounted.
    private var rootIgnoredEdges: Edge.Set {
        if sessionStore.state == .unauthenticated { return [] }
        // Branch Desk owns its edge-to-edge backgrounds. Give its controls the
        // current iPad window's safe area, including during Stage Manager resizing.
        if UIDevice.current.userInterfaceIdiom == .pad, router.presentedRoute == nil,
           case .authenticated = sessionStore.state { return [] }
        if router.presentedRoute?.preservesProviderSafeArea == true { return [] }
        if case .paymentOrder(_)? = router.presentedRoute { return [] }
        if case .serviceRequest(_)? = router.presentedRoute { return [] }
        if case .moderationReport(_)? = router.presentedRoute { return [] }
        return .all
    }

    var body: some View {
        Group {
            switch sessionStore.state {
            case .restoring:
                restoringView
            case .unauthenticated:
                AdminLoginView(state: authenticationState)
            case let .authenticated(session):
                AdminAppShell(session: session, sessionStore: sessionStore, router: router)
                    .fullScreenCover(isPresented: Binding(
                        get: { branchStore.needsBranchSelection },
                        set: { _ in }
                    )) {
                        PPBranchSelectionGateView()
                    }
            }
        }
        .id(sessionStore.languageCode)
        // Login scrolls inside the keyboard and window safe areas.
        .ignoresSafeArea(.all, edges: rootIgnoredEdges)
        .environment(\.layoutDirection, sessionStore.languageCode == "ar" ? .rightToLeft : .leftToRight)
        .environment(\.locale, Locale(identifier: sessionStore.languageCode == "ar" ? "ar_QA" : "en_QA"))
        .onChange(of: sessionStore.languageCode) { _ in
            authenticationState.refreshLanguage()
        }
        .onChange(of: sessionStore.state) { state in
            switch state {
            case .authenticated:
                hadAuthenticatedSession = true
            case .unauthenticated:
                // Keep a recipient-bound launch intent through the first login only.
                // Signing out of an established session clears protected routes.
                router.resetProtectedRoutes(preservingLaunchIntent: !hadAuthenticatedSession)
                hadAuthenticatedSession = false
            case .restoring:
                break
            }
        }
        .onAppear {
            if case .authenticated = sessionStore.state { hadAuthenticatedSession = true }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                sessionStore.refreshAuthorizedSession()
            }
        }
        .alert(
            Language.get("CommandCenter_Access_Denied_Title", alter: nil),
            isPresented: Binding(
                get: { sessionStore.accessMessage != nil },
                set: { if !$0 { sessionStore.clearAccessMessage() } }
            )
        ) {
            Button(Language.get("OK", alter: nil), role: .cancel) { sessionStore.clearAccessMessage() }
        } message: {
            Text(sessionStore.accessMessage ?? "")
        }
    }

    private var restoringView: some View {
        PPSessionRestorationGatewayView(sessionStore: sessionStore)
    }
}

@MainActor
@objcMembers
final class AdminAppRootHostingController: UIViewController {
    private let sessionStore = AdminSessionStore()
    private let authenticationService = AdminAuthenticationService()
    private let router = AdminRouter()
    private var hostingController: UIHostingController<AdminAppRoot>?
    private var authenticationState: AuthenticationState?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppBackground
        authenticationService.attach(presentingViewController: self)

        let authenticationState = AuthenticationState(
            service: authenticationService,
            onAuthenticated: { [weak sessionStore] in sessionStore?.restoreCurrentSession() }
        )
        self.authenticationState = authenticationState

        let host = UIHostingController(rootView: AdminAppRoot(
            sessionStore: sessionStore,
            authenticationState: authenticationState,
            router: router
        ))
        host.view.backgroundColor = .clear
        addChild(host)
        view.addSubview(host.view)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
        hostingController = host
        sessionStore.restoreCurrentSession()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        hostingController?.view.frame = view.bounds
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { [weak self] _ in
            guard let self = self else { return }
            self.view.setNeedsLayout()
            self.view.layoutIfNeeded()
            self.hostingController?.view.frame = CGRect(origin: .zero, size: size)
            self.hostingController?.view.setNeedsLayout()
            self.hostingController?.view.layoutIfNeeded()
        }) { [weak self] _ in
            guard let self = self else { return }
            self.view.setNeedsLayout()
            self.view.layoutIfNeeded()
            self.hostingController?.view.frame = self.view.bounds
            self.hostingController?.view.setNeedsLayout()
            self.hostingController?.view.layoutIfNeeded()
        }
    }

    private func enqueueNotification(_ route: AdminRoute, context: PPAdminNotificationContext) {
        router.enqueueNotification(route, context: context)
        if case let .authenticated(session) = sessionStore.state {
            router.consumePendingRoute(session: session)
        }
    }

    @objc(routeToDriverTaskID:authority:context:)
    func routeToDriverTaskID(_ taskID: String, authority: String, context: PPAdminNotificationContext) {
        guard AdminRouter.validDocumentID(taskID, maximum: 128),
              ["FULFILLMENT_V1", "COMPANY_DELIVERY_REQUEST"].contains(authority) else { return }
        enqueueNotification(.driverTask(authority + ":" + taskID), context: context)
    }

    @objc(routeToModerationReport:)
    func routeToModerationReport(_ context: PPAdminNotificationContext) {
        guard context.moderationReportRef.utf8.count == 64,
              context.notificationID == "review_" + context.moderationReportRef,
              ["content_report", "chat_report"].contains(context.moderationReportType) else { return }
        enqueueNotification(.moderationReport(context), context: context)
    }

    @objc(routeToAdoptionCase:)
    func routeToAdoptionCase(_ context: PPAdminNotificationContext) {
        guard AdminRouter.validDocumentID(context.adoptionCaseID, maximum: context.adoptionCaseType == "handover_issue" ? 400 : 320),
              AdminRouter.validDocumentID(context.notificationID, maximum: 500) else { return }
        let destination: StaffAdoptionDestination
        switch context.adoptionCaseType {
        case "organization": destination = .organization(context.adoptionCaseID)
        case "handover_issue": destination = .handoverIssue(context.adoptionCaseID)
        default: return
        }
        enqueueNotification(.adoptionCase(destination), context: context)
    }

    @objc(routeToServiceRequest:)
    func routeToServiceRequest(_ context: PPAdminNotificationContext) {
        guard context.isServiceRequest, AdminRouter.validDocumentID(context.requestID, maximum: 128),
              AdminRouter.validDocumentID(context.notificationID, maximum: 500) else { return }
        enqueueNotification(.serviceRequest(context), context: context)
    }

    @objc(routeToOrderSupportRequest:)
    func routeToOrderSupportRequest(_ context: PPAdminNotificationContext) {
        guard context.isOrderSupport else { return }
        enqueueNotification(.orderSupportRequest(context), context: context)
    }

    @objc(routeToPaymentOrderID:context:)
    func routeToPaymentOrderID(_ orderID: String, context: PPAdminNotificationContext) {
        guard !context.isOrderSupport, AdminRouter.validDocumentID(orderID), orderID == context.orderID else { return }
        enqueueNotification(.paymentOrder(orderID), context: context)
    }

    @objc(routeToSubscriptionProfile:context:)
    func routeToSubscriptionProfile(_ profile: String, context: PPAdminNotificationContext) {
        guard AdminRouter.validDocumentID(profile, maximum: 240) else { return }
        enqueueNotification(.providerSubscription(profile), context: context)
    }

    @objc(routeToProviderApplicationID:context:)
    func routeToProviderApplicationID(_ applicationID: String, context: PPAdminNotificationContext) {
        guard AdminRouter.validDocumentID(applicationID, maximum: 200) else { return }
        enqueueNotification(.providerApplication(applicationID), context: context)
    }

    @objc(routeToDeliveryAccessRequestUID:context:)
    func routeToDeliveryAccessRequestUID(_ requestUID: String, context: PPAdminNotificationContext) {
        guard AdminRouter.validDocumentID(requestUID, maximum: 128) else { return }
        enqueueNotification(.deliveryAccessRequest(requestUID), context: context)
    }

    @objc(routeToSupportThreadID:context:)
    func routeToSupportThreadID(_ threadID: String, context: PPAdminNotificationContext) {
        guard AdminRouter.validDocumentID(threadID, maximum: 200) else { return }
        enqueueNotification(.supportThread(threadID), context: context)
    }

    private static func applySemanticDirection(_ attr: UISemanticContentAttribute, to rootView: UIView) {
        rootView.semanticContentAttribute = attr
        for subview in rootView.subviews {
            applySemanticDirection(attr, to: subview)
        }
    }

    private static func applySemanticDirection(_ attr: UISemanticContentAttribute, to controller: UIViewController) {
        if let loadedView = controller.viewIfLoaded {
            applySemanticDirection(attr, to: loadedView)
        }
        if let nav = controller as? UINavigationController {
            nav.navigationBar.semanticContentAttribute = attr
        }
        for child in controller.children {
            applySemanticDirection(attr, to: child)
        }
    }

    func refreshForLanguageChange() {
        let isRTL = Language.isRTL()
        let attr: UISemanticContentAttribute = isRTL ? .forceRightToLeft : .forceLeftToRight

        UIView.appearance().semanticContentAttribute = attr
        UINavigationBar.appearance().semanticContentAttribute = attr
        view.window?.semanticContentAttribute = attr
        Self.applySemanticDirection(attr, to: self)

        authenticationState?.refreshLanguage()
        sessionStore.updateLanguageCode(Language.currentLanguageCode())

        if let host = hostingController {
            host.rootView = AdminAppRoot(
                sessionStore: sessionStore,
                authenticationState: authenticationState ?? AuthenticationState(service: authenticationService, onAuthenticated: { [weak sessionStore] in sessionStore?.restoreCurrentSession() }),
                router: router
            )
            Self.applySemanticDirection(attr, to: host)
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
        }
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { .default }
}
