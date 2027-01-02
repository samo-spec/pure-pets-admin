import SwiftUI
//غادة بت عوضية
@MainActor
struct AdminAppShell: View {
    let session: AdminSession
    @ObservedObject var sessionStore: AdminSessionStore
    @ObservedObject var router: AdminRouter

    @State private var selectedTab: AdminTab = .command
    // The UIKit host can have no scene restoration store. Keep live choices
    // above the tab switch so taps and tab changes work independently of it.
    @State private var workSection = "StaffTab_Checkout"
    @State private var peopleScope = "BranchDesk_POSCustomers"
    @State private var operationsPath = "StaffTab_Partners"
    @State private var restoredStaffTabs = false
    @SceneStorage("admin.work.openSection") private var savedWorkSection: String?
    @SceneStorage("admin.people.scope") private var savedPeopleScope: String?
    @SceneStorage("admin.operations.path") private var savedOperationsPath: String?

    @State private var measuredDockHeight: CGFloat = 0
    @State private var commandShowsNestedWorkflow = false
    @State private var showingPurySheet = false
    @State private var showingOperationsCenter = false
    @State private var scrollProgress: CGFloat = 0.0
    @State private var tabScrollProgress: [AdminTab: CGFloat] = [:]
    @StateObject private var commandState: CommandCenterState
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var availableTabs: [AdminTab] {
        let tabs = AdminTab.allCases.filter { $0.isAuthorized(for: session) }
        return tabs.isEmpty ? [.more] : tabs
    }

    init(session: AdminSession, sessionStore: AdminSessionStore, router: AdminRouter) {
        self.session = session
        self.sessionStore = sessionStore
        self.router = router
        _commandState = StateObject(wrappedValue: CommandCenterState(
            session: session, includesDeskOrders: UIDevice.current.userInterfaceIdiom == .pad
        ))
        UITabBar.appearance().isHidden = true

        let authorized = AdminTab.allCases.filter { $0.isAuthorized(for: session) }
        let initialTab: AdminTab
        if session.roleIdentifier == "driver" || session.roleIdentifier == "delivery_driver" {
            initialTab = authorized.contains(.driver) ? .driver : (authorized.first ?? .more)
        } else {
            initialTab = authorized.first ?? .more
        }
        _selectedTab = State(initialValue: initialTab)
    }

    private var shellLayoutDirection: LayoutDirection {
        sessionStore.languageCode == "ar" ? .rightToLeft : .leftToRight
    }

    private var shellLocale: Locale {
        Locale(identifier: sessionStore.languageCode == "ar" ? "ar_QA" : "en_QA")
    }

    var body: some View {
        NavigationView {
            shellContent
                .navigationBarHidden(true)
                .environment(\.layoutDirection, shellLayoutDirection)
                .environment(\.locale, shellLocale)
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .environment(\.layoutDirection, shellLayoutDirection)
        .environment(\.locale, shellLocale)
    }

    private var shellContent: some View {
        GeometryReader { shellGeometry in
            let screenWidth = shellGeometry.size.width
            let isPad = UIDevice.current.userInterfaceIdiom == .pad
            Group {
                if isPad {
                    AdminBranchDesk(
                        session: session, router: router, commandState: commandState,
                        selectedTab: $selectedTab, tabs: availableTabs,
                        isSigningOut: sessionStore.isSigningOut,
                        openOperationsCenter: { showingOperationsCenter = true },
                        logout: promptLogoutConfirmation
                    )
                    .fullScreenCover(isPresented: $showingOperationsCenter, onDismiss: {
                        commandShowsNestedWorkflow = false
                        if AdminTab.command.isAuthorized(for: session) { commandState.refresh() }
                    }) {
                        operationsCenter
                            .environment(\.layoutDirection, shellLayoutDirection)
                            .environment(\.locale, shellLocale)
                    }
                } else {
                    phoneShell(screenWidth: screenWidth)
                }
            }
            .onPreferenceChange(SovereignDockHeightKey.self) { height in
                if abs(measuredDockHeight - height) > 1 { measuredDockHeight = height }
            }
            .tint(AdminSurface.primary)
            .background(routePushLink)
        }
        .fullScreenCover(isPresented: $showingPurySheet) {
            PuryAssistantSheetView(
                session: session,
                router: router,
                screenContext: currentPuryScreenContext()
            )
            .environment(\.layoutDirection, shellLayoutDirection)
            .environment(\.locale, shellLocale)
        }
        .onPreferenceChange(PPNavScrollOffsetPreferenceKey.self) { offset in
            let progress = min(max(-offset / 70.0, 0.0), 1.0)
            DispatchQueue.main.async {
                tabScrollProgress[selectedTab] = progress
                withAnimation(.interpolatingSpring(stiffness: 220, damping: 26)) {
                    scrollProgress = progress
                }
            }
        }
        .onReceive(
            NotificationCenter.default
                .publisher(for: NSNotification.Name("PPAdminRootScrollDidUpdateNotification"))
                .receive(on: RunLoop.main)
        ) { notif in
            if let progressNum = notif.userInfo?["progress"] as? NSNumber {
                let progress = CGFloat(progressNum.doubleValue)
                DispatchQueue.main.async {
                    tabScrollProgress[selectedTab] = progress
                    withAnimation(.interpolatingSpring(stiffness: 220, damping: 26)) {
                        scrollProgress = progress
                    }
                }
            }
        }
        .alert(Language.get("CommandCenter_Permission_Denied_Title", alter: nil), isPresented: $router.permissionDenied) {
            Button(Language.get("OK", alter: nil), role: .cancel) {}
        } message: {
            Text(Language.get("CommandCenter_Permission_Denied_Message", alter: nil))
        }
        .onAppear {
            if session.roleIdentifier == "driver" || session.roleIdentifier == "delivery_driver" {
                if availableTabs.contains(.driver) {
                    selectedTab = .driver
                }
            } else if !availableTabs.contains(selectedTab) {
                selectedTab = availableTabs.first ?? .more
            }
            router.consumePendingRoute(session: session)
        }
        .onChange(of: selectedTab) { tab in
            if tab != .command && AdminTab.command.isAuthorized(for: session) {
                commandState.loadIfNeeded()
            }
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                scrollProgress = tabScrollProgress[tab] ?? 0.0
            }
        }
        .onChange(of: router.presentedRoute) { _, route in
            if route != nil, showingOperationsCenter { showingOperationsCenter = false }
        }
        .onChange(of: session) { updatedSession in
            commandState.updateSession(updatedSession)
            if !AdminTab.command.isAuthorized(for: updatedSession) {
                showingOperationsCenter = false
            }
            let updatedTabs = AdminTab.allCases.filter { $0.isAuthorized(for: updatedSession) }
            if updatedSession.roleIdentifier == "driver" || updatedSession.roleIdentifier == "delivery_driver" {
                if updatedTabs.contains(.driver) {
                    selectedTab = .driver
                }
            } else if !updatedTabs.contains(selectedTab) {
                selectedTab = updatedTabs.first ?? .more
            }
            guard let route = router.presentedRoute else { return }
            if !route.isAuthorized(for: updatedSession) || !router.canDisplayNotification(for: updatedSession) {
                router.presentedRoute = nil
            }
        }
        .onReceive(
            NotificationCenter.default
                .publisher(for: NSNotification.Name.PPActiveBranchDidChange)
                .receive(on: RunLoop.main)
        ) { _ in
            // Branch Desk observes the synchronized branch store directly.
            if UIDevice.current.userInterfaceIdiom != .pad, AdminTab.command.isAuthorized(for: session) {
                commandState.refresh()
            }
        }
    }

    // The live center retains the existing UIKit stack, staff actions, and
    // specialized POS, inventory and care tools behind the overview.
    @ViewBuilder private var operationsCenter: some View {
        if AdminTab.command.isAuthorized(for: session) {
            VStack(spacing: 0) {
                if !commandShowsNestedWorkflow {
                    HStack {
                        Button { showingOperationsCenter = false } label: {
                            Label(Language.get(AdminTab.command.titleKey, alter: nil), systemImage: "chevron.backward")
                                .font(AdminType.headline)
                                .frame(minHeight: 44)
                        }
                        Spacer()
                        Text(Language.get("CommandCenter_Title", alter: nil))
                            .font(AdminType.headline)
                    }
                    .padding(.horizontal, 20)
                    .background(AdminSurface.surface)
                }
                AdminCommandOrbitDashboard(
                    session: session, languageCode: sessionStore.languageCode,
                    onNavigationDepthChanged: { commandShowsNestedWorkflow = $0 }
                )
            }
        }
    }

