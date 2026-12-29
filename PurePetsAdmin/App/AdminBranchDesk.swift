import SwiftUI

// iPad root only. The shell keeps the authenticated session, tab selection,
// route stack, notification intent, and the existing command-center controller.
@MainActor
struct AdminBranchDesk: View {
    let session: AdminSession
    @ObservedObject var router: AdminRouter
    @ObservedObject var commandState: CommandCenterState
    @Binding var selectedTab: AdminTab
    let tabs: [AdminTab]
    let isSigningOut: Bool
    let openOperationsCenter: () -> Void
    let logout: () -> Void

    @ObservedObject private var branches = BranchContextStore.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.locale) private var locale
    @State private var collapsed = false
    @State private var panel: Panel?
    @State private var search = ""
    @State private var searchPresented = false
    @State private var pendingRoute: AdminRoute?
    @State private var showingScope = false
    @State private var workGroup = "Checkout"
    @State private var operationsGroup = "Providers"
    @State private var customerScope: AdminRoute = .customerManagement
    @State private var moreQuery = ""

    private var accent: Color {
        scheme == .dark ? Color(red: 1, green: 0.60, blue: 0.72) : AdminSurface.primaryPressed
    }

    private enum Panel: String, Identifiable {
        case branches, find
        var id: String { rawValue }
    }

    private struct Section: Identifiable {
        let id: String
        let routes: [AdminRoute]
    }

    private enum Sidebar {
        case full, rail, menu
        var width: CGFloat {
            switch self {
            case .full: return 236
            case .rail: return 88
            case .menu: return 0
            }
        }
    }

    private func sidebar(for width: CGFloat) -> Sidebar {
        if width < 720 || typeSize >= .xxLarge { return .menu }
        if width < 1040 || collapsed { return .rail }
        return .full
    }

    private var current: AdminTab {
        tabs.contains(selectedTab) ? selectedTab : (tabs.first ?? .more)
    }

    private var branchName: String {
        if let branch = branches.activeBranch {
            let name = branch.localizedName().trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? text("AdminCommandCenter_Header_UnnamedBranch") : name
        }
        return text(branches.isGlobalAccess ? "BranchContext_AllBranches_Global" : "BranchContext_SelectBranch_Prompt")
    }

    private var snapshot: AdminCommandSnapshot? {
        guard tabs.contains(.command) else { return nil }
        return commandState.deskSnapshot(for: session)
    }

    private var showsOrders: Bool {
        guard let id = snapshot?.deskBranchID, AdminRoute.payments.isAuthorized(for: session) else { return false }
        return id == CommandCenterState.deskScope(for: session)
    }

    private func text(_ key: String) -> String { Language.get(key, alter: nil) }

    private func desk(_ suffix: String) -> String { text("BranchDesk_" + suffix) }

    private func allowed(_ routes: [AdminRoute]) -> [AdminRoute] {
        routes.filter { $0.isAuthorized(for: session) }
    }

    private func open(_ route: AdminRoute) {
        guard router.presentedRoute == nil else { return }
        router.present(route, session: session)
    }

    private func changeTab(_ tab: AdminTab) {
        guard tab.isAuthorized(for: session), router.presentedRoute == nil else { return }
        selectedTab = tab
    }

    var body: some View {
        GeometryReader { proxy in
            let bar = sidebar(for: proxy.size.width)
            let width = max(1, proxy.size.width - bar.width)
            HStack(spacing: 0) {
                if bar != .menu {
                    navigation(bar, canExpand: proxy.size.width >= 1040)
                        .frame(width: bar.width)
                }
                VStack(spacing: 0) {
                    header(bar, width: width)
                    if current == .driver {
                        // Keep the driver controller and its assignment-scoped task callbacks.
                        AdminDriverWorkspaceView(session: session, router: router)
                            .id(session.uid)
                    } else {
                        workspace(width: width, bar: bar)
                            .id(current)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .background(AdminSurface.background.ignoresSafeArea())
            .foregroundStyle(AdminSurface.primaryText)
            .accessibilityIdentifier("admin.branchDesk")
        }
        .sheet(item: $panel, onDismiss: finishPanel) { selected in
            switch selected {
            case .branches: PPBranchSelectionGateView()
            case .find: quickFind
            }
        }
        .onAppear {
            if tabs.contains(.command) { commandState.loadIfNeeded() }
        }
        .onChange(of: session) { _, _ in
            pendingRoute = nil
            panel = nil
        }
        .onChange(of: CommandCenterState.deskScope(for: session)) { _, _ in
            pendingRoute = nil
            commandState.reloadForBranchChange()
        }
        .onChange(of: router.presentedRoute) { old, new in
            if new != nil {
                pendingRoute = nil
                panel = nil
            } else if old != nil, tabs.contains(.command) {
                commandState.refresh()
            }
        }
    }

    // MARK: - Navigation

    private func navigation(_ bar: Sidebar, canExpand: Bool) -> some View {
        let expanded = bar == .full
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                if expanded || !canExpand {
                    Image("AD_LOGO")
                        .resizable().scaledToFit().frame(width: 36, height: 36)
                        .accessibilityHidden(true)
                }
                if expanded {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(desk("Brand")).font(.headline.bold())
                        Text(desk("Admin")).font(.caption2.bold()).tracking(Language.isRTL() ? 0 : 2)
                            .foregroundStyle(AdminSurface.secondaryText)
                    }
                    Spacer(minLength: 0)
                }
                if canExpand {
                    iconButton("sidebar.leading", label: desk(expanded ? "Collapse" : "Expand")) {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { collapsed.toggle() }
                    }
                }
            }
            .frame(minHeight: 70)
            GeometryReader { geometry in
                ScrollView {
                    navigationItems(expanded: expanded)
                        .frame(minHeight: geometry.size.height, alignment: .top)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
            }
            if !expanded {
                findButton(expanded: false)
                iconButton(AdminRoute.settings.symbol, label: text(AdminRoute.settings.titleKey)) {
                    open(.settings)
                }
            }
            Divider().padding(.vertical, 8)
            operatorButton(expanded: expanded)
                .padding(.bottom, 12)
        }
        .padding(.horizontal, expanded ? 14 : 6)
        .buttonStyle(.plain)
        .background(AdminSurface.surface.ignoresSafeArea())
        .overlay(alignment: .trailing) { Divider() }
        .accessibilityIdentifier("admin.branchDesk.sidebar")
    }

    private func navigationItems(expanded: Bool) -> some View {
        VStack(spacing: 6) {
            if expanded {
                branchControl
                findButton(expanded: true).padding(.bottom, 10)
            }
            ForEach(tabs) { tab in
                tabButton(tab, expanded: expanded)
            }
            if expanded {
                let shortcuts = allowed([.pointOfSale, .chats, .settings])
                if !shortcuts.isEmpty {
                    Spacer(minLength: 24)
                    Divider()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(desk("Shortcuts"))
                            .font(AdminType.captionBold)
                            .foregroundStyle(AdminSurface.secondaryText)
                            .padding(.horizontal, 10)
                        ForEach(shortcuts) { route in
                            Button { open(route) } label: {
                                Label(text(route.titleKey), systemImage: route.symbol)
                                    .font(AdminType.calloutBold)
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .padding(.horizontal, 10)
                        }
                    }
                    .padding(.top, 8)
                }
            }
        }
    }

    private func tabButton(_ tab: AdminTab, expanded: Bool) -> some View {
        let selected = tab == current
        let title = text(tab.titleKey)
        return Button { changeTab(tab) } label: {
            HStack(spacing: 0) {
                VStack(spacing: 4) {
                    Image(systemName: selected ? tab.selectedSymbol : tab.symbol)
                        .font(.system(size: 18, weight: .medium))
                        .frame(width: 26)
                    if !expanded {
                        Text(title).font(AdminType.captionBold)
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if expanded {
                    Text(title).font(selected ? AdminType.headline : AdminType.body)
                        .padding(.leading, 10)
                    Spacer(minLength: 6)
                    Text(verbatim: tab.shortcutBadge)
                        .font(.caption.monospacedDigit()).environment(\.layoutDirection, .leftToRight)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(selected ? accent : AdminSurface.primaryText)
            .padding(.horizontal, expanded ? 10 : 3)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: expanded ? 48 : 62)
            .background(selected ? AdminSurface.primary.opacity(scheme == .dark ? 0.22 : 0.1) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("admin.branchDesk.tab." + tab.rawValue)
        .keyboardShortcut(tab.keyEquivalent, modifiers: .command)
    }

    private var branchControl: some View {
        Button {
            guard branches.canSwitchBranch else { return }
            panel = .branches
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "storefront").accessibilityHidden(true)
                Text(branchName).font(AdminType.headline).lineLimit(2)
                if branches.isSyncingBackend {
                    ProgressView().controlSize(.small)
                } else if branches.canSwitchBranch {
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down").font(.caption)
                }
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(AdminSurface.hairline) }
        }
        .buttonStyle(.plain)
        .disabled(!branches.canSwitchBranch || branches.isSyncingBackend)
        .accessibilityLabel(branchName)
        .accessibilityIdentifier("admin.branchDesk.branch")
    }

    private func findButton(expanded: Bool) -> some View {
        Button {
            search = ""
            panel = .find
        } label: {
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass").font(.body)
                if expanded {
                    Text(desk("Find")).font(AdminType.callout)
                    Spacer(minLength: 0)
                    Text(verbatim: "⌘K").font(.caption)
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
            .padding(.horizontal, expanded ? 10 : 0)
            .frame(minWidth: 44, minHeight: 44)
            .background(expanded ? AdminSurface.background : Color.clear,
                        in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(AdminSurface.secondaryText)
        .keyboardShortcut("k", modifiers: .command)
        .accessibilityLabel(desk("Find"))
        .accessibilityIdentifier("admin.branchDesk.quickFind")
    }

    private func operatorButton(expanded: Bool) -> some View {
        let name = session.displayName.isEmpty ? session.localizedRoleName : session.displayName
        return Button { open(.account) } label: {
            HStack(spacing: 9) {
                Text(String(name.prefix(1))).font(AdminType.headline)
                    .frame(width: 36, height: 36)
                    .background(Color.indigo.opacity(0.13), in: Circle())
                if expanded {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name).font(AdminType.headline)
                        Text(session.localizedRoleName).font(AdminType.footnote)
                            .foregroundStyle(AdminSurface.secondaryText)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward").font(.caption)
                }
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(name)
        .accessibilityValue(name == session.localizedRoleName ? "" : session.localizedRoleName)
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }

    private func header(_ bar: Sidebar, width: CGFloat) -> some View {
        let compact = width < 540 || typeSize.isAccessibilitySize
        return VStack(spacing: 0) {
            HStack(spacing: compact ? 2 : 10) {
                if bar == .menu {
                    Menu {
                        ForEach(tabs) { tab in
                            Button { changeTab(tab) } label: {
                                Label(text(tab.titleKey), systemImage: tab == current ? "checkmark" : tab.symbol)
                            }
                            .keyboardShortcut(tab.keyEquivalent, modifiers: .command)
                        }
                        Divider()
                        Button { open(.account) } label: {
                            Label(text(AdminRoute.account.titleKey), systemImage: AdminRoute.account.symbol)
                        }
                    } label: {
                        Image(systemName: "sidebar.leading").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(desk("Workspaces"))
                }
                if bar == .full {
                    Text(text(current.titleKey)).font(AdminType.title2Bold)
                        .accessibilityAddTraits(.isHeader)
                    Text(Date.now, format: .dateTime.weekday(.wide).day().month(.wide))
                        .font(AdminType.callout).foregroundStyle(AdminSurface.secondaryText)
                } else if !compact {
                    branchControl.frame(maxWidth: 270)
                } else if !typeSize.isAccessibilitySize {
                    Text(text(current.titleKey)).font(AdminType.headline)
                        .accessibilityAddTraits(.isHeader)
                }
                Spacer(minLength: 0)
                if bar == .menu { findButton(expanded: false) }
                if session.hasPermission("nova.view") && AdminRoute.pury.isAuthorized(for: session) {
                    Button { open(.pury) } label: {
                        Image("PuryV1").resizable().scaledToFit().frame(width: 30, height: 30)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel(text("Pury_AI_Assistant"))
                }
                if AdminRoute.notifications.isAuthorized(for: session) {
                    iconButton("bell", label: text(AdminRoute.notifications.titleKey)) { open(.notifications) }
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, compact ? 10 : 22)
            .frame(minHeight: compact ? 54 : 70)
            if compact {
                branchControl.padding(.horizontal, 14).padding(.bottom, 8)
            }
            Divider()
        }
        .background(AdminSurface.surface.ignoresSafeArea(edges: .top))
    }

    // MARK: - Authorized destinations

    private func sections(for tab: AdminTab) -> [Section] {
        let groups: [(String, [AdminRoute])]
        switch tab {
        case .command: return []
        case .driver: groups = [("Delivery", [.driverWorkspace])]
        case .work:
            groups = [
                ("Sales", [.payments, .fulfillment, .pointOfSale, .pointOfSaleHistory, .proformaInvoices, .paymentSettings]),
                ("Catalog", [.accessories, .food, .livePets, .pharmacy])
            ]
        case .operations:
            groups = [
                ("Care", [.services, .veterinarians, .hotel, .adoptionManager]),
                ("Providers", [.providerApplications, .providerPlans, .providerFeatures, .providerAccounting]),
                ("Delivery", [.delivery, .branches, .agents, .driverWorkspace]),
                ("Platform", [.homeControl, .community, .moderation])
            ]
        case .customers:
            groups = [("Customers", [.customerManagement, .users, .chats]), ("Access", [.staff])]
        case .more:
            groups = [
                ("Preferences", [.account, .settings, .notificationSettings]),
                ("Communication", [.notifications, .notificationComposer]),
                ("Finance", [.accounting, .audit]),
                ("Content", [.listings, .categories, .banners, .adoptionManager, .wantedPets])
            ]
        }
        return groups.compactMap { key, routes in
            let visible = allowed(routes)
            return visible.isEmpty ? nil : Section(id: key, routes: visible)
        }
    }

    private var searchResults: [AdminRoute] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        var seen = Set<AdminRoute>()
        let routes = tabs.flatMap { sections(for: $0).flatMap(\.routes) }
        let otherLanguage = Language.isRTL() ? "en" : "ar"
        let otherBundle = Bundle.main.path(forResource: otherLanguage, ofType: "lproj")
            .flatMap { Bundle(path: $0) }
        var exact: [AdminRoute] = []
        var related: [AdminRoute] = []
        for route in routes where seen.insert(route).inserted {
            if term.isEmpty { related.append(route); continue }
            let title = text(route.titleKey)
            let other = otherBundle?.localizedString(forKey: route.titleKey, value: title, table: nil) ?? title
            let match: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
            if [title, other].contains(where: { $0.compare(term, options: match) == .orderedSame }) {
                exact.append(route)
            } else if [title, other].contains(where: { $0.range(of: term, options: match) != nil }) {
                related.append(route)
            }
        }
        return exact + related
    }

    private var quickFind: some View {
        let results = searchResults
        return NavigationStack {
            List {
                ForEach(results) { route in
                    Button { selectResult(route) } label: {
                        Label(text(route.titleKey), systemImage: route.symbol)
                            .font(AdminType.headline)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .foregroundStyle(AdminSurface.primaryText)
                }
            }
            .overlay {
                if results.isEmpty {
                    ContentUnavailableView {
                        Label(desk("NoResults"), systemImage: "magnifyingglass")
                    }
                }
            }
            .navigationTitle(desk("Find"))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, isPresented: $searchPresented,
                        placement: .navigationBarDrawer(displayMode: .always), prompt: Text(desk("FindHint")))
            .onAppear { searchPresented = true }
            .onSubmit(of: .search) {
                if let first = searchResults.first { selectResult(first) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(text("Cancel")) { panel = nil }
                }
            }
        }
    }

    private func selectResult(_ route: AdminRoute) {
        pendingRoute = route
        panel = nil
    }

    private func finishPanel() {
        searchPresented = false
        search = ""
        defer { pendingRoute = nil }
        if let route = pendingRoute { open(route) }
    }

    // MARK: - Branch workspace

    private func workspace(width: CGFloat, bar: Sidebar) -> some View {
        let margin: CGFloat = width >= 700 ? 24 : 16
        let available = max(1, min(1320, width - 2 * margin))
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if bar != .full && (width >= 540 || typeSize.isAccessibilitySize) {
                    Text(text(current.titleKey)).font(AdminType.title2Bold)
                        .accessibilityAddTraits(.isHeader)
                }
                if current == .command {
                    overview(width: available)
                } else {
                    directory(width: available)
                }
            }
            .frame(width: available, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.vertical, margin)
        }
        .scrollBounceBehavior(.basedOnSize)
        .refreshable {
            if tabs.contains(.command) { commandState.refresh() }
        }
    }

    @ViewBuilder private func overview(width: CGFloat) -> some View {
        packingHero(width: width)
        if commandState.isRefreshing && snapshot == nil {
            HStack(spacing: 10) {
                ProgressView()
                Text(text("AdminCommandCenter_Confirming")).font(AdminType.callout)
            }
            .foregroundStyle(AdminSurface.secondaryText)
        }
        if let snapshot, !snapshot.degradedAreas.isEmpty {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.circle").foregroundStyle(AdminSurface.amber)
                Text(text("AdminCommandCenter_Header_SourcesFailed"))
                    .font(AdminType.body).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(text("AdminCommandCenter_Retry")) { commandState.refresh() }
                    .font(AdminType.headline).frame(minHeight: 44)
                    .disabled(commandState.isRefreshing)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16))
        }
        if !metrics.isEmpty { totals(width: width) }

        let hasTools = !quickTools.isEmpty || AdminRoute.fulfillment.isAuthorized(for: session)
        let paired = width >= 785 && typeSize < .xxLarge && showsOrders && hasTools
        let layout = paired ? AnyLayout(HStackLayout(alignment: .top, spacing: 18))
                            : AnyLayout(VStackLayout(spacing: 18))
        layout {
            if showsOrders, let snapshot {
                orders(snapshot, width: paired ? width - toolWidth(width) - 18 : width)
            }
            if hasTools {
                branchTools
                    .frame(width: paired ? toolWidth(width) : nil, alignment: .topLeading)
            }
        }
        if let snapshot, !snapshot.requestedAreas.isEmpty {
            updateInfo(for: snapshot)
        }
    }

    private func updateInfo(for snapshot: AdminCommandSnapshot) -> some View {
        let time = snapshot.generatedAt.formatted(.dateTime.hour().minute().locale(locale))
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                                                 : AnyLayout(HStackLayout(spacing: 8))
        return VStack(alignment: .leading, spacing: 4) {
            layout {
                Button { showingScope.toggle() } label: {
                    Label(desk("Scope"), systemImage: "info.circle")
                        .frame(minHeight: 44)
                }
                .accessibilityHint(desk("ScopeHint"))
                HStack(spacing: 6) {
                    Spacer(minLength: 0)
                    Text(String(format: desk("Updated"), time))
                    if commandState.isRefreshing {
                        ProgressView().frame(width: 44, height: 44)
                            .accessibilityLabel(text("AdminCommandCenter_Confirming"))
                    } else {
                        iconButton("arrow.clockwise", label: text("CommandCenter_Refresh")) {
                            commandState.refresh()
                        }
                    }
                }
            }
            if showingScope {
                Text(desk("ScopeHint"))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .buttonStyle(.plain)
        .font(AdminType.footnote)
        .foregroundStyle(AdminSurface.secondaryText)
    }

    private func toolWidth(_ width: CGFloat) -> CGFloat { max(295, width * 0.345) }

    private var packingCount: Int? {
        guard let snapshot, snapshot.requestedAreas.contains("fulfillment"),
              !snapshot.degradedAreas.contains("fulfillment") else { return nil }
        return snapshot.operations.awaitingFulfillment
    }

    private var packingLabel: String {
        let multiple = branches.isGlobalAccess || branches.availableBranches.count > 1
        return multiple ? desk("Packing") + " · " + desk("Scope") : desk("Packing")
    }

    private var packingTitle: String {
        guard let count = packingCount else { return text(AdminRoute.fulfillment.titleKey) }
        if count == 0 { return desk("PackingClear") }
        if count == 1 { return desk("PackingOne") }
        if count == 2 && Language.isRTL() { return desk("PackingTwo") }
        let key: String
        switch count % 100 {
        case 3...10: key = "PackingFew"
        case 11...99: key = "PackingMany"
        default: key = "PackingOther"
        }
        return String(format: desk(key), count.formatted(.number.locale(locale)))
    }

    private func packingHero(width: CGFloat) -> some View {
        let packing = AdminRoute.fulfillment.isAuthorized(for: session)
        let showArt = width >= 460 && typeSize < .xxLarge
        let artWidth = min(414, width * 0.43)
        let dark = scheme == .dark
        let foreground = dark ? Color(red: 1, green: 0.97, blue: 0.92) : Color(red: 0.32, green: 0.15, blue: 0.19)
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Label(packing ? packingLabel : text("CommandCenter_Title"),
                      systemImage: packing ? "shippingbox" : "square.grid.2x2")
                    .font(AdminType.footnoteBold)
                    .foregroundStyle(foreground.opacity(0.86))
                Text(packing ? packingTitle : branchName)
                    .accessibilityHint(packing ? desk("ScopeHint") : "")
                    .font(AdminType.title)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                primaryAction(packing ? desk("OpenPacking") : desk("OpenCenter")) {
                    if packing { open(.fulfillment) } else { openOperationsCenter() }
                }
            }
            .padding(width >= 650 ? 25 : 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            if showArt { Color.clear.frame(width: artWidth, height: 1) }
        }
        .frame(maxWidth: .infinity, minHeight: width >= 650 ? 184 : 154, alignment: .leading)
        .foregroundStyle(foreground)
        .overlay(alignment: .bottomTrailing) {
            if showArt {
                Image("AdminBranchDeskHero").resizable().scaledToFit()
                    .frame(width: artWidth).padding(.trailing, width * 0.02)
                    .accessibilityHidden(true).allowsHitTesting(false)
            }
        }
        .background(LinearGradient(
            colors: dark
                ? [Color(red: 0.25, green: 0.15, blue: 0.16), Color(red: 0.32, green: 0.15, blue: 0.18)]
                : [Color(red: 1, green: 0.94, blue: 0.86), Color(red: 1, green: 0.88, blue: 0.8)],
            startPoint: .leading, endPoint: .trailing
        ))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityIdentifier("admin.branchDesk.priority")
    }

    private func primaryAction(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(label).fixedSize(horizontal: false, vertical: true)
                Image(systemName: "arrow.forward").accessibilityHidden(true)
            }
            .font(AdminType.headline)
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(minHeight: 44)
            .background(AdminSurface.primary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var metrics: [CommandMetric] {
        guard let snapshot else { return [] }
        let values = snapshot.operations
        let candidates: [(String, String, Int?, AdminRoute)] = [
            ("payments", "Orders", values.activeOrders, .payments),
            ("fulfillment", "PackingCount", values.awaitingFulfillment, .fulfillment),
            ("delivery", "Deliveries", values.activeDeliveries, .delivery),
            ("providers", "Applications", values.pendingProviderApplications, .providerApplications)
        ]
        return candidates.compactMap { area, key, value, route in
            guard route.isAuthorized(for: session), snapshot.requestedAreas.contains(area) else { return nil }
            return CommandMetric(id: area, titleKey: "BranchDesk_" + key,
                                 value: snapshot.degradedAreas.contains(area) ? nil : value,
                                 symbol: route.symbol, route: route)
        }
    }

    private func totals(width: CGFloat) -> some View {
        let cells = metrics
        let columns = typeSize.isAccessibilitySize || width < 380 ? 1 : (width < 740 || typeSize >= .xxLarge ? 2 : 4)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0),
                                        count: min(columns, max(cells.count, 1))), spacing: 12) {
            ForEach(cells) { metric in
                if let route = metric.route {
                    Button { open(route) } label: {
                        HStack(spacing: 12) {
                            badge(metric.symbol, tint: color(route))
                            VStack(alignment: .leading, spacing: 2) {
                                if let value = metric.value {
                                    Text(value, format: .number).font(AdminType.title2Bold).monospacedDigit()
                                } else {
                                    Image(systemName: "minus").accessibilityLabel(desk("Unavailable"))
                                }
                                Text(text(metric.titleKey))
                                    .font(AdminType.footnoteBold)
                                    .foregroundStyle(AdminSurface.secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.horizontal, 14)
                        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .overlay(alignment: .leading) {
                        if columns >= cells.count && metric.id != cells.first?.id {
                            Divider().accessibilityHidden(true)
                        }
                    }
                    .accessibilityIdentifier("admin.branchDesk.metric." + metric.id)
                }
            }
        }
        .padding(.vertical, 15)
        .deskCard()
    }

    private func orders(_ snapshot: AdminCommandSnapshot, width: CGFloat) -> some View {
        let stacked = width < 470 || typeSize >= .xxLarge
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text(desk("Recent")).font(AdminType.title3Bold).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button { open(.payments) } label: {
                    HStack(spacing: 6) {
                        Text(desk("SeeAll"))
                        Image(systemName: "arrow.forward").accessibilityHidden(true)
                    }
                    .font(AdminType.subheadlineBold)
                    .frame(minHeight: 44)
                    .foregroundStyle(accent)
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 4)

            if snapshot.recentOrders.isEmpty {
                Text(desk(snapshot.partialAreas.contains("payments") ? "Unavailable" : "EmptyOrders"))
                    .font(AdminType.body)
                    .foregroundStyle(AdminSurface.secondaryText)
                    .padding(18)
            } else {
                ForEach(snapshot.recentOrders) { order in
                    if order.id != snapshot.recentOrders.first?.id {
                        Divider().padding(.horizontal, 18)
                    }
                    Button {
                        guard showsOrders, self.snapshot?.recentOrders.contains(order) == true else { return }
                        open(.paymentOrder(order.id))
                    } label: {
                        orderRow(order, stacked: stacked, showsArea: width >= 555 && typeSize <= .large)
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(.vertical, 10)
        .deskCard()
    }

    private func orderRow(_ order: AdminDeskOrder, stacked: Bool, showsArea: Bool) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                             : AnyLayout(HStackLayout(spacing: 12))
        return HStack(spacing: 12) {
            if !typeSize.isAccessibilitySize {
                AdminRemoteImage(urlString: order.thumbnail, contentMode: .fit, targetSize: CGSize(width: 56, height: 56)) {
                    Image(systemName: "shippingbox").foregroundStyle(AdminSurface.secondaryText)
                }
                .id(order.thumbnail)
                .frame(width: 44, height: 44)
                .background(AdminSurface.background, in: RoundedRectangle(cornerRadius: 12))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            }
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: order.reference).font(AdminType.headline)
                        .monospacedDigit().environment(\.layoutDirection, .leftToRight)
                    if !order.customer.isEmpty {
                        Text(verbatim: order.customer).font(AdminType.subheadline)
                            .foregroundStyle(AdminSurface.secondaryText)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if showsArea, let area = order.area, !area.isEmpty {
                    Text(verbatim: area).font(AdminType.footnote)
                        .lineLimit(2).frame(maxWidth: 76, alignment: .leading)
                }
                OrderWorkflowLabel(key: order.workflowKey, parcelTitle: order.parcelTitle)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(AdminSurface.background, in: RoundedRectangle(cornerRadius: 11))
                Text(verbatim: order.amount)
                    .font(AdminType.subheadlineBold)
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: stacked ? nil : 116, alignment: .trailing)
            }
            .fixedSize(horizontal: false, vertical: true)
            Image(systemName: "chevron.forward").font(.caption.bold())
                .foregroundStyle(AdminSurface.secondaryText).accessibilityHidden(true)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var quickTools: [AdminRoute] {
        allowed([.pointOfSale, .accessories, .hotel, .providerApplications])
    }

    private var branchTools: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionTitle(desk("Today"))
            ForEach(quickTools) { route in
                Divider().padding(.horizontal, 18)
                tool(route, subtitle: shortcutSubtitle(route))
            }
            if AdminRoute.fulfillment.isAuthorized(for: session) {
                Divider().padding(.horizontal, 18)
                Button(action: openOperationsCenter) {
                    toolLabel(text("CommandCenter_Title"), subtitle: nil, symbol: "rectangle.grid.2x2",
                              tint: AdminSurface.primary, count: nil)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("admin.branchDesk.operationsCenter")
            }
        }
        .padding(.vertical, 10)
        .deskCard()
    }

    private func shortcutSubtitle(_ route: AdminRoute) -> String? {
        switch route {
        case .pointOfSale: return desk("Register")
        case .accessories: return desk("Inventory")
        case .hotel: return desk("Boarding")
        case .providerApplications: return desk("Review")
        default: return nil
        }
    }

    private func color(_ route: AdminRoute) -> Color {
        switch route {
        case .pointOfSale, .delivery, .services: return .teal
        case .fulfillment, .accessories, .food: return .orange
        case .hotel, .providerApplications, .veterinarians: return .indigo
        default: return AdminSurface.primary
        }
    }

    private func badge(_ symbol: String, tint: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: 40, height: 40)
            .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .accessibilityHidden(true)
    }

    private func tool(_ route: AdminRoute, subtitle: String? = nil) -> some View {
        let value = subtitle == nil ? metrics.first(where: { $0.route == route })?.value : nil
        return Button { open(route) } label: {
            toolLabel(text(route.titleKey), subtitle: subtitle, symbol: route.symbol, tint: color(route), count: value)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("admin.branchDesk.route." + route.identifier)
    }

    private func toolLabel(_ title: String, subtitle: String?, symbol: String, tint: Color, count: Int?) -> some View {
        HStack(spacing: 12) {
            badge(symbol, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(AdminType.headline)
                if let subtitle {
                    Text(subtitle).font(AdminType.footnote).foregroundStyle(AdminSurface.secondaryText)
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let count {
                Text(count, format: .number).font(AdminType.headline).monospacedDigit()
            }
            Image(systemName: "chevron.forward").font(.caption.bold())
                .foregroundStyle(AdminSurface.secondaryText).accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        .contentShape(Rectangle())
    }

    // MARK: - Work, Operations, People and More

    private func sectionTitle(_ name: String) -> some View {
        Text(name).font(AdminType.title3Bold)
            .accessibilityAddTraits(.isHeader)
            .frame(minHeight: 44, alignment: .leading)
            .padding(.horizontal, 18)
    }

    // Use only the routes already filtered by sections(for:). This also keeps
    // the sidebar, global quick find and each local directory on the same ACL.
    @ViewBuilder private func directory(width: CGFloat) -> some View {
        let groups = sections(for: current)
        let wide = width >= 710 && typeSize < .xxLarge
        if current == .more {
            settingsIndex(groups, wide: wide)
        } else if groups.isEmpty {
            ContentUnavailableView {
                Label(text("CommandCenter_No_Routes_Title"), systemImage: "lock")
            } description: {
                Text(text("CommandCenter_No_Routes_Message"))
            }
        } else if current == .work {
            let routes = groups.flatMap(\.routes)
            let checkout: [AdminRoute] = [.pointOfSale, .pointOfSaleHistory, .proformaInvoices]
            let orders: [AdminRoute] = [.fulfillment, .payments, .paymentSettings]
            let sections = [
                Section(id: "Checkout", routes: checkout.filter { routes.contains($0) }),
                Section(id: "Sales", routes: orders.filter { routes.contains($0) }),
                Section(id: "Catalog", routes: routes.filter { !checkout.contains($0) && !orders.contains($0) })
            ].filter { !$0.routes.isEmpty }
            deskPaths(sections, selection: $workGroup, wide: wide, width: width)
        } else if current == .operations {
            // Preserve the platform controls for staff without partner or dispatch access.
            let ordered = ["Providers", "Delivery", "Care", "Platform"].compactMap { key in
                groups.first { $0.id == key }
            }
            deskPaths(ordered, selection: $operationsGroup, wide: wide, width: width)
        } else if current == .customers {
            customerDirectory(groups.flatMap(\.routes), wide: wide, width: width)
        }
    }

    private func pathName(_ id: String) -> String {
        switch id {
        case "Checkout": return text("POS_Checkout")
        case "Sales": return text("Admin_SideNav_Orders_Title")
        default: return desk(id)
        }
    }

    private func selectGroup(_ id: String, selection: Binding<String>) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
            selection.wrappedValue = id
        }
    }

    @ViewBuilder private func deskPaths(_ groups: [Section], selection: Binding<String>, wide: Bool, width: CGFloat) -> some View {
        if let active = groups.first(where: { $0.id == selection.wrappedValue }) ?? groups.first {
            if wide && groups.count > 1 {
                let rail = min(330, width * 0.34)
                HStack(alignment: .top, spacing: 20) {
                    VStack(spacing: 0) {
                        ForEach(groups) { group in
                            groupButton(group, selection: selection, chosen: active.id == group.id, inline: false)
                        }
                    }
                    .padding(8).deskCard().frame(width: rail)
                    pathDetail(active, width: width - rail - 20, showsHeading: true)
                        .deskCard()
                }
            } else if current == .work && groups.count > 1 {
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 0) {
                        groupButton(group, selection: selection, chosen: active.id == group.id, inline: true)
                        if active.id == group.id {
                            Divider().padding(.horizontal, 18)
                            pathDetail(group, width: width, showsHeading: false)
                        }
                    }
                    .deskCard()
                }
            } else {
                if groups.count > 1 {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize >= .xxLarge ? 280 : 150), spacing: 6)], spacing: 6) {
                        ForEach(groups) { group in
                            groupButton(group, selection: selection, chosen: active.id == group.id, inline: false)
                        }
                    }.padding(6).deskCard()
                }
                pathDetail(active, width: width, showsHeading: true).deskCard()
            }
        }
    }

    private func groupButton(_ group: Section, selection: Binding<String>, chosen: Bool, inline: Bool) -> some View {
        Button { selectGroup(group.id, selection: selection) } label: {
            HStack(spacing: 8) {
                Text(pathName(group.id)).font(AdminType.headline)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if inline || chosen {
                    Image(systemName: chosen ? "checkmark" : "chevron.down")
                        .font(.caption.bold()).accessibilityHidden(true)
                }
            }
            .foregroundStyle(chosen ? accent : AdminSurface.primaryText)
            .padding(.horizontal, inline ? 18 : 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: inline ? 62 : 50, alignment: .leading)
            .background(chosen && !inline ? accent.opacity(0.09) : .clear,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("admin.branchDesk.group." + group.id)
    }

    @ViewBuilder private func pathDetail(_ group: Section, width: CGFloat, showsHeading: Bool) -> some View {
        if let first = group.routes.first {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 12) {
                        if showsHeading {
                            Text(pathName(group.id)).font(AdminType.title2Bold).accessibilityAddTraits(.isHeader)
                        }
                        if group.id == "Checkout" {
                            Text(branchName).font(AdminType.headline)
                        } else if group.id == "Providers", group.routes.contains(.providerFeatures) {
                            Text(desk("ProviderPath")).font(AdminType.body).foregroundStyle(AdminSurface.secondaryText)
                        }
                        primaryAction(first == .pointOfSale ? desk("Register") : text(first.titleKey)) { open(first) }
                            .accessibilityIdentifier("admin.branchDesk.route." + first.identifier)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if width >= 460 && typeSize < .xxLarge && ["Checkout", "Delivery"].contains(group.id) {
                        Image(group.id == "Checkout" ? "AdminHeroReceipt" : "AdminHeroFleet")
                            .resizable().scaledToFit().frame(width: 106).accessibilityHidden(true)
                    }
                }
                .padding(22)
                if group.routes.count > 1 {
                    Divider().padding(.horizontal, 18)
                    if current == .operations {
                        sectionTitle(desk("Related")).padding(.top, 8)
                    }
                    directoryRows(Array(group.routes.dropFirst())).padding(.bottom, 8)
                }
            }
        }
    }

    private func directoryRows(_ routes: [AdminRoute]) -> some View {
        ForEach(routes) { route in
            if route != routes.first { Divider().padding(.horizontal, 18) }
            Button { open(route) } label: {
                HStack(spacing: 12) {
                    Text(text(route.titleKey)).font(AdminType.headline)
                        .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward").font(.caption.bold())
                        .foregroundStyle(AdminSurface.secondaryText).accessibilityHidden(true)
                }
                .padding(.horizontal, 18).padding(.vertical, 10)
                .frame(minHeight: 54).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("admin.branchDesk.route." + route.identifier)
        }
    }

    private func customerDirectory(_ routes: [AdminRoute], wide: Bool, width: CGFloat) -> some View {
        let records = routes.filter { $0 == .customerManagement || $0 == .users }
        let support = routes.filter { !records.contains($0) }
        let stack = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 18)) :
            AnyLayout(VStackLayout(alignment: .leading, spacing: 18))
        return stack {
            if let selected = records.first(where: { $0 == customerScope }) ?? records.first {
                let pos = selected == .customerManagement
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(pos ? text("BranchContext_Selected_Field") : desk("Customers"))
                                .font(AdminType.footnoteBold).foregroundStyle(AdminSurface.secondaryText)
                            Text(pos ? branchName : desk("AppAccounts"))
                                .font(AdminType.title2Bold).fixedSize(horizontal: false, vertical: true)
                                .accessibilityAddTraits(.isHeader)
                            if pos && branches.canSwitchBranch {
                                Button(text("BranchContext_Switcher_Title")) { panel = .branches }
                                    .font(AdminType.headline).foregroundStyle(accent)
                                    .frame(minHeight: 44).disabled(branches.isSyncingBackend)
                            }
                        }
                        Spacer(minLength: 0)
                        if (wide ? width * 0.48 : width) >= 450 && typeSize < .xxLarge {
                            Image("AdminBranchDeskHero").resizable().scaledToFit()
                                .frame(width: 160).accessibilityHidden(true)
                        }
                    }
                    if records.count > 1 {
                        let choices = typeSize >= .xxLarge || width < 420 ?
                            AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) :
                            AnyLayout(HStackLayout(spacing: 6))
                        choices {
                            ForEach(records) { record in
                                Button {
                                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                                        customerScope = record
                                    }
                                } label: {
                                    Text(desk(record == .customerManagement ? "POSCustomers" : "AppAccounts"))
                                        .font(AdminType.headline).fixedSize(horizontal: false, vertical: true)
                                        .padding(8).frame(maxWidth: .infinity, minHeight: 48)
                                        .foregroundStyle(selected == record ? accent : AdminSurface.primaryText)
                                        .background(selected == record ? accent.opacity(0.09) : .clear,
                                                    in: RoundedRectangle(cornerRadius: 12))
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain).accessibilityAddTraits(selected == record ? .isSelected : [])
                            }
                        }
                        Text(desk(pos ? "CreditScope" : "AppScope"))
                            .font(AdminType.body).foregroundStyle(AdminSurface.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    primaryAction(text(selected.titleKey)) { open(selected) }
                        .accessibilityIdentifier("admin.branchDesk.route." + selected.identifier)
                }
                .padding(20).deskCard()
            }
            if !support.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    sectionTitle(desk("Related"))
                    directoryRows(support)
                }
                .padding(.vertical, 10).deskCard()
            }
        }
    }

    private func settingsIndex(_ groups: [Section], wide: Bool) -> some View {
        let query = moreQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let alternate = Bundle.main.path(forResource: Language.isRTL() ? "en" : "ar", ofType: "lproj")
            .flatMap { Bundle(path: $0) }
        func matches(_ key: String) -> Bool {
            if query.isEmpty { return true }
            let title = text(key)
            let other = alternate?.localizedString(forKey: key, value: title, table: nil) ?? title
            return [title, other].contains { $0.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
        let filtered = groups.compactMap { group -> Section? in
            if matches("BranchDesk_" + group.id) { return group }
            let found = group.routes.filter { matches($0.titleKey) }
            return found.isEmpty ? nil : Section(id: group.id, routes: found)
        }
        let showLanguage = matches("Confirm_LanguageChange_Title")
        let showLogout = matches("Logout")
        return VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(AdminSurface.secondaryText).accessibilityHidden(true)
                TextField(desk("MoreSearch"), text: $moreQuery)
                    .font(AdminType.body).textInputAutocapitalization(.never)
                    .autocorrectionDisabled().submitLabel(.search)
                    .frame(minHeight: 50)
                if !moreQuery.isEmpty {
                    iconButton("xmark.circle.fill", label: text("POS_Search_Clear")) { moreQuery = "" }
                }
            }
            .padding(.horizontal, 16).deskCard()
            if filtered.isEmpty && !showLanguage && !showLogout {
                ContentUnavailableView { Label(desk("NoResults"), systemImage: "magnifyingglass") }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 18, alignment: .top), count: wide ? 2 : 1), spacing: 18) {
                ForEach(filtered) { section in
                    VStack(alignment: .leading, spacing: 0) {
                        sectionTitle(desk(section.id))
                        directoryRows(section.routes)
                    }
                    .padding(.vertical, 8).deskCard()
                }
            }
            if showLanguage || showLogout {
                VStack(alignment: .leading, spacing: 0) {
                    if showLanguage {
                        Button { Language.userSelectedLanguage(Language.currentLanguageCode() == "ar" ? "en" : "ar") } label: {
                            Text(text("Confirm_LanguageChange_Title")).frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                    }
                    if showLanguage && showLogout { Divider() }
                    if showLogout {
                        Button(action: logout) {
                            Text(text(isSigningOut ? "CommandCenter_Signing_Out" : "Logout"))
                                .foregroundStyle(AdminSurface.danger)
                                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading).contentShape(Rectangle())
                        }
                        .disabled(isSigningOut)
                    }
                }
                .buttonStyle(.plain).font(AdminType.headline)
                .padding(.horizontal, 18).padding(.vertical, 5).deskCard()
            }
        }
    }
}

private extension View {
    func deskCard() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}