    private func phoneShell(screenWidth: CGFloat) -> some View {
        return ZStack(alignment: .bottom) {
            Group {
                switch selectedTab {
                case .driver:
                    AdminDriverWorkspaceView(session: session, router: router)
                        .id(session.uid)
                        .ignoresSafeArea()
                case .command:
                    AdminCommandOrbitDashboard(
                        session: session,
                        languageCode: sessionStore.languageCode,
                        onNavigationDepthChanged: { commandShowsNestedWorkflow = $0 }
                    )
                    .ignoresSafeArea()

                case .work:
                    AdminWorkDeckView(session: session, router: router, commandState: commandState, expanded: $workSection)
                        .ignoresSafeArea()

                case .operations:
                    AdminOperationsDeckView(session: session, router: router, commandState: commandState, path: $operationsPath)
                        .ignoresSafeArea()

                case .customers:
                    AdminPeopleDeckView(session: session, router: router, scope: $peopleScope)
                        .ignoresSafeArea()

                case .more:
                    AdminMoreView(
                        session: session,
                        router: router,
                        isSigningOut: sessionStore.isSigningOut,
                        onLogout: { promptLogoutConfirmation() },
                        onOpenCommand: { if AdminTab.command.isAuthorized(for: session) { selectedTab = .command } }
                    )
                    .ignoresSafeArea()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.adminDockClearance, max(104, measuredDockHeight + 8))

            if isPuryFloatingAffordanceVisible {
                puryFloatingAffordance
                    .padding(.bottom, puryFloatingBottomClearance)
                    .padding(.trailing, 16)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }

            if !(selectedTab == .command && commandShowsNestedWorkflow) && router.presentedRoute != .pury {
                V6GlobalTabBar(
                    selectedTab: $selectedTab,
                    tabs: availableTabs,
                    session: session,
                    languageCode: sessionStore.languageCode,
                    availableWidth: screenWidth,
                    bottomSafeAreaInset: puryBottomSafeAreaInset
                )
            }
        }
        .ignoresSafeArea()
        .onAppear {
            guard !restoredStaffTabs else { return }
            restoredStaffTabs = true
            // An empty work section intentionally means all sections are closed.
            if let savedWorkSection { workSection = savedWorkSection }
            if let savedPeopleScope { peopleScope = savedPeopleScope }
            if let savedOperationsPath { operationsPath = savedOperationsPath }
        }
        .onChange(of: workSection) { _, value in savedWorkSection = value }
        .onChange(of: peopleScope) { _, value in savedPeopleScope = value }
        .onChange(of: operationsPath) { _, value in savedOperationsPath = value }
    }

    /// Module routes are full screens, so the shell pushes them instead of
    /// presenting another modal layer. Dedicated sheets and transient system
    /// presenters remain owned by their existing call sites.
    private var routePushLink: some View {
        NavigationLink(
            destination: routeDestination,
            isActive: Binding(
                get: { router.presentedRoute != nil },
                set: { isActive in
                    if !isActive {
                        router.presentedRoute = nil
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
    private var routeDestination: some View {
        if let route = router.presentedRoute, router.canDisplayNotification(for: session) {
            let usesDetailSafeArea: Bool = {
                if route.preservesProviderSafeArea { return true }
                if case .users = route { return true }
                if case .paymentOrder = route { return true }
                if case .serviceRequest = route { return true }
                if case .moderationReport = route { return true }
                if case .adoptionCase = route { return true }
                if case .categories = route { return true }
                return false
            }()
            AdminRouteDestinationView(route: route, session: session, router: router, notificationSessionStore: sessionStore)
                .navigationTitle("")
                .navigationBarTitleDisplayMode(.inline)
                .navigationBarBackButtonHidden(true)
                .navigationBarHidden(true)
                .toolbar(.hidden, for: .navigationBar)
                // Inventory owns its edge behavior per lane: the pharmacy
                // respects native insets; the existing lanes extend internally.
                .ignoresSafeArea(edges: (usesDetailSafeArea || [.delivery, .proformaInvoices, .customerManagement, .accessories, .food, .livePets, .pharmacy, .moderation].contains(route)) ? [] : .all)
        } else {
            EmptyView()
        }
    }

    @ViewBuilder
    private func tabLabel(_ tab: AdminTab) -> some View {
        Label(Language.get(tab.titleKey, alter: nil), systemImage: tab.symbol)
    }

    private func available(_ routes: [AdminRoute]) -> [AdminRoute] {
        routes.filter { $0.isAuthorized(for: session) }
    }

    // MARK: - Pury Operational Assistant

    private var puryBottomSafeAreaInset: CGFloat {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap { $0.windows }.first(where: { $0.isKeyWindow }) ?? scenes.flatMap { $0.windows }.first
        let bottom = window?.safeAreaInsets.bottom ?? 0
        return max(bottom, 10)
    }

    private var puryFloatingBottomClearance: CGFloat {
        max(puryBottomSafeAreaInset + 56, measuredDockHeight) + 18
    }

    // MARK: - Pury Operational Assistant Launcher (Circular FAB)
    // Temporary toggle: hide floating Pury circle button on Admin Home during UI/layout review.
    private static let isPuryFloatingButtonVisibleOnAdminHome: Bool = false
    private static let isPuryFloatingAffordanceGloballyVisible: Bool = true

    private var isPuryFloatingAffordanceVisible: Bool {
        guard Self.isPuryFloatingAffordanceGloballyVisible else { return false }
        guard session.hasPermission("nova.view") else { return false }
        if selectedTab == .command {
            return Self.isPuryFloatingButtonVisibleOnAdminHome && !commandShowsNestedWorkflow
        }
        return true
    }

    // Note: PuryBrand.primary and PuryBrand.glow are preserved for assistant identity contract.
    private var puryFloatingAffordance: some View {
        Button {
            router.push(.pury, session: session)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        } label: {
            ZStack {
                // Frosted neutral circular glass base — ultraThinMaterial only, never clearGlass
                Circle()
                    .fill(.ultraThinMaterial)

                // Centered circular PuryAvatar with ultraThinMaterial glass background and status ring
                PuryAvatar(
                    size: 46,
                    isLiving: true,
                    isThinking: false,
                    showStatusRing: true,
                    showAmbientAura: false,
                    useGlassBackground: true
                )
            }
            .frame(width: 54, height: 54)
            .clipShape(Circle())
            .overlay(
                Circle()
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.45),
                                Color.white.opacity(0.14),
                                Color.clear
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
            .shadow(
                color: Color.black.opacity(0.14),
                radius: 10,
                x: 0,
                y: 5
            )
            .shadow(
                color: Color.black.opacity(0.06),
                radius: 3,
                x: 0,
                y: 1
            )
        }
        .buttonStyle(PuryFloatingActionPressStyle())
        .accessibilityLabel(Language.get("Pury_AI_Assistant", alter: "مساعد بيوري الذكي"))
        
    }

    private struct PuryFloatingActionPressStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
                .animation(.spring(response: 0.25, dampingFraction: 0.72), value: configuration.isPressed)
        }
    }

    private func currentPuryScreenContext() -> PuryScreenContext {
        let activeBranchID = BranchContextStore.shared.activeBranch?.branchID
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let defaultBranchID = BranchContextStore.shared.systemDefaultBranch?.branchID
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let scopeBranchID = (session.scope["defaultBranchId"] as? String)
            ?? (session.scope["branchId"] as? String)
            ?? (session.scope["branch"] as? String)
        let branchId = [activeBranchID, defaultBranchID, scopeBranchID]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty && $0 != "main_store" && $0 != "all_branches" }
        if let route = router.presentedRoute {
            switch route {
            case .hotel:
                return PuryScreenContext(screen: "hotel", route: "hotel", branchId: branchId)
            case .paymentOrder(let orderId):
                return PuryScreenContext(screen: "paymentOrder", route: "paymentOrder", branchId: branchId, entityType: "Orders", entityId: orderId)
            case .accessories:
                return PuryScreenContext(screen: "accessories", route: "accessories", branchId: branchId, entityType: "petAccessories")
            case .livePets:
                return PuryScreenContext(screen: "livePets", route: "livePets", branchId: branchId, entityType: "petAccessories")
            case .food:
                return PuryScreenContext(screen: "food", route: "food", branchId: branchId, entityType: "petAccessories")
            case .pharmacy:
                return PuryScreenContext(screen: "pharmacy", route: "pharmacy", branchId: branchId, entityType: "petAccessories")
            case .users:
                return PuryScreenContext(screen: "users", route: "users", branchId: branchId, entityType: "UsersCol")
            case .staff:
                return PuryScreenContext(screen: "staff", route: "staff", branchId: branchId, entityType: "staff_users")
            case .branches:
                return PuryScreenContext(screen: "branches", route: "branches", branchId: branchId, entityType: "branches")
            default:
                return PuryScreenContext(screen: route.identifier, route: route.identifier, branchId: branchId)
            }
        }
        return PuryScreenContext(screen: selectedTab.rawValue, route: selectedTab.rawValue, branchId: branchId)
    }

    // MARK: - Logout Confirmation (PPAlertHelper)

    private func promptLogoutConfirmation() {
        PPAlertHelper.showConfirmation(
            in: nil,
            title: Language.get("Logout_Confirm_Title", alter: "تسجيل الخروج"),
            subtitle: Language.get("Logout_Confirm_Message", alter: "هل أنت متأكد من رغبتك في تسجيل الخروج من لوحة التحكم؟"),
            confirmButton: Language.get("Logout", alter: "تسجيل الخروج"),
            cancelButton: Language.get("Cancel", alter: "إلغاء"),
            icon: UIImage(systemName: "rectangle.portrait.and.arrow.right.fill"),
            confirmBlock: { _, didConfirm in
                guard didConfirm else { return }
                sessionStore.signOut()
            },
            cancelBlock: nil
        )
    }
}

@MainActor
private struct AdminCommandOrbitDashboard: UIViewControllerRepresentable {
    let session: AdminSession
    let languageCode: String
    let onNavigationDepthChanged: (Bool) -> Void

    func makeUIViewController(context: Context) -> AdminCommandOrbitContainerController {
        let controller = AdminCommandOrbitContainerController()
        controller.onNavigationDepthChanged = onNavigationDepthChanged
        return controller
    }

    func updateUIViewController(_ controller: AdminCommandOrbitContainerController, context: Context) {
        controller.onNavigationDepthChanged = onNavigationDepthChanged
        controller.refresh(session: session, languageCode: languageCode)
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
    }
}

private final class AdminCommandOrbitContainerController: UIViewController, UINavigationControllerDelegate {
    var onNavigationDepthChanged: ((Bool) -> Void)?
    private let dashboard = PPAdminCreateCommandSpineDashboardController()
    private var workflowNavigationController: AdminCommandOrbitNavigationController?
    private var appliedLanguageCode: String?
    private var appliedSession: AdminSession?
    private var authorizationRefreshGeneration = 0

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppBackground
        view.semanticContentAttribute = Language.semanticAttributeForCurrentLanguage()

        let navigationController = AdminCommandOrbitNavigationController(rootViewController: dashboard)
        workflowNavigationController = navigationController
        PPSetCommandCenterNavigationManaged(navigationController, true)
        navigationController.delegate = self
        applyGlobalNavigationPresentation(to: dashboard, in: navigationController)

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

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        workflowNavigationController?.view.frame = view.bounds
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { [weak self] _ in
            guard let self = self else { return }
            self.view.setNeedsLayout()
            self.view.layoutIfNeeded()
            self.workflowNavigationController?.view.frame = CGRect(origin: .zero, size: size)
            self.workflowNavigationController?.view.setNeedsLayout()
            self.workflowNavigationController?.view.layoutIfNeeded()
        }) { [weak self] _ in
            guard let self = self else { return }
            self.view.setNeedsLayout()
            self.view.layoutIfNeeded()
            self.workflowNavigationController?.view.frame = self.view.bounds
            self.workflowNavigationController?.view.setNeedsLayout()
            self.workflowNavigationController?.view.layoutIfNeeded()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        workflowNavigationController?.viewWillAppear(animated)
        PPAdminRefreshCommandSpineDashboard(dashboard)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        refreshBottomDockLanguage()
        applyBottomDockPolish()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyBottomDockPolish()
    }

    /// Refines only the system-owned TabView appearance. The five stable tab
    /// identifiers, selection state, symbols, labels, and routing stay owned by
    /// `AdminAppShell` and `AdminTab`.
    private func applyBottomDockPolish() {
        guard let tabBarController else { return }
        let tabBar = tabBarController.tabBar

        tabBarController.view.backgroundColor = .ppBackground
        tabBar.backgroundColor = .clear
        tabBar.isTranslucent = true
        tabBar.tintColor = .ppPrimary
        tabBar.unselectedItemTintColor = .ppTextSecondary

        let appearance = (tabBar.standardAppearance.copy() as? UITabBarAppearance)
            ?? UITabBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.backgroundEffect = UIBlurEffect(style: .systemUltraThinMaterial)
        appearance.backgroundColor = UIColor.ppBackground.withAlphaComponent(0.48)
        appearance.shadowColor = UIColor.clear

        let normalBaseFont = UIFont(name: "Beiruti-Medium", size: 11)
            ?? UIFont.systemFont(ofSize: 11, weight: .medium)
        let selectedBaseFont = UIFont(name: "Beiruti-Bold", size: 11)
            ?? UIFont.systemFont(ofSize: 11, weight: .semibold)
        let fontMetrics = UIFontMetrics(forTextStyle: .caption2)
        let normalFont = fontMetrics.scaledFont(for: normalBaseFont, maximumPointSize: 13)
        let selectedFont = fontMetrics.scaledFont(for: selectedBaseFont, maximumPointSize: 13)

        for itemAppearance in [
            appearance.stackedLayoutAppearance,
            appearance.inlineLayoutAppearance,
            appearance.compactInlineLayoutAppearance,
        ] {
            itemAppearance.normal.iconColor = .ppTextSecondary
            itemAppearance.normal.titleTextAttributes = [
                .font: normalFont,
                .foregroundColor: UIColor.ppTextSecondary,
            ]
            itemAppearance.selected.iconColor = .ppPrimary
            itemAppearance.selected.titleTextAttributes = [
                .font: selectedFont,
                .foregroundColor: UIColor.ppPrimary,
            ]
        }

        tabBar.standardAppearance = appearance
        tabBar.scrollEdgeAppearance = appearance
    }

    /// Updates presentation metadata in place so a language switch never
    /// rebuilds the tab controller or its stateful child workflows.
    private func refreshBottomDockLanguage() {
        guard let tabBarController, let items = tabBarController.tabBar.items else { return }

        let direction = Language.semanticAttributeForCurrentLanguage()
        tabBarController.view.semanticContentAttribute = direction
        tabBarController.tabBar.semanticContentAttribute = direction

        for (item, tab) in zip(items, AdminTab.allCases) {
            let title = Language.get(tab.titleKey, alter: nil)
            item.title = title
            item.accessibilityLabel = title
        }

        tabBarController.tabBar.setNeedsLayout()
        tabBarController.tabBar.layoutIfNeeded()
    }

    func refresh(session: AdminSession, languageCode: String) {
        let authorizationChanged = appliedSession != session
        appliedSession = session
        let languageChanged = appliedLanguageCode != languageCode
        appliedLanguageCode = languageCode

        let direction = Language.semanticAttributeForCurrentLanguage()
        view.semanticContentAttribute = direction
        view.backgroundColor = .ppBackground
        workflowNavigationController?.view.semanticContentAttribute = direction
        workflowNavigationController?.view.backgroundColor = .ppBackground
        workflowNavigationController?.topViewController?.view.semanticContentAttribute = direction
        workflowNavigationController?.topViewController?.view.backgroundColor = .ppBackground
        refreshBottomDockLanguage()
        applyBottomDockPolish()

        if authorizationChanged, dashboard.isViewLoaded {
            authorizationRefreshGeneration &+= 1
            let generation = authorizationRefreshGeneration
            DispatchQueue.main.async { [weak self] in
                guard let self,
                      self.authorizationRefreshGeneration == generation,
                      self.appliedSession == session else {
                    return
                }
                PPAdminRefreshCommandSpineDashboard(self.dashboard)
                NotificationCenter.default.post(
                    name: Notification.Name("PPAdminCommandAuthorizationDidChangeNotification"),
                    object: self.dashboard
                )
            }
        }

        guard languageChanged else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.appliedLanguageCode == languageCode else { return }
            self.refreshBottomDockLanguage()
            self.applyBottomDockPolish()
        }
    }

    private func applyGlobalNavigationPresentation(to viewController: UIViewController,
                                                   in navigationController: UINavigationController) {
        let direction = Language.semanticAttributeForCurrentLanguage()
        viewController.view.semanticContentAttribute = direction
        viewController.view.backgroundColor = .ppBackground
        navigationController.view.semanticContentAttribute = direction
        navigationController.view.backgroundColor = .ppBackground
        navigationController.setNavigationBarHidden(true, animated: false)
        viewController.extendedLayoutIncludesOpaqueBars = true
        viewController.edgesForExtendedLayout = .all
    }

    func navigationController(_ navigationController: UINavigationController,
                              willShow viewController: UIViewController,
                              animated: Bool) {
        onNavigationDepthChanged?(navigationController.viewControllers.first !== viewController)
        applyGlobalNavigationPresentation(to: viewController, in: navigationController)
    }

    func navigationController(_ navigationController: UINavigationController,
                              didShow viewController: UIViewController,
                              animated: Bool) {
        onNavigationDepthChanged?(navigationController.viewControllers.first !== viewController)
    }
}

private final class AdminCommandOrbitNavigationController: UINavigationController {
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

// MARK: - Admin workspace tabs

private enum AdminShellMetric {
    static let pageMargin: CGFloat = 20
    static let groupRadius: CGFloat = 22
    static let compactRadius: CGFloat = 16
    static let rowMinimumHeight: CGFloat = 68
}

// SOV11 — workspace rail. Keep the existing shell binding as the only selection owner.
private struct SovereignDockHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct AdminDockClearanceKey: EnvironmentKey {
    static let defaultValue: CGFloat = 104
}

private extension EnvironmentValues {
    var adminDockClearance: CGFloat {
        get { self[AdminDockClearanceKey.self] }
        set { self[AdminDockClearanceKey.self] = newValue }
    }
}

struct V6GlobalTabBar: View {
    // AION — Workspace Dock. All authorized destinations share the same fixed baseline.
    @Binding var selectedTab: AdminTab
    let tabs: [AdminTab]
    let session: AdminSession
    let languageCode: String
    let availableWidth: CGFloat
    let bottomSafeAreaInset: CGFloat

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var displayScale

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private var wide: Bool {
        isPad && availableWidth >= 880 && !dynamicTypeSize.isAccessibilitySize
    }

    // Keep Overview leading even when a delivery workspace is also available.
    private var orderedTabs: [AdminTab] {
        guard tabs.contains(.command) else { return tabs }
        return [.command] + tabs.filter { $0 != .command }
    }

    var body: some View {
        VStack(spacing: 0) {
            if wide {
                HStack(spacing: 14) {
                    SovereignDockContext(session: session, isOperator: false)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    rail(width: min(760, availableWidth - 364))
                    SovereignDockContext(session: session, isOperator: true)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .padding(.horizontal, 20)
            } else {
                if isPad {
                    HStack(spacing: 8) {
                        SovereignDockContext(session: session, isOperator: false)
                        Spacer(minLength: 8)
                        SovereignDockContext(session: session, isOperator: true)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
                rail(width: max(0, availableWidth - 14))
            }
        }
        .padding(.bottom, max(10, bottomSafeAreaInset))
        .frame(maxWidth: .infinity)
        .background(alignment: .top) {
            Rectangle()
                .fill(contrast == .increased ? AdminSurface.secondaryText : AdminSurface.hairline)
                .frame(height: contrast == .increased || reduceTransparency ? 1 : 1 / displayScale)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .background(AdminSurface.surface)
        .background {
            GeometryReader { geometry in
                Color.clear.preference(key: SovereignDockHeightKey.self, value: geometry.size.height)
            }
        }
        .environment(\.layoutDirection, languageCode.lowercased().hasPrefix("ar") ? .rightToLeft : .leftToRight)
        .ignoresSafeArea(.container, edges: .bottom)
    }

    private func rail(width: CGFloat) -> some View {
        SovereignCommandRail(
            selectedTab: $selectedTab,
            tabs: orderedTabs,
            availableWidth: width,
            showsShortcuts: wide
        )
        .frame(width: width)
    }
}

@MainActor
private enum AIONDockLayout {
    // Measure both weights so a change of selection cannot change the layout mode.
    static func minimumWidth(titles: [String], fontSize: CGFloat) -> CGFloat {
        let medium = UIFont(name: "Beiruti-Medium", size: fontSize)
            ?? UIFont.systemFont(ofSize: fontSize, weight: .medium)
        let bold = UIFont(name: "Beiruti-Bold", size: fontSize)
            ?? UIFont.systemFont(ofSize: fontSize, weight: .bold)
        let widest = titles.reduce(CGFloat.zero) { width, title in
            let text = title as NSString
            return max(width, text.size(withAttributes: [.font: medium]).width,
                       text.size(withAttributes: [.font: bold]).width)
        }
        return max(48, ceil(widest) + 6)
    }
}

private struct SovereignCommandRail: View {
    @Binding var selectedTab: AdminTab
    let tabs: [AdminTab]
    let availableWidth: CGFloat
    let showsShortcuts: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.layoutDirection) private var layoutDirection
    @ScaledMetric(relativeTo: .caption) private var iconSize: CGFloat = 21
    @ScaledMetric(relativeTo: .caption) private var titleSize: CGFloat = 13
    @Namespace private var selectionNamespace

    private var accent: Color { Color(uiColor: .ppAccentText) }

    var body: some View {
        let labels: [String] = tabs.map { Language.get($0.titleKey, alter: nil) }
        let fontSize = showsShortcuts ? titleSize + 3 : titleSize
        let minimum = AIONDockLayout.minimumWidth(titles: labels, fontSize: fontSize)
        let slot = availableWidth / CGFloat(max(1, tabs.count))
        let requiredWidth = max(minimum, iconSize + (showsShortcuts ? 44 : 8))
        let scrollingWidth = max(requiredWidth, dynamicTypeSize.isAccessibilitySize ? 114 : 76)
        let scrolls = tabs.count > 1 && slot < (dynamicTypeSize.isAccessibilitySize ? scrollingWidth : requiredWidth)

        Group {
            if scrolls {
                scrollingRail(itemWidth: scrollingWidth, fontSize: fontSize)
            } else {
                items(width: slot, fontSize: fontSize, scrolling: false)
                    .simultaneousGesture(scrubGesture)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: selectedTab)
    }

    private func scrollingRail(itemWidth: CGFloat, fontSize: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                items(width: itemWidth, fontSize: fontSize, scrolling: true)
            }
            .fixedSize(horizontal: false, vertical: true)
            .onAppear { proxy.scrollTo(selectedTab, anchor: .center) }
            .onChange(of: selectedTab) { _, tab in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.20)) {
                    proxy.scrollTo(tab, anchor: .center)
                }
            }
            .onChange(of: tabs) { _, _ in proxy.scrollTo(selectedTab, anchor: .center) }
            .onChange(of: availableWidth) { _, _ in proxy.scrollTo(selectedTab, anchor: .center) }
            .onChange(of: itemWidth) { _, _ in proxy.scrollTo(selectedTab, anchor: .center) }
            .onChange(of: layoutDirection) { _, _ in proxy.scrollTo(selectedTab, anchor: .center) }
        }
    }

    private func items(width: CGFloat, fontSize: CGFloat, scrolling: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(tabs) { tab in
                tabItem(tab, width: width, fontSize: fontSize, scrolling: scrolling)
                    .id(tab)
            }
        }
    }

    private var scrubGesture: some Gesture {
        DragGesture(minimumDistance: 14, coordinateSpace: .local)
            .onChanged { value in
                guard tabs.count > 1, availableWidth > 0 else { return }
                let fraction = min(max(0, value.location.x / availableWidth), 0.999)
                let index = Int(fraction * CGFloat(tabs.count))
                select(tabs[layoutDirection == .rightToLeft ? tabs.count - 1 - index : index])
            }
    }

    private func select(_ tab: AdminTab) {
        guard selectedTab != tab else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        selectedTab = tab
    }

    private func tabItem(_ tab: AdminTab, width: CGFloat, fontSize: CGFloat, scrolling: Bool) -> some View {
        let isSelected = selectedTab == tab
        let title = Language.get(tab.titleKey, alter: nil)
        let inactive = contrast == .increased ? AdminSurface.primaryText : AdminSurface.secondaryText
        let font = isSelected ? "Beiruti-Bold" : "Beiruti-Medium"

        return Button {
            select(tab)
        } label: {
            VStack(spacing: 3) {
                HStack(spacing: 7) {
                    Image(systemName: isSelected ? tab.selectedSymbol : tab.symbol)
                        .font(.system(size: iconSize, weight: isSelected ? .semibold : .medium))
                        .symbolRenderingMode(.monochrome)
                        .frame(width: iconSize + 3, height: iconSize + 3)
                    if showsShortcuts {
                        Text(tab.shortcutBadge)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(inactive)
                            .environment(\.layoutDirection, .leftToRight)
                    }
                }
                .accessibilityHidden(true)

                Text(title)
                    .font(.custom(font, fixedSize: fontSize))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(isSelected ? accent : inactive)
            .frame(minHeight: 48)
            .padding(.top, 8)
            .padding(.bottom, 4)
            .frame(width: width)
            .contentShape(Rectangle())
            .overlay(alignment: .top) {
                if isSelected {
                    if reduceMotion || scrolling {
                        selectionMarker
                    } else {
                        selectionMarker.matchedGeometryEffect(id: "active-workspace", in: selectionNamespace)
                    }
                }
            }
        }
        .buttonStyle(SovereignDockPressStyle())
        .keyboardShortcut(tab.keyEquivalent, modifiers: .command)
        .hoverEffect(.highlight)
        .accessibilityLabel(title)
        .accessibilityIdentifier("admin.dock.\(tab.rawValue)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var selectionMarker: some View {
        AIONDockSelectionPlate(tint: accent, increasedContrast: contrast == .increased)
    }
}

private struct AIONDockSelectionPlate: View {
    let tint: Color
    let increasedContrast: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 15, style: .continuous)
            .fill(tint)
            .frame(width: 31, height: increasedContrast ? 4 : 3)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct SovereignDockPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.76 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// iPad retains branch and operator context without consuming phone tab slots.
private struct SovereignDockContext: View {
    let session: AdminSession?
    let isOperator: Bool
    @ObservedObject private var branchStore = BranchContextStore.shared

    var body: some View {
        HStack(spacing: 6) {
            if !isOperator { contextIcon }
            VStack(alignment: isOperator ? .trailing : .leading, spacing: 1) {
                Text(isOperator ? operatorName : branchDisplayName)
                    .font(AdminType.caption1Bold)
                    .foregroundStyle(AdminSurface.primaryText)
                    .lineLimit(1)
                if isOperator {
                    Text(session?.localizedRoleName ?? branchStore.currentStaff?.localizedRoleName() ?? "")
                        .font(AdminType.caption2)
                        .foregroundStyle(AdminSurface.secondaryText)
                        .lineLimit(1)
                } else if branchStore.isSyncingBackend {
                    Text(Language.get("Syncing...", alter: nil))
                        .font(AdminType.caption2)
                        .foregroundStyle(AdminSurface.secondaryText)
                        .lineLimit(1)
                }
            }
            if isOperator { contextIcon }
        }
        .accessibilityElement(children: .combine)
    }

    private var contextIcon: some View {
        Image(systemName: isOperator ? "person.crop.circle" : "building.2")
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(AdminSurface.primary)
            .frame(width: 30, height: 30)
            .background(AdminSurface.primary.opacity(0.10),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityHidden(true)
    }

    private var branchDisplayName: String {
        if !branchStore.currentBranchDisplayName.isEmpty { return branchStore.currentBranchDisplayName }
        if let branch = branchStore.activeBranch { return Language.isRTL() ? branch.nameAr : branch.nameEn }
        if branchStore.isGlobal { return Language.get("Global Network", alter: nil) }
        return Language.get("BranchContext_SelectBranch_Prompt", alter: nil)
    }

    private var operatorName: String {
        if let session, !session.displayName.isEmpty { return session.displayName }
        if let staff = branchStore.currentStaff, let name = staff.displayName, !name.isEmpty { return name }
        return session?.localizedRoleName ?? ""
    }
}

// MARK: - Shared shell interaction style

struct V6CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.68 : 1)
    }
}

struct NextGenTactileCardButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var scale: CGFloat = 0.982
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78), value: configuration.isPressed)
    }
}

// MARK: - Staff tab navigation

@MainActor
private func staffText(_ key: String) -> String {
    Language.get(key, alter: nil)
}

private extension AdminRoute {
    // Use short tab labels without changing titles in the destination controllers.
    @MainActor var staffTitle: String {
        let key: String
        switch self {
        case .pointOfSale: key = "AdminHero_POS_Title"
        case .pointOfSaleHistory: key = "StaffTab_Receipts"
        case .customerManagement: key = "BranchDesk_POSCustomers"
        case .users: key = "BranchDesk_AppAccounts"
        case .staff: key = "StaffTab_Team"
        case .delivery: key = "StaffTab_Dispatch"
        case .providerApplications: key = "StaffTab_Applications"
        case .providerPlans: key = "StaffTab_Plans"
        case .providerFeatures: key = "StaffTab_Features"
        case .providerAccounting: key = "StaffTab_Payouts"
        case .account: key = "StaffTab_Profile"
        case .notifications: key = "StaffTab_Inbox"
        case .notificationComposer: key = "StaffTab_Broadcasts"
        case .notificationSettings: key = "StaffTab_Alerts"
        case .accounting: key = "StaffTab_Ledger"
        case .homeControl: key = "StaffTab_Storefront"
        default: key = titleKey
        }
        return staffText(key)
    }

    @MainActor var staffDetail: String? {
        let key: String
        switch self {
        case .pointOfSale: key = "AdminHero_POS_Detail"
        case .pointOfSaleHistory: key = "POS_History_Subtitle_Short"
        case .fulfillment: key = "StaffTab_FulfillmentDetail"
        case .payments: key = "StaffTab_OrdersDetail"
        case .paymentSettings: key = "StaffTab_PayDetail"
        case .providerApplications: key = "StaffTab_ReviewDetail"
        case .providerPlans: key = "StaffTab_PlansDetail"
        case .providerFeatures: key = "StaffTab_FeaturesDetail"
        case .providerAccounting: key = "StaffTab_PayoutsDetail"
        case .customerManagement: key = "StaffTab_POSDetail"
        case .users: key = "AdminHero_Customers_Detail"
        case .chats: key = "People_Chats_Subtitle"
        case .staff: key = "People_Staff_Subtitle"
        case .delivery: key = "AdminHero_Fleet_Detail"
        case .accounting: key = "More_Accounting_Desc"
        case .audit: key = "More_Audit_Desc"
        case .notificationComposer: key = "More_Broadcast_Send_Desc"
        case .notifications: key = "More_Broadcast_Inbox_Desc"
        case .notificationSettings: key = "More_Broadcast_Settings_Desc"
        default: return nil
        }
        return staffText(key)
    }

    @MainActor func matchesStaffQuery(_ term: String) -> Bool {
        term.isEmpty || staffTitle.localizedStandardContains(term)
            || staffText(titleKey).localizedStandardContains(term)
            || staffDetail?.localizedStandardContains(term) == true
    }
}

private struct StaffToolGroup: Identifiable {
    let id: String
    let routes: [AdminRoute]
    @MainActor var title: String { staffText(id) }

    @MainActor init(_ id: String, _ routes: [AdminRoute], session: AdminSession) {
        self.id = id
        self.routes = routes.filter { $0.isAuthorized(for: session) }
    }
}

@MainActor
private struct StaffTabPage<Content: View>: View {
    let tab: AdminTab
    let session: AdminSession
    let groups: [StaffToolGroup]
    let open: (AdminRoute) -> Void
    @ViewBuilder let content: () -> Content

    @Environment(\.adminDockClearance) private var clearance
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject private var branch = BranchContextStore.shared
    @State private var switchingBranch = false
    @State private var browsingTools = false
    @State private var pendingTool: AdminRoute?

    private var navigation: PPGlobalNavigationConfiguration {
        PPGlobalNavigationConfiguration(
            style: .contextDeck, title: staffText(tab.titleKey),
            trailingActions: tab == .more || groups.isEmpty ? [] : [
                PPGlobalNavigationAction(id: "tools", kind: .custom(symbol: "magnifyingglass"),
                                         accessibilityLabel: staffText("StaffTab_FindTool"))
            ], showsContextFilament: false
        )
    }

    var body: some View {
        PPGlobalNavigationScrollShell(configuration: navigation, onAction: { _ in browsingTools = true }) {
            VStack(alignment: .leading, spacing: 18) {
                branchPicker
                if groups.isEmpty && tab != .more {
                    AdminEmptyRoutesView()
                } else {
                    content()
                }
            }
            .padding(.horizontal, AdminShellMetric.pageMargin)
            // Keep the final action reachable above the floating assistant.
            .padding(.bottom, clearance + (session.hasPermission("nova.view") ? 80 : 24))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(isPresented: $switchingBranch) {
            PPBranchSelectionGateView()
                .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        }
        .sheet(isPresented: $browsingTools, onDismiss: {
            defer { pendingTool = nil }
            guard let route = pendingTool, groups.contains(where: { $0.routes.contains(route) }) else { return }
            open(route)
        }) {
            StaffToolIndex(groups: groups) { route in
                pendingTool = route
                browsingTools = false
            }
        }
    }

    private var branchPicker: some View {
        let name = branch.currentBranchDisplayName.isEmpty
            ? staffText("BranchContext_SelectBranch_Prompt") : branch.currentBranchDisplayName
        let featured = tab == .customers
        let canChoose = branch.canSwitchBranch || branch.needsBranchSelection
        let isAvailable = canChoose && !branch.isSyncingBackend
        return Button {
            guard isAvailable else { return }
            switchingBranch = true
        } label: {
            HStack(spacing: 10) {
                if !featured {
                    Image(systemName: "storefront").accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: featured ? 7 : 2) {
                    if featured {
                        Text(staffText("StaffTab_SelectedBranch"))
                            .font(AdminType.callout).foregroundStyle(AdminSurface.secondaryText)
                    }
                    Text(name)
                        .font(featured ? AdminType.title2 : AdminType.title3)
                        .foregroundStyle(AdminSurface.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    if let code = branch.activeBranch?.code, !code.isEmpty {
                        Text(verbatim: "#" + code.normalizedEnglishDigits)
                            .font(AdminType.subheadline).foregroundStyle(AdminSurface.secondaryText)
                            .environment(\.layoutDirection, .leftToRight)
                    }
                    if featured && canChoose {
                        Text(staffText(branch.needsBranchSelection ? "BranchContext_SelectBranch_Prompt" : "StaffTab_ChangeBranch"))
                            .font(AdminType.headline)
                    }
                }
                Spacer(minLength: 0)
                if featured && typeSize < .xxLarge {
                    Image("AdminBranchDeskHero").renderingMode(.original)
                        .resizable().scaledToFit().frame(maxWidth: 148)
                        .accessibilityHidden(true)
                } else if branch.isSyncingBackend {
                    ProgressView().controlSize(.small)
                } else if canChoose {
                    Image(systemName: "chevron.down").font(.footnote.bold()).accessibilityHidden(true)
                }
            }
            .padding(featured ? 17 : 0)
            .frame(minHeight: 48)
            .foregroundStyle(Color(uiColor: .ppAccentText))
            .background(featured ? AdminSurface.surface : Color.clear,
                        in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(V6CardButtonStyle())
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .combine)
        .disabled(!isAvailable)
        .accessibilityHint(isAvailable ? staffText("StaffTab_ChangeBranch") : "")
        .accessibilityIdentifier("staff.branchPicker")
    }
}

@MainActor
private struct StaffToolIndex: View {
    let groups: [StaffToolGroup]
    let select: (AdminRoute) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        NavigationStack {
            List {
                ForEach(groups) { group in
                    let matches = group.routes.filter { $0.matchesStaffQuery(term) || group.title.localizedStandardContains(term) }
                    if !matches.isEmpty {
                        Section {
                            ForEach(matches) { route in
                                Button { select(route) } label: {
                                    Label(route.staffTitle, systemImage: route.symbol)
                                        .font(AdminType.title3).foregroundStyle(AdminSurface.primaryText)
                                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                        .contentShape(Rectangle())
                                }
                            }
                        } header: {
                            Text(group.title).font(AdminType.headline).textCase(nil)
                        }
                    }
                }
            }
            .overlay {
                if !term.isEmpty && !groups.contains(where: { group in
                    group.title.localizedStandardContains(term) || group.routes.contains { $0.matchesStaffQuery(term) }
                }) {
                    ContentUnavailableView.search(text: term)
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: Text(staffText("StaffTab_FindTool")))
            .navigationTitle(staffText("StaffTab_AllTools"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(staffText("Close")) { dismiss() }
                }
            }
        }
        .presentationDragIndicator(.visible)
    }
}

@MainActor
private struct StaffToolRow: View {
    let title: String
    var detail: String? = nil
    var symbol: String? = nil
    var accent: Bool = false
    var connected: Bool = false
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            HStack(spacing: 13) {
                if let symbol, !typeSize.isAccessibilitySize {
                    Image(systemName: symbol)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(accent ? Color(uiColor: .ppAccentText) : AdminSurface.primaryText)
                        .frame(width: 36, height: 36)
                        .background(connected ? AdminSurface.control : Color.clear, in: Circle())
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(AdminType.title3)
                        .foregroundStyle(AdminSurface.primaryText)
                    if let detail, !detail.isEmpty {
                        Text(detail).font(AdminType.callout)
                            .foregroundStyle(AdminSurface.secondaryText)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
                    .foregroundStyle(AdminSurface.secondaryText).accessibilityHidden(true)
            }
            .padding(.vertical, 10)
            .frame(minHeight: 54).contentShape(Rectangle())
        }
        .multilineTextAlignment(.leading)
        .buttonStyle(V6CardButtonStyle())
        .accessibilityElement(children: .combine)
    }
}

@MainActor
private struct StaffMainAction: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(title).font(AdminType.title3)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "arrow.forward").font(.body.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(Color.white)
            .background(AdminSurface.primaryPressed, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(NextGenTactileCardButtonStyle())
    }
}

// The selection stores a group ID only. Re-evaluate available routes on every session change.
@MainActor
private struct StaffPathPicker: View {
    let groups: [StaffToolGroup]
    let selectedID: String
    let select: (String) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if groups.count > 1 {
            let stacked = typeSize >= .xxLarge || (groups.count > 2 && typeSize >= .xLarge)
            let layout = stacked ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 3))
            layout {
                ForEach(groups) { group in
                    let selected = group.id == selectedID
                    Button {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { select(group.id) }
                    } label: {
                        HStack(spacing: 6) {
                            if selected && stacked {
                                Image(systemName: "checkmark").accessibilityHidden(true)
                            }
                            Text(group.title).font(AdminType.headline)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 5).padding(.vertical, 7)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(selected ? AdminSurface.surface : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .foregroundStyle(selected ? Color(uiColor: .ppAccentText) : AdminSurface.secondaryText)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("staff.path." + group.id)
                }
            }
            .padding(4)
            .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

// MARK: - Work

@MainActor
private struct AdminWorkDeckView: View {
    let session: AdminSession
    @ObservedObject var router: AdminRouter
    @ObservedObject var commandState: CommandCenterState
    @Binding var expanded: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private var groups: [StaffToolGroup] {
        [
            StaffToolGroup("StaffTab_Checkout", [.pointOfSale, .pointOfSaleHistory], session: session),
            StaffToolGroup("StaffTab_Orders", [.fulfillment, .payments, .paymentSettings], session: session),
            StaffToolGroup("StaffTab_Catalog", [.accessories, .food, .livePets, .pharmacy, .wantedPets], session: session)
        ].filter { !$0.routes.isEmpty }
    }

    private func open(_ route: AdminRoute) {
        switch route {
        case .pointOfSale: router.present(.pointOfSale, session: session)
        case .pointOfSaleHistory: router.present(.pointOfSaleHistory, session: session)
        case .fulfillment: router.present(.fulfillment, session: session)
        case .payments: router.present(.payments, session: session)
        case .paymentSettings: router.present(.paymentSettings, session: session)
        default: router.present(route, session: session)
        }
    }

    var body: some View {
        let sections = groups
        let active = expanded.isEmpty || sections.contains(where: { $0.id == expanded })
            ? expanded : sections.first?.id
        let shortcuts = [AdminRoute.fulfillment, .payments, .pointOfSale, .pointOfSaleHistory]
            .filter { route in sections.contains { $0.id != active && $0.routes.contains(route) } }
        StaffTabPage(tab: .work, session: session, groups: sections, open: open) {
            VStack(spacing: 12) {
                ForEach(sections) { group in
                    workSection(group, isOpen: active == group.id)
                }
            }
            if !shortcuts.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(staffText("AXO_Work_Quick")).font(AdminType.title2)
                        .foregroundStyle(AdminSurface.primaryText).accessibilityAddTraits(.isHeader)
                    ForEach(Array(shortcuts.prefix(2))) { route in
                        workRow(route)
                    }
                }
            }
        }
    }

    private func workSection(_ group: StaffToolGroup, isOpen: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                    expanded = isOpen ? "" : group.id
                }
            } label: {
                HStack(spacing: 13) {
                    if !isOpen, let lead = group.routes.first, !typeSize.isAccessibilitySize {
                        Image(systemName: lead.symbol).font(.title3)
                            .frame(width: 26).accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.title).font(AdminType.title3)
                        if !isOpen {
                            Text(group.routes.prefix(2).map { $0.staffTitle }.joined(separator: " · "))
                                .font(AdminType.callout).foregroundStyle(AdminSurface.secondaryText)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                        .font(.callout.weight(.semibold)).accessibilityHidden(true)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                .foregroundStyle(isOpen ? Color(uiColor: .ppAccentText) : AdminSurface.primaryText)
                .contentShape(Rectangle())
            }
            .buttonStyle(V6CardButtonStyle())
            .accessibilityValue(staffText(isOpen ? "StaffTab_Expanded" : "StaffTab_Collapsed"))
            .accessibilityIdentifier("work." + group.id)
            if isOpen {
                VStack(alignment: .leading, spacing: 0) {
                    Divider()
                    if group.routes.first == .pointOfSale {
                        register(includesHistory: group.routes.contains(.pointOfSaleHistory))
                    } else {
                        ForEach(group.routes) { route in
                            workRow(route)
                            if route != group.routes.last { Divider() }
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .multilineTextAlignment(.leading)
    }

    private func register(includesHistory: Bool) -> some View {
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 10))
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(staffText("AdminHero_POS_Title")).font(AdminType.title2)
                        .foregroundStyle(AdminSurface.primaryText)
                    Text(staffText("AdminHero_POS_Detail")).font(AdminType.body)
                        .foregroundStyle(AdminSurface.secondaryText)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if typeSize < .xxLarge {
                    Image("AdminHeroReceipt").renderingMode(.original)
                        .resizable().scaledToFit().frame(width: 76).accessibilityHidden(true)
                }
            }
            layout {
                StaffMainAction(title: staffText("AdminHero_POS_Action")) { open(.pointOfSale) }
                    .accessibilityIdentifier("work.startSale")
                if includesHistory {
                    Button { open(.pointOfSaleHistory) } label: {
                        Text(staffText("StaffTab_Receipts")).font(AdminType.headline)
                            .fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(Color(uiColor: .ppAccentText))
                            .padding(.horizontal, 10).frame(minHeight: 48)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(V6CardButtonStyle())
                }
            }
        }
        .padding(.vertical, 16)
    }

    private func workRow(_ route: AdminRoute) -> some View {
        let subtitle: String?
        if route == .fulfillment, AdminTab.command.isAuthorized(for: session),
           let count = commandState.snapshot?.operations.awaitingFulfillment {
            subtitle = String.localizedStringWithFormat(staffText("StaffTab_Awaiting"), count)
        } else {
            subtitle = route.staffDetail
        }
        return StaffToolRow(title: route.staffTitle, detail: subtitle, symbol: route.symbol) { open(route) }
    }
}

// MARK: - People

@MainActor
private struct AdminPeopleDeckView: View {
    let session: AdminSession
    @ObservedObject var router: AdminRouter
    @Binding var scope: String
    private var canManageCustomers: Bool { AdminRoute.customerManagement.isAuthorized(for: session) }
    private var canUsers: Bool { AdminRoute.users.isAuthorized(for: session) }
    private var canStaff: Bool { AdminRoute.staff.isAuthorized(for: session) }
    private var canChats: Bool { AdminRoute.chats.isAuthorized(for: session) }

    private func open(_ route: AdminRoute) {
        switch route {
        case .customerManagement: router.present(.customerManagement, session: session)
        case .users: router.present(.users, session: session)
        case .staff: router.present(.staff, session: session)
        case .chats: router.present(.chats, session: session)
        default: break
        }
    }

    var body: some View {
        let branch = StaffToolGroup("BranchDesk_POSCustomers", [.customerManagement], session: session)
        let accounts = StaffToolGroup("BranchDesk_AppAccounts", [.users], session: session)
        let support = StaffToolGroup("StaffTab_Support", [.chats, .staff], session: session)
        let choices = [branch, accounts].filter { !$0.routes.isEmpty }
        let current = choices.first(where: { $0.id == scope }) ?? choices.first
        let groups = choices + (support.routes.isEmpty ? [] : [support])
        StaffTabPage(tab: .customers, session: session, groups: groups, open: open) {
            if let current {
                StaffPathPicker(groups: choices, selectedID: current.id) { scope = $0 }
                VStack(alignment: .leading, spacing: 6) {
                    if current.id == branch.id {
                        if canManageCustomers {
                            sovereignPeopleRoute(.customerManagement, accent: true)
                                .accessibilityIdentifier("people.customersManagement")
                            Divider()
                            scopeNote("BranchDesk_CreditScope")
                        }
                    } else if canUsers {
                        sovereignPeopleRoute(.users, accent: true)
                        Divider()
                        scopeNote("BranchDesk_AppScope")
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(sovereignPeopleDirectorySurface)
            }
            if canChats || canStaff {
                VStack(alignment: .leading, spacing: 4) {
                    Text(support.title).font(AdminType.title2).accessibilityAddTraits(.isHeader)
                    if canChats { sovereignPeopleRoute(.chats) }
                    if canStaff && canChats { Divider() }
                    if canStaff { sovereignPeopleRoute(.staff) }
                }
                .foregroundStyle(AdminSurface.primaryText)
            }
        }
    }

    private var sovereignPeopleDirectorySurface: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(AdminSurface.surface).accessibilityHidden(true)
    }

    private func sovereignPeopleRoute(_ route: AdminRoute, accent: Bool = false) -> some View {
        StaffToolRow(title: route.staffTitle, detail: route.staffDetail, symbol: route.symbol,
                     accent: accent) { open(route) }
    }

    private func scopeNote(_ key: String) -> some View {
        Text(staffText(key)).font(AdminType.callout).foregroundStyle(AdminSurface.secondaryText)
            .fixedSize(horizontal: false, vertical: true).padding(.vertical, 8)
    }
}

// MARK: - Operations

@MainActor
private struct AdminOperationsDeckView: View {
    let session: AdminSession
    @ObservedObject var router: AdminRouter
    @ObservedObject var commandState: CommandCenterState
    @Binding var path: String
    @Environment(\.dynamicTypeSize) private var typeSize

    private var paths: [StaffToolGroup] {
        [
            StaffToolGroup("StaffTab_Partners", [.providerApplications, .providerPlans, .providerFeatures, .providerAccounting], session: session),
            StaffToolGroup("StaffTab_Delivery", [.delivery, .driverWorkspace, .branches, .agents], session: session),
            StaffToolGroup("StaffTab_Care", [.veterinarians, .hotel, .services], session: session)
        ].filter { !$0.routes.isEmpty }
    }

    private func open(_ route: AdminRoute) {
        switch route {
        case .delivery: router.present(.delivery, session: session)
        case .driverWorkspace: router.present(.driverWorkspace, session: session)
        case .providerApplications: router.present(.providerApplications, session: session)
        case .providerPlans: router.present(.providerPlans, session: session)
        case .providerFeatures: router.present(.providerFeatures, session: session)
        case .providerAccounting: router.present(.providerAccounting, session: session)
        default: router.present(route, session: session)
        }
    }

    var body: some View {
        let options = paths
        let platform = StaffToolGroup("StaffTab_Platform", [.homeControl, .moderation, .community, .adoptionManager], session: session)
        let groups = options + (platform.routes.isEmpty ? [] : [platform])
        let current = options.first(where: { $0.id == path }) ?? options.first
        StaffTabPage(tab: .operations, session: session, groups: groups, open: open) {
            if let current, let lead = current.routes.first {
                StaffPathPicker(groups: options, selectedID: current.id) { path = $0 }
                primaryTask(lead)
                if current.routes.count > 1 {
                    relatedTools(Array(current.routes.dropFirst()))
                }
            }
            if !platform.routes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(platform.title).font(AdminType.title2).foregroundStyle(AdminSurface.primaryText)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(platform.routes) { route in
                        StaffToolRow(title: route.staffTitle, symbol: route.symbol) { open(route) }
                        if route != platform.routes.last { Divider() }
                    }
                }
            }
        }
    }

    private func primaryTask(_ route: AdminRoute) -> some View {
        let title: String
        let art: String?
        switch route {
        case .providerApplications:
            title = staffText("StaffTab_ReviewPartner")
            art = "AdminHeroDirectory"
        case .delivery:
            title = staffText("StaffTab_OrganizeDelivery")
            art = "AdminHeroFleet"
        case .veterinarians, .hotel, .services:
            title = staffText("StaffTab_FindCare")
            art = nil
        default:
            title = route.staffTitle
            art = nil
        }
        return VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(AdminType.title)
                        .foregroundStyle(AdminSurface.primaryText)
                        .accessibilityAddTraits(.isHeader)
                    if let detail = route.staffDetail {
                        Text(detail).font(AdminType.body).foregroundStyle(AdminSurface.secondaryText)
                    }
                    taskMetric(route)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let art, typeSize < .xxLarge {
                    Image(art).renderingMode(.original).resizable()
                        .scaledToFit().frame(width: 78).accessibilityHidden(true)
                }
            }
            StaffMainAction(title: route.staffTitle == title ? staffText("StaffTab_OpenTool") : route.staffTitle) {
                open(route)
            }
            .accessibilityIdentifier("operations.primary." + route.id)
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder private func taskMetric(_ route: AdminRoute) -> some View {
        if AdminTab.command.isAuthorized(for: session), let stats = commandState.snapshot?.operations {
            if route == .providerApplications, let count = stats.pendingProviderApplications {
                metricLine("StaffTab_Pending", count)
            } else if route == .delivery, let count = stats.activeDeliveries {
                metricLine("StaffTab_Active", count)
            }
        }
    }

    private func metricLine(_ key: String, _ count: Int) -> some View {
        Text(String.localizedStringWithFormat(staffText(key), count))
            .font(AdminType.calloutBold).monospacedDigit()
            .foregroundStyle(AdminSurface.secondaryText)
    }

    private func relatedTools(_ routes: [AdminRoute]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(staffText("BranchDesk_Related")).font(AdminType.title2)
                .foregroundStyle(AdminSurface.primaryText).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(routes) { route in
                    StaffToolRow(title: route.staffTitle, detail: route.staffDetail, symbol: route.symbol,
                                 connected: true) { open(route) }
                        .accessibilityIdentifier("operations.related." + route.id)
                }
            }
            .background(alignment: .leading) {
                if routes.count > 1 && !typeSize.isAccessibilitySize {
                    Rectangle().fill(AdminSurface.hairline).frame(width: 1)
                        .padding(.leading, 17.5).padding(.vertical, 34)
                        .accessibilityHidden(true)
                }
            }
        }
    }
}

// MARK: - More

@MainActor
private struct AdminMoreView: View {
    let session: AdminSession
    @ObservedObject var router: AdminRouter
    let isSigningOut: Bool
    let onLogout: () -> Void
    let onOpenCommand: () -> Void
    @State private var query = ""
    @FocusState private var searching: Bool

    private var groups: [StaffToolGroup] {
        [
            StaffToolGroup("StaffTab_MyAccount", [.account, .settings], session: session),
            StaffToolGroup("StaffTab_Communication", [.notifications, .notificationComposer, .notificationSettings], session: session),
            StaffToolGroup("StaffTab_Finance", [.accounting, .audit], session: session),
            StaffToolGroup("StaffTab_Content", [.categories, .banners, .listings, .adoptionManager], session: session)
        ].filter { !$0.routes.isEmpty }
    }

    private func open(_ route: AdminRoute) {
        searching = false
        switch route {
        case .account: router.present(.account, session: session)
        case .settings: router.present(.settings, session: session)
        default: router.present(route, session: session)
        }
    }

    var body: some View {
        let directory = groups
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let overview = AdminTab.command.isAuthorized(for: session)
            && (term.isEmpty || staffText("CommandCenter_Title").localizedStandardContains(term)
                || staffText(AdminTab.command.titleKey).localizedStandardContains(term))
        let sessionMatches = term.isEmpty || staffText("StaffTab_Session").localizedStandardContains(term)
        let language = sessionMatches || staffText("StaffTab_Language").localizedStandardContains(term)
            || "English العربية".localizedStandardContains(term)
        let logout = sessionMatches || staffText("Logout").localizedStandardContains(term)
        let matches = directory.filter { group in
            group.title.localizedStandardContains(term) || group.routes.contains { $0.matchesStaffQuery(term) }
        }
        StaffTabPage(tab: .more, session: session, groups: directory, open: open) {
            searchField
            if matches.isEmpty && !overview && !language && !logout {
                ContentUnavailableView.search(text: term)
            }
            ForEach(matches) { group in
                let visible = group.routes.filter { $0.matchesStaffQuery(term) || group.title.localizedStandardContains(term) }
                VStack(alignment: .leading, spacing: 0) {
                    sectionTitle(group.title)
                    ForEach(visible) { route in
                        StaffToolRow(title: route.staffTitle,
                                     detail: route == .account ? session.displayName : nil) { open(route) }
                            .accessibilityIdentifier("more." + route.id)
                        if route != visible.last { Divider() }
                    }
                }
            }
            if overview || language || logout {
                sessionSection(overview: overview, language: language, logout: logout)
            }
            if term.isEmpty, let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                Text(verbatim: "Pure Pets Admin · " + version).font(AdminType.subheadline)
                    .foregroundStyle(AdminSurface.secondaryText)
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(AdminSurface.secondaryText)
                .accessibilityHidden(true)
            TextField(staffText("BranchDesk_MoreSearch"), text: $query)
                .focused($searching).font(AdminType.body).foregroundStyle(AdminSurface.primaryText)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.search).onSubmit { searching = false }
                .accessibilityIdentifier("more.search")
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                        .foregroundStyle(AdminSurface.secondaryText)
                }
                .accessibilityLabel(staffText("StaffTab_Clear"))
            }
        }
        .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 3)
        .frame(minHeight: 50)
        .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(AdminType.headline).foregroundStyle(AdminSurface.secondaryText)
            .accessibilityAddTraits(.isHeader).padding(.bottom, 3)
    }

    private func sessionSection(overview: Bool, language: Bool, logout: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionTitle(staffText("StaffTab_Session"))
            if overview {
                StaffToolRow(title: staffText("CommandCenter_Title"), action: onOpenCommand)
            }
            if language {
                if overview { Divider() }
                Button {
                    searching = false
                    Language.userSelectedLanguage(Language.currentLanguageCode() == "ar" ? "en" : "ar")
                } label: {
                    HStack(spacing: 10) {
                        Text(staffText("StaffTab_Language")).font(AdminType.title3)
                        Spacer(minLength: 4)
                        Text(verbatim: Language.currentLanguageCode() == "ar" ? "English" : "العربية")
                            .font(AdminType.bodyBold).foregroundStyle(Color(uiColor: .ppAccentText))
                    }
                    .frame(minHeight: 54).contentShape(Rectangle())
                }
                .foregroundStyle(AdminSurface.primaryText).buttonStyle(V6CardButtonStyle())
            }
            if logout {
                if overview || language { Divider() }
                Button(role: .destructive, action: onLogout) {
                    HStack(spacing: 10) {
                        if isSigningOut { ProgressView() }
                        Text(staffText(isSigningOut ? "CommandCenter_Signing_Out" : "Logout"))
                            .font(AdminType.title3)
                    }
                    .foregroundStyle(AdminSurface.danger)
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading).contentShape(Rectangle())
                }
                .disabled(isSigningOut)
                .buttonStyle(V6CardButtonStyle())
                .accessibilityIdentifier("more.signOut")
            }
        }
    }
}

@MainActor
private struct AdminCommandPulseStrip: View {
    @ObservedObject var state: CommandCenterState
    let onOpenCommand: () -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        Button(action: onOpenCommand) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(pulseColor.opacity(0.10))
                    Image(systemName: pulseSymbol)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(pulseColor)
                }
                .frame(width: 40, height: 40)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(Language.get("CommandCenter_Title", alter: nil))
                        .font(AdminType.captionBold)
                        .foregroundColor(AdminSurface.secondaryText)
                    Text(pulseTitle)
                        .font(AdminType.calloutBold)
                        .foregroundColor(AdminSurface.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: Language.isRTL() ? "chevron.left" : "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(AdminSurface.secondaryText)
                    .accessibilityHidden(true)
            }
            .allowsHitTesting(false)
            .padding(.horizontal, 14)
            .frame(minHeight: 64)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: AdminShellMetric.compactRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: AdminShellMetric.compactRadius, style: .continuous)
                    .stroke(AdminSurface.hairline)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(V6CardButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(Language.get("CommandCenter_Open_Detail", alter: nil))
    }

    private var pulseTitle: String {
        guard let snapshot = state.currentSnapshot else {
            return Language.get("CommandCenter_Loading", alter: nil)
        }
        switch snapshot.health {
        case .stable:
            return Language.get("CommandCenter_Health_Stable", alter: nil)
        case let .attention(count):
            return String(format: Language.get("CommandCenter_Health_Attention_Format", alter: nil), formattedCount(count))
        case let .partial(count):
            return String(format: Language.get("CommandCenter_Health_Partial_Format", alter: nil), formattedCount(count))
        }
    }

    private var pulseSymbol: String {
        guard let snapshot = state.currentSnapshot else { return "arrow.triangle.2.circlepath" }
        switch snapshot.health {
        case .stable: return "checkmark.shield.fill"
        case .attention: return "exclamationmark.triangle.fill"
        case .partial: return "arrow.triangle.2.circlepath"
        }
    }

    private var pulseColor: Color {
        guard let snapshot = state.currentSnapshot else { return AdminSurface.primary }
        switch snapshot.health {
        case .stable: return Color(uiColor: .ppSuccess)
        case .attention: return Color(uiColor: .ppWarning)
        case .partial: return AdminSurface.primary
        }
    }

    private func formattedCount(_ value: Int) -> String {
        value.formatted(.number.locale(locale))
    }
}

private struct AdminRouteGroup: View {
    let routes: [AdminRoute]
    let action: (AdminRoute) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(routes.enumerated()), id: \.element.id) { index, route in
                Button { action(route) } label: {
                    AdminRouteRow(route: route, showsSeparator: index < routes.count - 1)
                }
                .buttonStyle(.plain)
            }
        }
        .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: AdminShellMetric.groupRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AdminShellMetric.groupRadius, style: .continuous)
                .stroke(AdminSurface.hairline)
        )
    }
}

struct AdminRouteRow: View {
    let route: AdminRoute
    var showsSeparator = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: route.symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(AdminSurface.primary)
                    .frame(width: 40, height: 40)
                    .background(AdminSurface.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)

                Text(Language.get(route.titleKey, alter: nil))
                    .font(AdminType.headline)
                    .foregroundColor(AdminSurface.primaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)

                Image(systemName: Language.isRTL() ? "chevron.left" : "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(AdminSurface.secondaryText)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: AdminShellMetric.rowMinimumHeight)
            .contentShape(Rectangle())

            if showsSeparator {
                Divider().padding(.leading, 70)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(Language.get("CommandCenter_Open_Detail", alter: nil))
    }
}

private struct AdminEmptyRoutesView: View {
    var body: some View {
        ContentUnavailableCompat(
            title: Language.get("CommandCenter_No_Routes_Title", alter: nil),
            message: Language.get("CommandCenter_No_Routes_Message", alter: nil),
            symbol: "lock.shield"
        )
    }
}

struct ContentUnavailableCompat: View {
    let title: String
    let message: String
    let symbol: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 28, weight: .medium))
                .foregroundColor(AdminSurface.secondaryText)
                .frame(width: 52, height: 52)
                .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .accessibilityHidden(true)
            Text(title)
                .font(AdminType.headline)
                .foregroundColor(AdminSurface.primaryText)
                .multilineTextAlignment(.center)
            Text(message)
                .font(AdminType.callout)
                .foregroundColor(AdminSurface.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.vertical, 30)
        .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: AdminShellMetric.groupRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AdminShellMetric.groupRadius, style: .continuous)
                .stroke(AdminSurface.hairline)
        )
        .accessibilityElement(children: .combine)
    }
}


/// UIKit owns presentation; the existing shell owns navigation and session.
@MainActor
struct AdminDriverWorkspaceView: UIViewControllerRepresentable {
    let session: AdminSession
    @ObservedObject var router: AdminRouter
    var taskPayload: String? = nil
    func makeUIViewController(context: Context) -> PPDriverWorkspaceViewController {
        let parts = taskPayload?.split(separator: ":", maxSplits: 1).map(String.init) ?? []
        let controller = PPDriverWorkspaceViewController(taskID: parts.count == 2 ? parts[1] : nil,
                                                        authority: parts.count == 2 ? parts[0] : nil)
        bind(controller)
        return controller
    }
    func updateUIViewController(_ controller: PPDriverWorkspaceViewController, context: Context) { bind(controller) }
    private func bind(_ controller: PPDriverWorkspaceViewController) {
        controller.onOpenTask = { taskID, authority in router.present(.driverTask(authority + ":" + taskID), session: session) }
        controller.onClose = { router.presentedRoute = nil }
        if AdminRoute.notifications.isAuthorized(for: session) {
            controller.onNotifications = { router.present(.notifications, session: session) }
        } else {
            controller.onNotifications = nil
        }
    }
}
